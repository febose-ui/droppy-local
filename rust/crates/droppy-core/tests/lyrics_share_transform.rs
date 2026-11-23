//! Batch 10 — lyrics.rs, share.rs, transform.rs.

use droppy_core::lyrics as ly;
use droppy_core::share as sh;
use droppy_core::transform as tr;
use std::collections::HashSet;

// MARK: - Lyrics: settings + keys

#[test]
fn lyrics_settings_keys_and_defaults() {
    assert_eq!(ly::ENABLED_KEY, "settings.droplet.lyrics");
    assert_eq!(ly::CACHE_ENABLED_KEY, "settings.media.lyrics.cache");
    assert_eq!(ly::UNSYNCED_LABEL, "Unsynced");
    // cacheEnabled: absent → on; explicit false → off.
    assert!(ly::cache_enabled(|_| None));
    assert!(!ly::cache_enabled(|_| Some(false)));
    assert!(ly::cache_enabled(|_| Some(true)));
}

#[test]
fn wants_lyrics_requires_enabled_and_source() {
    assert!(!ly::wants_lyrics(false, true));
    assert!(!ly::wants_lyrics(true, false));
    assert!(ly::wants_lyrics(true, true));
}

#[test]
fn track_key_is_artist_unit_separator_track() {
    assert_eq!(ly::track_key("Song", "The Band"), "The Band\u{1F}Song");
}

// MARK: - Lyrics: line lookup

#[test]
fn line_at_returns_last_started_line() {
    let lines = vec![
        ly::Line {
            time: 0.0,
            text: "one".into(),
            approximate: false,
        },
        ly::Line {
            time: 5.0,
            text: "two".into(),
            approximate: false,
        },
        ly::Line {
            time: 9.0,
            text: "three".into(),
            approximate: false,
        },
    ];
    assert_eq!(ly::line_at(&lines, -1.0), None); // before first
    assert_eq!(ly::line_at(&lines, 0.0), Some("one"));
    assert_eq!(ly::line_at(&lines, 7.5), Some("two"));
    assert_eq!(ly::line_at(&lines, 9.0), Some("three"));
    // Empty text reports nil too.
    let lines = vec![ly::Line {
        time: 0.0,
        text: String::new(),
        approximate: false,
    }];
    assert_eq!(ly::line_at(&lines, 10.0), None);
}

// MARK: - Lyrics: plain parsing + distribution

#[test]
fn parse_plain_trims_and_drops_blanks() {
    assert_eq!(
        ly::parse_plain("  hello \n\n  \nworld\nlast  "),
        vec!["hello", "world", "last"]
    );
    assert_eq!(ly::parse_plain(""), Vec::<String>::new());
}

#[test]
fn distribute_spreads_evenly_and_marks_approximate() {
    let texts = vec![
        "a".to_string(),
        "b".to_string(),
        "c".to_string(),
        "d".to_string(),
    ];
    let lines = ly::distribute(&texts, 200.0);
    assert_eq!(lines.len(), 4);
    assert!((lines[0].time - 0.0).abs() < 1e-9);
    assert!((lines[1].time - 50.0).abs() < 1e-9);
    assert!((lines[2].time - 100.0).abs() < 1e-9);
    assert!((lines[3].time - 150.0).abs() < 1e-9);
    assert!(lines.iter().all(|l| l.approximate));
    // No usable duration ⇒ no invented lines.
    assert!(ly::distribute(&texts, 0.0).is_empty());
    assert!(ly::distribute(&texts, -5.0).is_empty());
    assert!(ly::distribute(&[], 100.0).is_empty());
}

// MARK: - Lyrics: LRC parsing

#[test]
fn parse_lrc_reads_tags_and_sorts() {
    let lrc = "[00:10.00] second\n[00:02.50] first\n[00:20.00] third";
    let lines = ly::parse_lrc(lrc);
    assert_eq!(lines.len(), 3);
    assert_eq!(lines[0].time, 2.5);
    assert_eq!(lines[0].text, "first");
    assert_eq!(lines[1].time, 10.0);
    assert_eq!(lines[2].time, 20.0);
    assert!(lines.iter().all(|l| !l.approximate));
}

#[test]
fn parse_lrc_supports_multiple_tags_per_line() {
    let lrc = "[00:01.00][00:30.00] repeated chorus";
    let lines = ly::parse_lrc(lrc);
    assert_eq!(lines.len(), 2);
    assert_eq!(lines[0].time, 1.0);
    assert_eq!(lines[1].time, 30.0);
    assert_eq!(lines[0].text, "repeated chorus");
}

#[test]
fn parse_lrc_ignores_malformed_and_out_of_range() {
    // Seconds ≥ 60 and negative minutes are not tags; the text after a
    // non-tag bracket is still the line's words.
    let lrc = "[99:99.00] bogus\n[-01:10.00] neg\n[mm:ss.xx] junk\n[05:30.75] real\nno tags at all";
    let lines = ly::parse_lrc(lrc);
    assert_eq!(lines.len(), 1);
    assert_eq!(lines[0].time, 330.75);
    assert_eq!(lines[0].text, "real");
}

