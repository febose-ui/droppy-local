//! `MainRunLoopMonitor`/`MainThreadWatchdog`/hang instrumentation +
//! `FileActions` — mirrors the stall-tick decisions, the recorder and
//! frame-walk contracts, and the tile/converter tables.

use droppy_core::fileactions::*;
use droppy_core::runloop::*;
use std::path::{Path, PathBuf};

// MARK: - Run-loop stall meter

#[test]
fn stall_meter_reports_only_turns_over_threshold() {
    let mut meter = RunLoopStallMeter::new(0.1);
    // Turn opens at 10.0, closes at 10.05 — under 0.1, silent.
    assert_eq!(meter.observed(RunLoopActivity::AfterWaiting, 10.0), None);
    assert_eq!(meter.observed(RunLoopActivity::BeforeWaiting, 10.05), None);
    // A 0.25s turn reports exactly once.
    meter.observed(RunLoopActivity::AfterWaiting, 11.0);
    assert_eq!(
        meter.observed(RunLoopActivity::BeforeWaiting, 11.25),
        Some(0.25)
    );
    // beforeWaiting with no turn open reports nothing.
    assert_eq!(meter.observed(RunLoopActivity::BeforeWaiting, 30.0), None);
}

// MARK: - MainThreadWatchdog

#[test]
fn watchdog_pings_reports_still_blocked_once_then_the_final_stall() {
    let mut probe = WatchdogProbe::new(2.0);
    // Free tick → ping.
    assert_eq!(probe.tick(100.0), WatchdogTick::Ping);
    assert_eq!(probe.pending_since, Some(100.0));
    // Still pending 1s later — under threshold, idle.
    assert_eq!(probe.tick(101.0), WatchdogTick::Idle);
    // At 2.1s past the ping: the "still blocked" line, once.
    let tick = probe.tick(102.1);
    assert_eq!(
        tick,
        WatchdogTick::Report("main thread stalled for at least 2.1s (still blocked)".into())
    );
    assert_eq!(probe.tick(103.5), WatchdogTick::Idle, "reports once");
    // The pong carries the full stall length and frees the next tick.
    assert_eq!(
        probe.pong(100.0, 104.0),
        Some("main thread stalled for 4.0s".into())
    );
    assert_eq!(probe.pending_since, None);
    assert_eq!(probe.tick(200.0), WatchdogTick::Ping);
}

#[test]
fn watchdog_quick_pong_stays_quiet() {
    let mut probe = WatchdogProbe::new(2.0);
    probe.tick(10.0);
    assert_eq!(probe.pong(10.0, 10.4), None, "under threshold, no write");
    assert_eq!(probe.pending_since, None);
    assert_eq!(
        watchdog_log_line("2026-11-22T01:00:00Z", "msg"),
        "2026-11-22T01:00:00Z msg\n"
    );
}

// MARK: - Hang instrumentation

#[test]
fn hang_capture_policy_is_bool_true_only() {
    assert_eq!(HANG_STACKS_KEY, "settings.diagnostics.hangStacks");
    assert_eq!(HANG_LOG_FILE, "hang-stacks.log");
    assert!(!hang_stacks_enabled(|_| None));
    assert!(!hang_stacks_enabled(|_| Some(false)));
    assert!(hang_stacks_enabled(|_| Some(true)));
    assert!(!hang_stacks_enabled(|k| {
        (k == "settings.diagnostics.other").then_some(true)
    }));
}

#[test]
fn hang_probe_captures_while_pending_and_finishes_over_threshold() {
    let mut probe = HangProbe::new(0.1);
    assert_eq!(probe.tick(5.0), HangTick::Ping);
    assert_eq!(probe.tick(5.05), HangTick::Capture);
    assert_eq!(probe.tick(5.09), HangTick::Capture);
    // Round trip under the threshold: samples reset, ping clears.
    assert_eq!(probe.pong(5.05), HangOutcome::Reset);
    assert_eq!(probe.tick(6.0), HangTick::Ping);
    // A real stall finishes with its full duration.
    assert_eq!(probe.tick(6.1), HangTick::Capture);
    assert_eq!(probe.pong(6.25), HangOutcome::Finish(0.25));
    // No pending ping: pong does nothing.
    assert_eq!(probe.pong(9.0), HangOutcome::None);
    probe.tick(7.0);
    probe.stop();
    assert_eq!(probe.pending_since, None);
    assert_eq!(probe.pong(8.0), HangOutcome::None);
}

#[test]
fn recorder_captures_once_per_stall() {
    let sample_count = std::rc::Rc::new(std::cell::Cell::new(0));
    let written = std::rc::Rc::new(std::cell::RefCell::new(Vec::<String>::new()));
    let (sc, w) = (sample_count.clone(), written.clone());
    let mut seq = std::collections::VecDeque::from(vec![
        vec!["main + 12", "run + 40"],
        vec!["run + 40", "sleep + 8"],
    ]);
    let mut recorder = HangStackRecorder::new(
        move || {
            sc.set(sc.get() + 1);
            seq.pop_front()
                .unwrap_or_default()
                .iter()
                .map(|s| s.to_string())
                .collect()
        },
        move |line: String| w.borrow_mut().push(line),
        24,
    );
    recorder.capture();
    recorder.capture();
    assert_eq!(
        recorder.collected(),
        ["main + 12", "run + 40", "sleep + 8"],
        "deduped"
    );
    recorder.finish(0.42, "2026-11-22T02:00:00Z");
    let entry = written.borrow()[0].clone();
    assert!(entry.starts_with("2026-11-22T02:00:00Z main thread stalled 0.420s\n"));
    assert!(entry.contains("  main + 12\n  run + 40\n  sleep + 8\n"));
    assert!(
        recorder.collected().is_empty(),
        "cleared for the next stall"
    );
    recorder.finish(0.05, "2026-11-22T02:01:00Z");
    assert!(
        written.borrow()[1].contains("<no frames sampled>"),
        "no leakage between stalls"
    );
}

#[test]
fn recorder_caps_frames() {
    let mut recorder = HangStackRecorder::new(
        || (0..40).map(|i| format!("frame {i}")).collect(),
        |_| {},
        3,
    );
    recorder.capture();
    assert_eq!(recorder.collected(), ["frame 0", "frame 1", "frame 2"]);
    recorder.capture();
    assert_eq!(recorder.collected().len(), 3, "cap respected");
}

// MARK: - Frame walk + symbolize

#[test]
fn frame_chain_stops_on_bogus_words_and_caps() {
    // Fake stack: fp0 → fp1 → fp2, then a stale caller (goes backwards).
    use std::collections::HashMap;
    let memory: HashMap<u64, u64> = [
        (0x1008, 0xAAAA), // fp0+8 → return addr 1
        (0x1000, 0x2000), // fp0   → caller fp1
        (0x2008, 0xBBBB), // fp1+8 → return addr 2
        (0x2000, 0x3000), // fp1   → caller fp2
        (0x3008, 0xCCCC), // fp2+8 → return addr 3
        (0x3000, 0x0500), // fp2   → caller below fp2: chain ends
        (0x0508, 0xDDDD),
    ]
    .into_iter()
    .collect();
    let read = move |addr: u64| memory.get(&addr).copied();
    let sym = |addr: u64| Some(format!("fn_{addr:x}"));

    let frames = walk_frame_chain(0x9999, 0x1000, read, sym);
    assert_eq!(
        frames,
        ["fn_9999", "fn_aaaa", "fn_bbbb", "fn_cccc"],
        "pc + every return address before the bad hop"
    );

    // pc = 0 → empty like the guard in Swift.
    assert!(walk_frame_chain(0, 0x1000, |_| Some(0), |_| Some("x".into())).is_empty());
    // fp = 0 → just the pc frame.
    assert_eq!(walk_frame_chain(0x9999, 0, |_| None, sym), ["fn_9999"]);
    // A null return address stops the walk.
    let mem2: HashMap<u64, u64> = [(0x1008, 0)].into_iter().collect();
    assert_eq!(
        walk_frame_chain(0x9999, 0x1000, move |a| mem2.get(&a).copied(), sym),
        ["fn_9999"]
    );
}