#[test]
fn parse_lrc_empty_tag_lines_keep_empty_text() {
    // A tag with no words still emits a line (Swift maps every time).
    let lines = ly::parse_lrc("[01:00.00]\n[01:05.00]  ");
    assert_eq!(lines.len(), 2);
    assert_eq!(lines[0].text, "");
}

// MARK: - Lyrics: buildLines

#[test]
fn build_lines_prefers_valid_synced() {
    let fetched = ly::Fetched {
        synced: Some("[00:01.00] hi".into()),
        plain: Some("plain one\nplain two".into()),
    };
    let (lines, approximate) = ly::build_lines(Some(&fetched), 100.0);
    assert!(!approximate);
    assert_eq!(lines.len(), 1);
    assert_eq!(lines[0].text, "hi");
}

#[test]
fn build_lines_falls_back_to_plain_when_synced_useless() {
    // Synced present but parses to nothing → plain path, flagged.
    let fetched = ly::Fetched {
        synced: Some("no tags here".into()),
        plain: Some("alpha\nbeta".into()),
    };
    let (lines, approximate) = ly::build_lines(Some(&fetched), 60.0);
    assert!(approximate);
    assert_eq!(lines.len(), 2);
    assert!((lines[1].time - 30.0).abs() < 1e-9);
}

#[test]
fn build_lines_handles_missing_fetch() {
    let (lines, approximate) = ly::build_lines(None, 60.0);
    assert!(lines.is_empty());
    assert!(!approximate);
    // Both fields absent → empty, not approximate.
    let fetched = ly::Fetched::default();
    let (lines, approximate) = ly::build_lines(Some(&fetched), 60.0);
    assert!(lines.is_empty());
    assert!(!approximate);
}

// MARK: - Lyrics: fetch URL + decode

#[test]
fn fetch_url_carries_only_track_artist_duration() {
    let url = ly::fetch_url("My Song", "An Artist", 243.6).unwrap();
    assert!(url.starts_with("https://lrclib.net/api/get?"));
    assert!(url.contains("track_name=My+Song"));
    assert!(url.contains("artist_name=An+Artist"));
    assert!(url.contains("duration=244")); // rounded
                                           // Non-positive duration is simply not sent.
    let url = ly::fetch_url("T", "A", 0.0).unwrap();
    assert!(!url.contains("duration="));
}

#[test]
fn decode_fetch_keeps_either_field() {
    let json = serde_json::json!({"syncedLyrics": "[00:01.00] x"});
    assert!(ly::decode_fetch(&json).is_some());
    let json = serde_json::json!({"plainLyrics": "words"});
    assert!(ly::decode_fetch(&json).is_some());
    // Both empty/missing → None.
    let json = serde_json::json!({"syncedLyrics": "", "plainLyrics": null});
    assert!(ly::decode_fetch(&json).is_none());
    let json = serde_json::json!({"other": "data"});
    assert!(ly::decode_fetch(&json).is_none());
}

// MARK: - Lyrics: cache

#[test]
fn cache_key_is_fnv1a_hex() {
    // FNV-1a 64 of "artist\u{1F}track" — verify algorithm properties:
    // stable, 16 lowercase hex chars, no raw text, order-sensitive.
    let key = ly::cache_key("Song", "Band");
    assert_eq!(key.len(), 16);
    assert!(key
        .chars()
        .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()));
    assert_eq!(key, ly::cache_key("Song", "Band"));
    assert_ne!(key, ly::cache_key("Band", "Song"));
    // Independently recompute to pin the constants.
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for b in "Band\u{1F}Song".as_bytes() {
        hash ^= u64::from(*b);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    assert_eq!(key, format!("{hash:016x}"));
}

#[test]
fn evictable_returns_oldest_first() {
    let files = vec![
        ("a".to_string(), 3.0),
        ("b".to_string(), 1.0),
        ("c".to_string(), 2.0),
    ];
    // Under limit → nothing.
    assert!(ly::evictable(&files, 3).is_empty());
    // Over by one → oldest goes.
    assert_eq!(ly::evictable(&files, 2), vec!["b".to_string()]);
    assert_eq!(
        ly::evictable(&files, 1),
        vec!["b".to_string(), "c".to_string()]
    );
}