#[test]
fn frame_chain_hop_limit_is_one_mebibyte() {
    // Caller fp is a full 1 MiB away — still followed; one byte more is not.
    let memory = |caller: u64| {
        [
            (0x1008u64, 0xAAAAu64),
            (0x1000, caller),
            (caller + 8, 0xBBBB),
        ]
        .into_iter()
        .collect::<std::collections::HashMap<_, _>>()
    };
    let sym = |addr: u64| Some(format!("fn_{addr:x}"));
    let within = walk_frame_chain(
        0x9999,
        0x1000,
        {
            let m = memory(0x1000 + (1 << 20));
            move |a| m.get(&a).copied()
        },
        sym,
    );
    assert_eq!(within.len(), 3);
    let beyond = walk_frame_chain(
        0x9999,
        0x1000,
        {
            let m = memory(0x1000 + (1 << 20) + 1);
            move |a| m.get(&a).copied()
        },
        sym,
    );
    assert_eq!(beyond.len(), 2, "hop past 1MiB ends the chain");
}

#[test]
fn symbol_formats_match_dladdr_paths() {
    let info = SymbolInfo {
        image_path: Some("/usr/lib/libSystem.dylib".into()),
        image_base: 0x1000,
        symbol_name: Some("main".into()),
        symbol_address: 0x2000,
    };
    assert_eq!(
        format_symbol(0x2100, Some(&info)),
        "libSystem.dylib main + 256"
    );
    // Address below the symbol base clamps to +0 like the ternary.
    assert_eq!(
        format_symbol(0x1000, Some(&info)),
        "libSystem.dylib main + 0"
    );
    let no_sym = SymbolInfo {
        image_path: None,
        image_base: 0x800,
        symbol_name: None,
        symbol_address: 0,
    };
    assert_eq!(format_symbol(0x1000, Some(&no_sym)), "? + 2048");
    assert_eq!(format_symbol(0xdead, None), "0xdead");
    assert_eq!(last_path_component("/a/b/c.dylib"), "c.dylib");
    assert_eq!(last_path_component("name"), "name");
}

#[cfg(unix)]
#[test]
fn real_dladdr_symbolizes_this_test() {
    // The seam reads a real symbol: this function's own address resolves.
    let addr = real_dladdr_symbolizes_this_test as *const () as usize as u64;
    let line = symbolize_address(addr).unwrap();
    assert!(line.contains("real_dladdr_symbolizes_this_test"), "{line}");
    assert_eq!(symbolize_address(0), None);
}

#[test]
fn append_log_line_appends_and_creates_the_folder() {
    let dir = tempfile::tempdir().unwrap();
    let log = dir.path().join("deep/nested/hang-stacks.log");
    append_log_line(&log, "one\n").unwrap();
    append_log_line(&log, "two\n").unwrap();
    assert_eq!(std::fs::read_to_string(&log).unwrap(), "one\ntwo\n");
}

// MARK: - QuickAction table

#[test]
fn quick_action_table_and_round_trip() {
    assert_eq!(QUICK_TILES_KEY, "settings.general.quickTiles");
    assert_eq!(MAX_QUICK_TILES, 5);
    assert_eq!(QuickAction::Clips.raw_value(), "tray", "legacy raw kept");
    assert_eq!(QuickAction::ALL.len(), 10);
    for action in QuickAction::ALL {
        assert_eq!(QuickAction::from_raw(action.raw_value()), Some(action));
        assert!(!action.title_key().is_empty() && !action.symbol().is_empty());
    }
    assert_eq!(
        QuickAction::default_tiles(),
        [
            QuickAction::Clips,
            QuickAction::AirDrop,
            QuickAction::Convert
        ]
    );
    let tiles = [QuickAction::Ocr, QuickAction::Trash];
    assert_eq!(
        QuickAction::parse(Some(&QuickAction::serialize(&tiles))),
        tiles
    );
}

#[test]
fn quick_action_parse_defaults_dedupes_and_drops_unknown() {
    assert_eq!(QuickAction::parse(None), QuickAction::default_tiles());
    assert_eq!(QuickAction::parse(Some("")), Vec::<QuickAction>::new());
    let parsed = QuickAction::parse(Some("tray,bogus,convert,tray,copy"));
    assert_eq!(
        parsed,
        [QuickAction::Clips, QuickAction::Convert, QuickAction::Copy],
        "first occurrence wins, unknown raws skipped"
    );
}