#[test]
fn cache_save_load_round_trip_and_evicts() {
    let dir = std::env::temp_dir().join(format!("droppy-lyrics-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let entry = ly::LyricsCacheEntry {
        track: "Song".into(),
        artist: "Band".into(),
        synced_lyrics: Some("[00:01.00] hi".into()),
        plain_lyrics: None,
        saved_at: 700_000_000.0,
    };
    let list = |dir: &std::path::Path| {
        let mut out: Vec<(String, f64)> = std::fs::read_dir(dir)
            .map(|rd| {
                rd.filter_map(|e| e.ok())
                    .map(|e| {
                        let name = e.file_name().to_string_lossy().into_owned();
                        let mtime = e
                            .metadata()
                            .and_then(|m| m.modified())
                            .ok()
                            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                            .map(|d| d.as_secs_f64())
                            .unwrap_or(0.0);
                        (name, mtime)
                    })
                    .collect()
            })
            .unwrap_or_default();
        out.sort_by(|a, b| a.0.cmp(&b.0));
        out
    };
    let remove = |p: &std::path::Path| {
        let _ = std::fs::remove_file(p);
    };
    assert!(ly::cache_save(
        &entry,
        "k1",
        &dir,
        ly::CACHE_LIMIT,
        list,
        remove
    ));
    let loaded = ly::cache_load(&dir, "k1").unwrap();
    assert_eq!(loaded.track, "Song");
    assert_eq!(loaded.synced_lyrics.as_deref(), Some("[00:01.00] hi"));
    // File is at <key>.json; key never contains song text.
    assert!(dir.join("k1.json").exists());
    // Eviction with limit 0 clears everything.
    assert!(ly::cache_save(&entry, "k2", &dir, 0, list, remove));
    assert!(!dir.join("k1.json").exists());
    assert!(!dir.join("k2.json").exists());
    // Malformed file → None, not a crash.
    std::fs::write(dir.join("bad.json"), b"not json").unwrap();
    assert!(ly::cache_load(&dir, "bad").is_none());
    let _ = std::fs::remove_dir_all(&dir);
}

// MARK: - Share: settings + limits

#[test]
fn share_output_folder_reads_non_empty() {
    assert_eq!(sh::OUTPUT_FOLDER_KEY, "settings.share.outputFolder");
    assert_eq!(sh::read_output_folder(|_| None), None);
    assert_eq!(sh::read_output_folder(|_| Some(String::new())), None);
    assert_eq!(
        sh::read_output_folder(|_| Some("/tmp/out".into())),
        Some("/tmp/out".to_string())
    );
}

#[test]
fn share_limits_are_20_items_and_2gb() {
    assert_eq!(sh::MAX_ITEMS, 20);
    assert_eq!(sh::MAX_TOTAL_BYTES, 2 * 1024 * 1024 * 1024);
    assert!(!sh::within_item_count(0));
    assert!(sh::within_item_count(1));
    assert!(sh::within_item_count(20));
    assert!(!sh::within_item_count(21));
    assert!(sh::within_total_size(0));
    assert!(sh::within_total_size(sh::MAX_TOTAL_BYTES));
    assert!(!sh::within_total_size(sh::MAX_TOTAL_BYTES + 1));
}

#[test]
fn unique_destination_numbers_and_falls_back() {
    // No collisions → bare name.
    let d = sh::unique_destination("Share", "zip", "/tmp", |_| false);
    assert_eq!(d, "/tmp/Share.zip");
    // One collision → " 2".
    let d = sh::unique_destination("Share", "zip", "/tmp", |p| p == "/tmp/Share.zip");
    assert_eq!(d, "/tmp/Share 2.zip");
    // Blank base → "Droppy Share".
    let d = sh::unique_destination("   ", "zip", "/tmp", |_| false);
    assert_eq!(d, "/tmp/Droppy Share.zip");
    // Whitespace-only name in the non-blank case keeps verbatim (Swift
    // checks `isEmpty`, not trimmed — but blank check does trim).
    let d = sh::unique_destination("a b", "zip", "/tmp", |_| false);
    assert_eq!(d, "/tmp/a b.zip");
}

#[test]
fn total_bytes_flags_unknown() {
    let (bytes, unknown) = sh::total_bytes([Some(10), None, Some(5), Some(-1)].into_iter());
    assert_eq!(bytes, 15);
    assert!(unknown);
    let (bytes, unknown) = sh::total_bytes([Some(10), Some(5)].into_iter());
    assert_eq!(bytes, 15);
    assert!(!unknown);
}

#[test]
fn share_size_formatted_appends_plus_when_unknown() {
    assert_eq!(
        sh::share_size_formatted(1500, false, |b| format!("{b} B")),
        "1500 B"
    );
    assert_eq!(
        sh::share_size_formatted(1500, true, |b| format!("{b} B")),
        "1500 B+"
    );
}

// MARK: - Share: validation

fn input(name: &str) -> sh::ShareInput {
    sh::ShareInput {
        is_local_file: true,
        name: name.to_string(),
        exists: true,
        readable: true,
        size: Some(100),
    }
}

#[test]
fn validate_empty_selection() {
    let result = sh::validate(&[]);
    assert_eq!(result.rejections, vec![sh::ShareRejection::EmptySelection]);
    assert!(!result.is_valid());
}

#[test]
fn validate_rejects_remote_missing_unreadable() {
    let mut remote = input("link.url");
    remote.is_local_file = false;
    let mut missing = input("gone.txt");
    missing.exists = false;
    let mut locked = input("locked.txt");
    locked.readable = false;
    let result = sh::validate(&[remote, missing, locked, input("ok.txt")]);
    assert_eq!(result.accepted, vec!["ok.txt".to_string()]);
    assert_eq!(
        result.rejections,
        vec![
            sh::ShareRejection::Remote("link.url".into()),
            sh::ShareRejection::Missing("gone.txt".into()),
            sh::ShareRejection::Unreadable("locked.txt".into()),
        ]
    );
    assert!(!result.is_valid());
    assert_eq!(result.total_bytes, 100);
    assert!(!result.size_is_unknown);
}

#[test]
fn validate_enforces_item_and_size_limits() {
    // 21 items → tooManyItems.
    let inputs: Vec<sh::ShareInput> = (0..21).map(|i| input(&format!("f{i}"))).collect();
    let result = sh::validate(&inputs);
    assert!(result
        .rejections
        .contains(&sh::ShareRejection::TooManyItems(21)));
    // 3 GB → tooLarge.
    let mut big = input("big.mov");
    big.size = Some(3 * 1024 * 1024 * 1024);
    let result = sh::validate(&[big]);
    assert!(result
        .rejections
        .contains(&sh::ShareRejection::TooLarge(3 * 1024 * 1024 * 1024)));
    // Unknown size doesn't inflate the total but flags it.
    let mut mystery = input("mystery.dat");
    mystery.size = None;
    let result = sh::validate(&[mystery]);
    assert_eq!(result.total_bytes, 0);
    assert!(result.size_is_unknown);
    assert!(result.is_valid());
}

#[test]
fn rejection_descriptions_match_swift_strings() {
    let fmt = |b: i64| format!("{b} B");
    assert_eq!(
        sh::ShareRejection::Missing("x.txt".into()).description(fmt),
        "x.txt is missing."
    );
    assert_eq!(
        sh::ShareRejection::Remote("y".into()).description(fmt),
        "y is not on this Mac."
    );
    assert_eq!(
        sh::ShareRejection::TooManyItems(30).description(fmt),
        "Pick at most 20 items (got 30)."
    );
    assert_eq!(
        sh::ShareRejection::TooLarge(5).description(fmt),
        format!(
            "That\u{2019}s 5 B — the limit is {}.",
            fmt(sh::MAX_TOTAL_BYTES)
        )
    );
    assert_eq!(
        sh::ShareRejection::EmptySelection.description(fmt),
        "Nothing selected."
    );
}

#[test]
fn hosted_share_is_honest() {
    assert_eq!(sh::HOSTED_LABEL, "Hosted link — Coming later");
    assert!(sh::HOSTED_REASON.contains("Coming later"));
}

#[test]
fn local_zip_args_match_swift_order() {
    let args = sh::local_zip_args("/tmp/out.zip", &["./a".to_string(), "./b".to_string()]);
    assert_eq!(args, vec!["-q", "-y", "-r", "/tmp/out.zip", "./a", "./b"]);
    assert_eq!(
        sh::ZipFailure::EmptySelection.description(),
        "Nothing to zip."
    );
    assert_eq!(
        sh::ZipFailure::CommandFailed(String::new()).description(),
        "Couldn\u{2019}t make the zip."
    );
    assert_eq!(
        sh::ZipFailure::CommandFailed("exit 9: err".into()).description(),
        "exit 9: err"
    );
}

#[test]
fn output_device_filter_and_display() {
    let devices = vec![
        sh::OutputDevice {
            id: 1,
            name: "Speakers".into(),
        },
        sh::OutputDevice {
            id: 2,
            name: "  ".into(),
        }, // blank → dropped
        sh::OutputDevice {
            id: 3,
            name: "AirPods".into(),
        },
        sh::OutputDevice {
            id: 1,
            name: "Dup".into(),
        }, // same id → dropped
    ];
    let out = sh::filtered_devices(&devices, None);
    assert_eq!(out.len(), 2);
    assert_eq!(out[0].id, 1);
    assert_eq!(out[1].id, 3);
    // Current leads.
    let out = sh::filtered_devices(&devices, Some(3));
    assert_eq!(out[0].id, 3);
    // Unknown current id → order preserved.
    let out = sh::filtered_devices(&devices, Some(99));
    assert_eq!(out[0].id, 1);
    let d = sh::OutputDevice {
        id: 7,
        name: "  Padded  ".into(),
    };
    assert_eq!(sh::device_display_name(&d), "Padded");
}

// MARK: - Transform: kinds table

#[test]
fn transform_kind_raw_values_and_table() {
    assert_eq!(tr::TransformKind::ALL.len(), 16);
    assert_eq!(tr::TransformKind::Zip.raw_value(), "zip");
    assert_eq!(tr::TransformKind::MakeGif.raw_value(), "makeGIF");
    assert_eq!(tr::TransformKind::CompressPdf.raw_value(), "compressPDF");
    assert_eq!(tr::TransformKind::Extract7zRar.raw_value(), "extract7zRAR");
    // Raw values are unique.
    let raws: HashSet<_> = tr::TransformKind::ALL
        .iter()
        .map(|k| k.raw_value())
        .collect();
    assert_eq!(raws.len(), 16);
    // Sections and symbols are filled for every kind.
    for kind in tr::TransformKind::ALL {
        assert!(!kind.section().is_empty());
        assert!(!kind.symbol().is_empty());
        assert!(!kind.title().is_empty());
        assert!(!kind.detail().is_empty());
    }
    assert_eq!(tr::TransformKind::StripMetadata.section(), "Clean up");
    assert_eq!(tr::TransformKind::TrimVideo.section(), "Video");
    // Only extract7zRAR can be dimmed.
    assert_eq!(
        tr::TransformKind::Zip.unavailable_reason(false, false),
        None
    );
    assert_eq!(
        tr::TransformKind::Extract7zRar.unavailable_reason(false, false),
        Some(tr::coming_later_label())
    );
    assert_eq!(
        tr::TransformKind::Extract7zRar.unavailable_reason(true, false),
        None
    );
}

#[test]
fn transform_progress_semantics() {
    assert_eq!(tr::TransformProgress::STARTED.fraction, None);
    assert_eq!(tr::TransformProgress::FINISHED.fraction, Some(1.0));
    assert_eq!(tr::TransformProgress::of(1, 2).fraction, Some(0.5));
    assert_eq!(tr::TransformProgress::of(9, 3).fraction, Some(1.0)); // clamped
    assert_eq!(tr::TransformProgress::of(1, 0).fraction, None);
}

#[test]
fn file_category_prefers_archive_extensions() {
    let conforms = |_: &str| (false, false, false);
    assert_eq!(
        tr::file_category("ZIP", conforms),
        tr::FileCategory::ArchiveZip
    );
    assert_eq!(
        tr::file_category("tgz", conforms),
        tr::FileCategory::ArchiveTar
    );
    assert_eq!(
        tr::file_category("7z", conforms),
        tr::FileCategory::ArchiveOther
    );
    assert_eq!(
        tr::file_category("rar", conforms),
        tr::FileCategory::ArchiveOther
    );
    assert_eq!(tr::file_category("bin", conforms), tr::FileCategory::Other);
    // UTType conformance decides the rest.
    let image = |_: &str| (true, false, false);
    assert_eq!(tr::file_category("heic", image), tr::FileCategory::Image);
    let movie = |_: &str| (false, true, false);
    assert_eq!(tr::file_category("mov", movie), tr::FileCategory::Video);
    let pdf = |_: &str| (false, false, true);
    assert_eq!(tr::file_category("pdf", pdf), tr::FileCategory::Pdf);
}

#[test]
fn applicability_matrix() {
    use tr::FileCategory::*;
    use tr::TransformKind::*;
    let zip = &[ArchiveZip];
    let tar = &[ArchiveTar];
    let img1 = &[Image];
    let img2 = &[Image, Image];
    let pdf1 = &[Pdf];
    let pdf2 = &[Pdf, Pdf];
    let vid = &[Video];
    // Empty selection applies to nothing.
    assert!(!tr::is_applicable(Zip, &[]));
    // Archives.
    assert!(tr::is_applicable(Zip, img2));
    assert!(tr::is_applicable(TarArchive, &[Image, Video]));
    assert!(tr::is_applicable(Unzip, zip));
    assert!(!tr::is_applicable(Unzip, tar));
    assert!(!tr::is_applicable(Unzip, &[ArchiveZip, ArchiveZip]));
    assert!(tr::is_applicable(Extract7zRar, &[ArchiveOther]));
    // Images.
    assert!(tr::is_applicable(ResizeImage, img1));
    assert!(!tr::is_applicable(ResizeImage, img2));
    assert!(tr::is_applicable(MakeGif, img2));
    assert!(!tr::is_applicable(MakeGif, img1));
    assert!(tr::is_applicable(RemoveBackground, img1));
    assert!(!tr::is_applicable(RemoveBackground, pdf1));
    // Video.
    assert!(tr::is_applicable(TrimVideo, vid));
    assert!(!tr::is_applicable(TrimVideo, img1));
    // PDF.
    assert!(tr::is_applicable(CombinePdf, pdf2));
    assert!(!tr::is_applicable(CombinePdf, pdf1));
    assert!(tr::is_applicable(SplitPdf, pdf1));
    assert!(tr::is_applicable(CompressPdf, pdf1));
    // Strip metadata: image or PDF.
    assert!(tr::is_applicable(StripMetadata, img1));
    assert!(tr::is_applicable(StripMetadata, pdf1));
    assert!(!tr::is_applicable(StripMetadata, vid));
    // Mixed categories fail single-kind checks.
    assert!(!tr::is_applicable(ResizeImage, &[Image, Video]));
}

#[test]
fn transform_options_defaults() {
    let o = tr::TransformOptions::default();
    assert_eq!(o.target_bytes, 2_000_000);
    assert_eq!(o.resize_mode, tr::ResizeMode::Fit);
    assert_eq!(o.resize_width, 1024);
    assert_eq!(o.rotation_degrees, 90);
    assert_eq!(o.trim_end, 86_400.0);
    assert_eq!(o.gif_frame_duration, 0.1);
    assert_eq!(o.page_ranges, "1");
}

#[test]
fn transform_error_keys() {
    assert!(tr::TransformError::Unreadable
        .message_key()
        .contains("read"));
    assert_eq!(
        tr::TransformError::NotAvailable("custom".into()).message_key(),
        "custom"
    );
}

// MARK: - Transform: archive service

#[test]
fn executable_search_dirs_standard_then_path() {
    let dirs = tr::executable_search_dirs(Some("/x:/y"));
    assert_eq!(
        &dirs[..5],
        &[
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/opt/local/bin"
        ]
    );
    assert_eq!(&dirs[5..], &["/x", "/y"]);
    // Empty PATH env still has the standard five.
    assert_eq!(tr::executable_search_dirs(None).len(), 5);
}

#[test]
fn find_executable_scans_dir_then_name() {
    // Directory is the outer loop — "/a/7za" (first dir) beats "/b/7z".
    let found = tr::find_executable(&["7z", "7za"], &["/a".to_string(), "/b".to_string()], |p| {
        p == "/b/7z" || p == "/a/7za"
    });
    assert_eq!(found.as_deref(), Some("/a/7za"));
    assert_eq!(
        tr::find_executable(&["nope"], &["/a".to_string()], |_| false),
        None
    );
    assert_eq!(tr::SEVEN_ZIP_NAMES, ["7z", "7za", "7zz"]);
    assert_eq!(tr::RAR_NAMES, ["unrar", "unar"]);
    assert_eq!(
        tr::ANY_EXTRACTOR_NAMES,
        ["7z", "7za", "7zz", "unar", "unrar"]
    );
}

#[test]
fn tool_reason_dimming() {
    assert_eq!(tr::tool_reason(true, false), None);
    assert_eq!(tr::tool_reason(false, true), None);
    assert_eq!(
        tr::tool_reason(false, false),
        Some("Coming later — install a 7z/RAR tool")
    );
}

#[test]
fn standardize_path_resolves_dots() {
    assert_eq!(tr::standardize_path("/a/b/../c.txt"), "/a/c.txt");
    assert_eq!(tr::standardize_path("/a/./b"), "/a/b");
    assert_eq!(tr::standardize_path("/a//b"), "/a/b");
}

#[test]
fn sources_by_parent_groups_and_leading_dash_guard() {
    // Different folders, unique names → one group per parent, "./name".
    let groups = tr::sources_by_parent(&[
        "/tmp/a/one.txt".to_string(),
        "/tmp/b/two.txt".to_string(),
        "/tmp/a/three.txt".to_string(),
    ]);
    assert_eq!(
        groups,
        vec![
            (
                "/tmp/a".to_string(),
                vec!["./one.txt".to_string(), "./three.txt".to_string()]
            ),
            ("/tmp/b".to_string(), vec!["./two.txt".to_string()]),
        ]
    );
    // Duplicate basename across folders → shared ancestor + relative path.
    let groups = tr::sources_by_parent(&["/a/x/same.txt".to_string(), "/a/y/same.txt".to_string()]);
    assert_eq!(
        groups,
        vec![(
            "/a".to_string(),
            vec!["./x/same.txt".to_string(), "./y/same.txt".to_string()]
        )]
    );
    // A name starting with "-" is still guarded by "./".
    let groups = tr::sources_by_parent(&["/tmp/-rf.txt".to_string()]);
    assert_eq!(groups[0].1[0], "./-rf.txt");
}

#[test]
fn archive_argument_builders() {
    assert_eq!(
        tr::zip_arguments("/d/out.zip", &["./a".to_string()]),
        vec!["-r", "-q", "-y", "/d/out.zip", "./a"]
    );
    assert_eq!(
        tr::unzip_arguments("/a/z.zip", "/d"),
        vec!["-n", "-q", "/a/z.zip", "-d", "/d"]
    );
    assert_eq!(
        tr::tar_extract_arguments("/a/t.tar", "/d"),
        vec!["-xf", "/a/t.tar", "-C", "/d"]
    );
    // tar create emits -C per parent group.
    let args = tr::tar_create_arguments("/d/out.tar", &["/p/f".to_string()]);
    assert_eq!(args, vec!["-cf", "/d/out.tar", "-C", "/p", "./f"]);
    // unrar destination keeps its trailing "/".
    assert_eq!(
        tr::unrar_extract_arguments("/a/x.rar", "/d"),
        vec!["x", "-y", "/a/x.rar", "/d/"]
    );
    // Per-tool pick.
    assert_eq!(
        tr::extract_7zrar_arguments("/opt/homebrew/bin/7zz", "/a/x.7z", "/d"),
        vec!["x", "-y", "-o/d", "/a/x.7z"]
    );
    assert_eq!(
        tr::extract_7zrar_arguments("/opt/homebrew/bin/unar", "/a/x.7z", "/d"),
        vec!["-f", "-d", "/d", "/a/x.7z"]
    );
    assert_eq!(
        tr::extract_7zrar_arguments("/usr/local/bin/unrar", "/a/x.rar", "/d"),
        vec!["x", "-y", "/a/x.rar", "/d/"]
    );
}

#[test]
fn unique_destinations_never_overwrite() {
    // extractDestination strips ext, numbers on collision.
    let d = tr::extract_destination("/a/my archive.zip", None, |_| false);
    assert_eq!(d, "/a/my archive");
    let d = tr::extract_destination("/a/x.zip", Some("/out"), |_| false);
    assert_eq!(d, "/out/x");
    let d = tr::extract_destination("/a/x.zip", None, |p| p == "/a/x");
    assert_eq!(d, "/a/x 2");
    assert_eq!(tr::unique_file("n", "png", "/f", |_| false), "/f/n.png");
    assert_eq!(
        tr::unique_file("n", "png", "/f", |p| p == "/f/n.png"),
        "/f/n 2.png"
    );
}

// MARK: - Transform: video / gif / background

#[test]
fn video_range_clamping() {
    assert_eq!(tr::VIDEO_MINIMUM_LENGTH, 0.2);
    // Normal clamp into duration.
    let (a, b) = tr::clamped_video_range(-5.0, 8.0, Some(10.0));
    assert_eq!((a, b), (0.0, 8.0));
    // End past duration clamps to duration.
    let (_, b) = tr::clamped_video_range(2.0, 99.0, Some(10.0));
    assert_eq!(b, 10.0);
    // Range shorter than minimum at the end: slide left so it fits.
    let (a, b) = tr::clamped_video_range(9.9, 10.0, Some(10.0));
    assert_eq!((a, b), (9.8, 10.0));
    // Tiny file → whole thing.
    let (a, b) = tr::clamped_video_range(0.0, 0.1, Some(0.1));
    assert_eq!((a, b), (0.0, 0.1));
    // Unknown duration → minimum enforced only.
    let (a, b) = tr::clamped_video_range(3.0, 3.05, None);
    assert_eq!((a, b), (3.0, 3.2));
    // Non-finite end → start + minimum.
    let (a, b) = tr::clamped_video_range(2.0, f64::NAN, None);
    assert_eq!((a, b), (2.0, 2.2));
}

#[test]
fn gif_bounds_and_delay() {
    assert_eq!(tr::GIF_MAX_FRAMES, 50);
    assert_eq!(tr::GIF_MAX_DIMENSION, 480.0);
    assert_eq!(tr::bounded_frame_count(60, 50), 50);
    assert_eq!(tr::bounded_frame_count(30, 50), 30);
    // Centisecond clamp 2…65535, non-finite → 10.
    assert_eq!(tr::gif_frame_delay(0.1), 10);
    assert_eq!(tr::gif_frame_delay(0.001), 2);
    assert_eq!(tr::gif_frame_delay(1000.0), 65_535);
    assert_eq!(tr::gif_frame_delay(f64::NAN), 10);
    assert_eq!(tr::gif_frame_delay(f64::INFINITY), 10);
    // scaledSize caps the longest edge.
    assert_eq!(tr::gif_scaled_size(960.0, 480.0, 480.0), (480.0, 240.0));
    assert_eq!(tr::gif_scaled_size(100.0, 100.0, 480.0), (100.0, 100.0));
}

#[test]
fn background_remover_labels() {
    assert_eq!(tr::background_availability_label(true), None);
    assert_eq!(
        tr::background_availability_label(false),
        Some("Coming later — background removal needs macOS 14 or later")
    );
}

// MARK: - Transform: image geometry

#[test]
fn resize_geometry() {
    assert_eq!(tr::normalized_degrees(-90), 270);
    assert_eq!(tr::normalized_degrees(450), 90);
    // fit preserves aspect inside bounds.
    assert_eq!(tr::fit_size((100.0, 50.0), (200.0, 200.0)), (200.0, 100.0));
    // degenerate input returns bounds.
    assert_eq!(tr::fit_size((0.0, 0.0), (5.0, 5.0)), (5.0, 5.0));
    // fill may overflow.
    assert_eq!(tr::fill_size((100.0, 50.0), (200.0, 200.0)), (400.0, 200.0));
    assert_eq!(tr::exact_size(0, -3), (1.0, 1.0));
    // 90/270 swap axes.
    assert_eq!(tr::rotated_size((100.0, 50.0), 90), (50.0, 100.0));
    assert_eq!(tr::rotated_size((100.0, 50.0), 180), (100.0, 50.0));
    assert_eq!(tr::rotated_size((100.0, 50.0), -270), (50.0, 100.0));
    assert_eq!(tr::ResizeMode::Fill.title(), "Fill");
}

// MARK: - Transform: media compress

#[test]
fn quality_steps_are_exact_tenths() {
    let steps = tr::quality_steps();
    assert_eq!(steps.len(), 9);
    assert_eq!(steps[0], 0.9);
    assert_eq!(steps[8], 0.1);
    // Exact tenths — the 0.1 floor is present.
    assert!(steps.iter().any(|q| (*q - 0.1).abs() < f64::EPSILON));
}

#[test]
fn best_quality_picks_highest_that_fits() {
    let qualities = tr::quality_steps();
    // Highest tried first — 0.9's size 90 already fits the 100 target.
    let q = tr::best_quality(100, &qualities, |q| (q * 100.0) as i64);
    assert_eq!(q, 0.9);
    let q = tr::best_quality(50, &qualities, |q| (q * 100.0) as i64);
    assert_eq!(q, 0.5);
    // Nothing fits → lowest.
    let q = tr::best_quality(5, &qualities, |q| (q * 100.0) as i64);
    assert_eq!(q, 0.1);
    // Empty table → 0.1.
    assert_eq!(tr::best_quality(0, &[], |_| 0), 0.1);
}

#[test]
fn target_bitrate_and_presets() {
    // Unusable duration → floor.
    assert_eq!(tr::target_bitrate(1000, 0.0), 100_000);
    assert_eq!(tr::target_bitrate(1000, f64::NAN), 100_000);
    // Clamped to 100k..20M.
    assert_eq!(tr::target_bitrate(1, 100.0), 100_000);
    assert_eq!(tr::target_bitrate(1_000_000_000, 1.0), 20_000_000);
    // Middle: 1MB over 10s = 800 kbps.
    assert_eq!(tr::target_bitrate(1_000_000, 10.0), 800_000);
    // Preset bands.
    assert_eq!(
        tr::preset_for_bitrate(799_999),
        "AVAssetExportPresetLowQuality"
    );
    assert_eq!(
        tr::preset_for_bitrate(800_000),
        "AVAssetExportPresetMediumQuality"
    );
    assert_eq!(
        tr::preset_for_bitrate(2_499_999),
        "AVAssetExportPresetMediumQuality"
    );
    assert_eq!(
        tr::preset_for_bitrate(2_500_000),
        "AVAssetExportPresetHighestQuality"
    );
    assert_eq!(
        tr::preset_label("AVAssetExportPresetLowQuality"),
        "Low quality"
    );
    assert_eq!(tr::preset_label("anything"), "High quality");
}

// MARK: - Transform: metadata stripper

#[test]
fn metadata_keys_and_removed_fields() {
    assert_eq!(
        tr::IMAGE_METADATA_KEYS,
        ["{Exif}", "{TIFF}", "{GPS}", "{ExifAux}", "{IPTC}"]
    );
    assert_eq!(tr::PDF_METADATA_KEYS.len(), 8);
    let mut present: HashSet<String> = HashSet::new();
    present.insert("{GPS}".to_string());
    present.insert("{Exif}".to_string());
    present.insert("Other".to_string());
    // Stable order follows the key table, not the set.
    assert_eq!(
        tr::removed_fields(&present, tr::StripTarget::Image),
        vec!["EXIF", "GPS"]
    );
    present.insert("Title".to_string());
    assert_eq!(
        tr::removed_fields(&present, tr::StripTarget::Pdf),
        vec!["Title"]
    );
    assert_eq!(tr::metadata_label("{ExifAux}"), "EXIF auxiliary");
    assert_eq!(tr::metadata_label("Unknown"), "Unknown");
}

// MARK: - Transform: pdf ranges

#[test]
fn parse_page_ranges() {
    // 1-based in, 0-based out, sorted unique.
    assert_eq!(tr::parse_page_ranges("1-3,5", 10), vec![0, 1, 2, 4]);
    // Open-ended: "7-" runs to pageCount.
    assert_eq!(tr::parse_page_ranges("7-", 8), vec![6, 7]);
    // Out-of-range single ignored; range clamped.
    assert_eq!(tr::parse_page_ranges("0,99", 5), Vec::<i64>::new());
    assert_eq!(tr::parse_page_ranges("4-999999999", 5), vec![3, 4]);
    // Reversed range still works via min/max.
    assert_eq!(tr::parse_page_ranges("3-1", 5), vec![0, 1, 2]);
    // Malformed parts skipped, empty parts skipped.
    assert_eq!(tr::parse_page_ranges("abc,2,-3,1-", 4), vec![0, 1, 2, 3]);
    // "-3": first is empty → can't parse → skip; wait: splitn gives
    // ["", "3"] — first empty fails parse → skipped. "1-" → [1..=pageCount].
    assert_eq!(tr::parse_page_ranges("-3", 10), Vec::<i64>::new());
    // No pages → empty.
    assert_eq!(tr::parse_page_ranges("1-3", 0), Vec::<i64>::new());
    // Whitespace trimmed.
    assert_eq!(tr::parse_page_ranges(" 2 , 3 - 4 ", 5), vec![1, 2, 3]);
}

#[test]
fn export_progress_clamps_and_finishes_on_completed() {
    assert_eq!(tr::export_progress_fraction(-0.5), 0.0);
    assert_eq!(tr::export_progress_fraction(0.5), 0.5);
    assert_eq!(tr::export_progress_fraction(1.2), 1.0);
    assert!(tr::export_reports_finished(true));
    assert!(!tr::export_reports_finished(false));
}