// MARK: - FileConverter

#[test]
fn converter_settings_read_the_defaults_contract() {
    // Everything absent → PNG / 0.85 / no folder.
    let s = converter_settings(|_| None, |_| None, |_| None);
    assert_eq!(s, ConverterSettings::default());
    // Unknown raw value still → PNG; smart export off ignores the folder.
    let s = converter_settings(
        |k| match k {
            CONVERT_FORMAT_KEY => Some("WEBP".into()),
            SMART_EXPORT_FOLDER_KEY => Some("/tmp/out".into()),
            _ => None,
        },
        |_| Some(false),
        |k| (k == CONVERT_QUALITY_KEY).then_some(0.5),
    );
    assert_eq!(s.format, ImageFormat::Png);
    assert_eq!(s.quality, 0.5);
    assert_eq!(s.folder, None);
    // On + set → folder lands.
    let s = converter_settings(
        |k| match k {
            CONVERT_FORMAT_KEY => Some("JPEG".into()),
            SMART_EXPORT_FOLDER_KEY => Some("/tmp/out".into()),
            _ => None,
        },
        |k| (k == SMART_EXPORT_KEY).then_some(true),
        |_| None,
    );
    assert_eq!(s.format, ImageFormat::Jpeg);
    assert_eq!(s.folder, Some(PathBuf::from("/tmp/out")));
}

#[test]
fn unique_destination_never_overwrites() {
    let src = Path::new("/in/photo.jpeg");
    let taken: std::collections::HashSet<PathBuf> = [
        PathBuf::from("/in/photo.png"),
        PathBuf::from("/in/photo 2.png"),
    ]
    .into_iter()
    .collect();
    let dest = unique_destination(src, "png", None, |p| taken.contains(p));
    assert_eq!(dest, PathBuf::from("/in/photo 3.png"));

    // Free name, custom folder.
    let dest = unique_destination(src, "png", Some(Path::new("/out")), |_| false);
    assert_eq!(dest, PathBuf::from("/out/photo.png"));
}

#[test]
fn export_plans_pin_presets_and_extensions() {
    assert_eq!(export_plan(MediaKind::Image), None);
    assert_eq!(export_plan(MediaKind::Unsupported), None);
    let movie = export_plan(MediaKind::Movie).unwrap();
    assert_eq!(movie.preset, "AVAssetExportPresetHighestQuality");
    assert_eq!(movie.extension, "mp4");
    let audio = export_plan(MediaKind::Audio).unwrap();
    assert_eq!(audio.preset, "AVAssetExportPresetAppleM4A");
    assert_eq!(audio.extension, "m4a");
    assert_eq!(ImageFormat::Jpeg.file_extension(), "jpg");
    assert_eq!(ImageFormat::Heic.uttype_identifier(), "public.heic");
}

#[test]
fn convert_announcement_and_ocr_outcome() {
    let fail = convert_announcement(0);
    assert_eq!(fail.tint, "#FF9F0A");
    assert_eq!(fail.symbol, "exclamationmark.triangle.fill");
    let one = convert_announcement(1);
    assert_eq!(one.text_key, "Converted 1 file");
    let many = convert_announcement(4);
    assert_eq!(many.text_key, "Converted %lld files");
    assert_eq!(many.count, Some(4));
    assert_eq!(many.tint, "#34D399");

    assert_eq!(
        ocr_outcome(0, true),
        OcrOutcome::NoText,
        "empty beats the switch"
    );
    assert_eq!(ocr_outcome(0, false), OcrOutcome::NoText);
    assert_eq!(ocr_outcome(2, true), OcrOutcome::CopiedToPasteboard);
    assert_eq!(ocr_outcome(2, false), OcrOutcome::SavedToClips);
    assert_eq!(OCR_JOIN, "\n\n");
}

// MARK: - DropLoads

#[test]
fn drop_loads_keep_start_order_and_drop_failures() {
    let mut slots = DropLoadSlots::new(4);
    // Out-of-order completion: 2, 0, 3 (1 failed with None).
    slots.set(2, Some("c"));
    slots.set(0, Some("a"));
    slots.set(3, Some("d"));
    slots.set(1, None);
    assert_eq!(slots.collect(), ["a", "c", "d"]);
}
