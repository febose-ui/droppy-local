//! Batch 9 regression pins — `liveact.rs`, `nowplaying.rs`, `stats.rs`,
//! `notch.rs` cover math.

use droppy_core::liveact::*;
use droppy_core::notch::{cover_frames, cover_strip_frame, Rect};
use droppy_core::nowplaying::*;
use droppy_core::stats::*;
use std::collections::{HashMap, HashSet};

fn activity(id: u64, kind: ActivityKind, symbol: &str) -> Activity {
    let mut a = Activity::new(id, symbol, "#FFF", "t");
    a.kind = kind;
    a
}

#[test]
fn queue_inserting_orders_by_rank_stably_and_caps() {
    let mut queue = vec![
        activity(1, ActivityKind::Generic, "wifi"),
        activity(2, ActivityKind::Generic, "wifi"),
    ];
    // An un-kind'd approval symbol still ranks high.
    queue = queue_inserting(
        activity(3, ActivityKind::Generic, "hand.raised.fill"),
        &queue,
        4,
    );
    assert_eq!(queue[0].id, 3);
    assert_eq!(queue[1].id, 1);
    // Same-rank inserts keep arrival order.
    queue = queue_inserting(activity(4, ActivityKind::Generic, "wifi"), &queue, 4);
    assert_eq!(
        queue.iter().map(|a| a.id).collect::<Vec<_>>(),
        vec![3, 1, 2, 4]
    );
    // Fifth drops the lowest-priority oldest card.
    queue = queue_inserting(activity(5, ActivityKind::Download, "d"), &queue, 4);
    assert_eq!(
        queue.iter().map(|a| a.id).collect::<Vec<_>>(),
        vec![3, 5, 1, 2]
    );
    // Same id replaces, never duplicates — and the replacement re-sorts
    // on its own rank (a generic 5 falls behind the rank-2 approval).
    queue = queue_inserting(activity(5, ActivityKind::Generic, "wifi"), &queue, 4);
    assert_eq!(
        queue.iter().map(|a| a.id).collect::<Vec<_>>(),
        vec![3, 1, 2, 5]
    );
    assert!(queue_inserting(activity(9, ActivityKind::Generic, "x"), &queue, 0).is_empty());
}

#[test]
fn rail_expire_eject_and_stop_recording() {
    let mut rail = LiveRail::new(4);
    rail.show(activity(1, ActivityKind::Generic, "wifi"));
    rail.show(activity(2, ActivityKind::Generic, "wifi"));
    // current is the last-shown card even when the rail orders otherwise.
    assert_eq!(rail.current.as_ref().unwrap().id, 2);
    assert!(!rail.expire(99));
    assert!(rail.expire(2));
    assert_eq!(rail.current.as_ref().unwrap().id, 1);
    // A second expire of the same id is a no-op.
    assert!(!rail.expire(2));

    let mut eject = activity(3, ActivityKind::Generic, "externaldrive.fill");
    eject.eject_volume = Some("file:///Volumes/USB".to_string());
    eject.action = Some(ActivityAction::Eject("file:///Volumes/USB".to_string()));
    rail.show(eject);
    let mut rec = activity(4, ActivityKind::ScreenRecording, "rect");
    rec.action = Some(ActivityAction::StopScreenRecording);
    rail.show(rec);
    let cancelled = rail.eject("file:///Volumes/USB");
    assert_eq!(cancelled, vec![3]);
    let cancelled = rail.stop_screen_recording();
    assert_eq!(cancelled, vec![4]);
    assert_eq!(rail.queue.iter().map(|a| a.id).collect::<Vec<_>>(), vec![1]);
}

#[test]
fn live_keys_and_display_decisions() {
    // Stored value wins; the four new readers default off, old ones on.
    let get = |_: &str| None;
    assert!(!settings_enabled("downloads", get));
    assert!(!settings_enabled("wifiName", get));
    assert!(settings_enabled("capsLock", get));
    assert!(settings_enabled("offline", get));
    let get_on = |k: &str| (k == "settings.live.downloads").then_some(true);
    assert!(settings_enabled("downloads", get_on));

    // isShown: needs a current activity; preview overrides; then pref.
    assert!(!is_shown(false, true, "All displays", true, true));
    assert!(is_shown(true, true, "anything", false, false));
    assert!(is_shown(true, false, "Main display", true, false));
    assert!(!is_shown(true, false, "Main display", false, true));
    assert!(is_shown(true, false, "All displays", false, false));
    assert!(is_shown(true, false, "Under pointer", false, true));
    assert!(!is_shown(true, false, "Under pointer", true, false));

    // Fullscreen hiding needs the pref plus an exact-fit layer-0 window.
    assert!(!hidden_by_fullscreen(
        "Show all",
        100.0,
        100.0,
        &[(100.0, 100.0)]
    ));
    assert!(hidden_by_fullscreen(
        "Hide all",
        100.0,
        100.0,
        &[(100.0, 100.0)]
    ));
    assert!(!hidden_by_fullscreen(
        "Hide all",
        100.0,
        100.0,
        &[(100.0, 99.0)]
    ));

    // The post gate.
    assert!(post_allowed(true, false));
    assert!(!post_allowed(false, false));
    assert!(!post_allowed(true, true));
}

#[test]
fn network_changed_posts_in_swift_order() {
    let off = PathSummary {
        online: false,
        wifi: false,
        vpn: false,
    };
    let on = PathSummary {
        online: true,
        wifi: true,
        vpn: false,
    };
    let p = network_changed(off, on).unwrap();
    assert_eq!(p.key, "offline");
    assert_eq!(p.symbol, "wifi");
    assert_eq!(p.title, "Back online");
    // Same summary: nothing.
    assert!(network_changed(on, on).is_none());
    // VPN outranks wifi when both differ.
    let vpn = PathSummary {
        online: true,
        wifi: false,
        vpn: true,
    };
    let p = network_changed(on, vpn).unwrap();
    assert_eq!(p.key, "vpn");
    let p = network_changed(
        on,
        PathSummary {
            online: true,
            wifi: false,
            vpn: false,
        },
    )
    .unwrap();
    assert_eq!(p.key, "wifi");
    assert_eq!(p.title, "Wi-Fi off");
}

#[test]
fn watcher_posts_match_swift_verbatim() {
    let p = caps_lock_post(true);
    assert_eq!(
        (p.symbol.as_str(), p.tint.as_str(), p.detail.as_deref()),
        ("capslock.fill", "#34D399", Some("On"))
    );
    assert_eq!(caps_lock_post(false).symbol, "capslock");

    // Drives: only external volumes, "6s"-style duration, eject action.
    assert!(drive_is_external(Some(true), None, None));
    assert!(drive_is_external(None, None, Some(false)));
    assert!(!drive_is_external(None, Some(false), Some(true)));
    assert_eq!(drive_duration(Some("6s")), 6.0);
    assert_eq!(drive_duration(Some("4s")), 4.0);
    assert_eq!(drive_duration(None), 6.0);
    assert_eq!(drive_duration(Some("bogus")), 6.0);
    let p = drive_mounted_post("USB", "file:///Volumes/USB", 6.0);
    assert_eq!(
        p.action,
        Some(ActivityAction::Eject("file:///Volumes/USB".to_string()))
    );
    assert_eq!(p.duration, 6.0);

    // Bluetooth: only level changes post; <=20 is the low tier; departed
    // devices drop out of the remembered set.
    let mut last = HashMap::new();
    let devices = vec![
        BluetoothDevice {
            name: "Pods".to_string(),
            level: 15,
        },
        BluetoothDevice {
            name: "Keys".to_string(),
            level: 80,
        },
    ];
    let posts = bluetooth_levels_changed(&mut last, &devices);
    assert_eq!(posts.len(), 2);
    assert_eq!(posts[0].symbol, "battery.25");
    assert_eq!(posts[1].symbol, "battery.100.bolt");
    assert_eq!(posts[0].level, Some(0.15));
    let posts = bluetooth_levels_changed(&mut last, &devices);
    assert!(posts.is_empty());
    let posts = bluetooth_levels_changed(&mut last, &[devices[0].clone()]);
    assert!(posts.is_empty());
    assert_eq!(last.len(), 1);

    // Mic + volume + output cards.
    assert_eq!(mic_post(true).detail.as_deref(), Some("In use"));
    assert_eq!(volume_post(0.0).symbol, "speaker.slash.fill");
    let p = output_announce(true, true, Some("AirPods Pro".to_string())).unwrap();
    assert_eq!(p.symbol, "airpods");
    assert_eq!(p.detail.as_deref(), Some("Connected"));
    // Non-Bluetooth or the silent first read never announce.
    assert!(output_announce(true, false, Some("x".to_string())).is_none());
    assert!(output_announce(false, true, Some("x".to_string())).is_none());
    assert_eq!(
        output_announce(true, true, None).unwrap().title,
        "Headphones"
    );
}

#[test]
fn screen_recording_detector_and_center_change() {
    let known = known_recorder_bundle_ids();
    let windows = vec![
        ("QuickTime Player".to_string(), true),
        ("QuickTime Player".to_string(), true), // dup owner deduped
        ("Finder".to_string(), true),
        ("OBS".to_string(), false), // offscreen
    ];
    let map = |owner: &str| match owner {
        "QuickTime Player" => Some("com.apple.QuickTimePlayerX".to_string()),
        "Finder" => Some("com.apple.finder".to_string()),
        "OBS" => Some("com.obsproject.obs-studio".to_string()),
        _ => None,
    };
    let recorders = detect_recorders(&windows, &known, map);
    assert_eq!(recorders.len(), 1);
    assert_eq!(recorders[0].owner, "QuickTime Player");

    // canStop: only our own stream, only while we publicly own one.
    let rec = Recorder {
        owner: "x".to_string(),
        bundle_id: Some("local.droppy".to_string()),
    };
    assert!(!recorder_can_stop(&rec, Some("local.droppy"), false));
    assert!(recorder_can_stop(&rec, Some("local.droppy"), true));
    assert_eq!(recorder_detail(&[], None, false), "");
    let foreign = Recorder {
        owner: "y".to_string(),
        bundle_id: Some("com.other".to_string()),
    };
    assert_eq!(
        recorder_detail(&[foreign], Some("local.droppy"), true),
        "Droppy can't stop another app's recording · use its own Stop"
    );

    // recordingChanged: same owner set is silent; first recorder's name
    // leads; stoppable decides the action.
    let mut last = HashSet::new();
    let rs = vec![Recorder {
        owner: "QuickTime".to_string(),
        bundle_id: None,
    }];
    let p = recording_changed(&mut last, &rs, false).unwrap();
    assert_eq!(p.title, "Screen recording · QuickTime");
    assert_eq!(p.action, None);
    // The same owner set is silent — even if stoppability changed.
    assert!(recording_changed(&mut last, &rs, true).is_none());
    let rs2 = vec![Recorder {
        owner: "OBS".to_string(),
        bundle_id: None,
    }];
    let p = recording_changed(&mut last, &rs2, true).unwrap();
    assert_eq!(p.action, Some(ActivityAction::StopScreenRecording));
}

#[test]
fn wifi_and_brightness_decisions() {
    // Name posts once per change; unavailable stays silent; denied is
    // throttled to one card per 10 minutes.
    let mut last_name = None;
    let mut last_denied = None;
    let r = WifiReadResult::Name("Home".to_string());
    let p = wifi_read(&r, 0.0, &mut last_name, &mut last_denied).unwrap();
    assert_eq!(p.detail.as_deref(), Some("Connected · Home"));
    assert!(wifi_read(&r, 10.0, &mut last_name, &mut last_denied).is_none());
    let denied = WifiReadResult::Denied {
        missing_usage_key: false,
    };
    let p = wifi_read(&denied, 100.0, &mut last_name, &mut last_denied).unwrap();
    assert_eq!(p.title, "Wi-Fi name");
    assert_eq!(p.detail.as_deref(), Some("Location access needed"));
    assert_eq!(p.action, Some(ActivityAction::OpenSettings));
    assert!(wifi_read(&denied, 500.0, &mut last_name, &mut last_denied).is_none());
    assert!(wifi_read(&denied, 800.0, &mut last_name, &mut last_denied).is_some());
    assert!(wifi_read(
        &WifiReadResult::Unavailable,
        900.0,
        &mut last_name,
        &mut last_denied
    )
    .is_none());

    // Brightness: first read seeds, then only >=0.01 steps post.
    let mut last_b = None;
    assert!(brightness_tick(&mut last_b, 0.5).is_none());
    assert!(brightness_tick(&mut last_b, 0.505).is_none());
    let p = brightness_tick(&mut last_b, 0.52).unwrap();
    assert_eq!(p.symbol, "sun.max.fill");
    assert_eq!(p.level, Some(0.52));
    let p = brightness_tick(&mut last_b, 0.01).unwrap();
    assert_eq!(p.symbol, "sun.min.fill");

    // Location auth: authorized or authorizedAlways.
    assert!(location_authorized(LocationAuth::AuthorizedAlways));
    assert!(location_authorized(LocationAuth::Authorized));
    assert!(!location_authorized(LocationAuth::NotDetermined));
}

#[test]
fn audio_device_watch_swaps_and_fails_empty() {
    use std::cell::RefCell;
    let calls: RefCell<Vec<(char, u32, u32)>> = RefCell::new(Vec::new());
    let mut add = |d: u32, s: u32| {
        calls.borrow_mut().push(('a', d, s));
        0
    };
    let mut remove = |d: u32, s: u32| {
        calls.borrow_mut().push(('r', d, s));
        0
    };
    let mut watch = AudioDeviceWatch::new();
    watch.watch(7, 0x766D7663, &mut add, &mut remove);
    assert_eq!(watch.device(), Some(7));
    // Re-watch removes first, then adds.
    watch.watch(9, 0x766D7663, &mut add, &mut remove);
    assert_eq!(watch.device(), Some(9));
    assert_eq!(
        *calls.borrow(),
        vec![
            ('a', 7, 0x766D7663),
            ('r', 7, 0x766D7663),
            ('a', 9, 0x766D7663)
        ]
    );

    // A failed add leaves the watch empty.
    calls.borrow_mut().clear();
    let mut bad_add = |d: u32, s: u32| {
        calls.borrow_mut().push(('a', d, s));
        -1
    };
    watch.watch(11, 0x1, &mut bad_add, &mut remove);
    assert_eq!(watch.device(), None);
    assert_eq!(*calls.borrow(), vec![('r', 9, 0x766D7663), ('a', 11, 0x1)]);
}

#[test]
fn download_filter_and_size_format() {
    assert!(download_is_settled("report.pdf"));
    assert!(!download_is_settled(".hidden"));
    assert!(!download_is_settled("x.download"));
    assert!(!download_is_settled("x.crdownload"));
    assert!(!download_is_settled("x.part"));
    assert!(!download_is_settled("draft~1.zip"));
    assert!(!download_is_settled(""));

    assert_eq!(download_size_check(5, 5, 1), SizeCheck::Landed);
    assert_eq!(download_size_check(5, 6, 1), SizeCheck::Wait);
    assert_eq!(download_size_check(5, 6, 200), SizeCheck::GiveUp);

    let before: HashSet<String> = ["old.txt".to_string()].into_iter().collect();
    let after = vec![
        "new.zip".to_string(),
        "old.txt".to_string(),
        "part.crdownload".to_string(),
        "a.txt".to_string(),
    ];
    assert_eq!(
        download_new_settled(&before, &after),
        vec!["a.txt", "new.zip"]
    );

    assert_eq!(download_size_string(500), "500 B");
    assert_eq!(download_size_string(2048), "2 KB");
    assert_eq!(download_size_string(1_572_864), "1.5 MB");
    assert_eq!(download_size_string(2_684_354_560), "2.5 GB");
}

#[test]
fn nowplaying_poll_and_parse_helpers() {
    assert_eq!(NowPlayingCore::poll_interval(false, false, false), 30.0);
    assert_eq!(NowPlayingCore::poll_interval(true, false, true), 15.0);
    assert_eq!(NowPlayingCore::poll_interval(true, true, true), 1.5);
    assert_eq!(NowPlayingCore::poll_interval(true, true, false), 8.0);

    assert_eq!(NowPlayingCore::seconds("12,5"), 12.5);
    assert_eq!(NowPlayingCore::seconds("-3"), 0.0);
    assert_eq!(NowPlayingCore::seconds("nonsense"), 0.0);
    assert_eq!(NowPlayingCore::seconds("inf"), 0.0);

    assert!(NowPlayingCore::reports_playing(Some(
        "a|||b|||Playing|||0|||0|||0"
    )));
    assert!(!NowPlayingCore::reports_playing(Some("a|||b|||paused")));
    assert!(!NowPlayingCore::reports_playing(Some("a|||b")));
    assert!(!NowPlayingCore::reports_playing(None));

    let tracks = parse_queue("2|||Song|||Artist\n3|||Next|||X\nbad\n4||||||Artist");
    assert_eq!(tracks.len(), 2);
    assert_eq!(tracks[0].id, 2);
    assert_eq!(tracks[1].name, "Next");

    let prev = vec![
        QueuedTrack {
            id: 1,
            name: "A".to_string(),
            artist: "x".to_string(),
        },
        QueuedTrack {
            id: 2,
            name: "B".to_string(),
            artist: "y".to_string(),
        },
    ];
    let next = vec![
        QueuedTrack {
            id: 1,
            name: "A".to_string(),
            artist: "x".to_string(),
        },
        QueuedTrack {
            id: 2,
            name: "CHANGED".to_string(),
            artist: "y".to_string(),
        },
    ];
    let stable = unchanged_positions(&prev, &next);
    assert!(stable.contains(&1) && !stable.contains(&2));
}

#[test]
fn nowplaying_apply_and_clear() {
    let mut np = NowPlayingCore::new();
    // Music: seconds units; a debounce in flight keeps the script's
    // volume out.
    np.volume_task_active = true;
    np.apply(
        Some("Song|||Artist|||playing|||30|||120|||50"),
        "Music",
        true,
    );
    assert!(np.is_playing);
    assert_eq!(np.duration, 120.0);
    assert_eq!(np.volume, 0.5); // untouched — task active
    np.volume_task_active = false;
    np.apply(
        Some("Song|||Artist|||playing|||30|||120|||80"),
        "Music",
        false,
    );
    assert_eq!(np.volume, 0.8);
    assert_eq!(np.artwork_key.as_deref(), Some("Music|Song|Artist"));
    assert_eq!(np.progress(), 0.25);

    // Spotify: duration arrives in milliseconds.
    np.apply(Some("T|||A|||paused|||0|||240000|||50"), "Spotify", false);
    assert_eq!(np.duration, 240.0);
    assert_eq!(np.source.as_deref(), Some("Spotify"));
    assert!(!np.is_playing);

    // Wrong field count or empty clears the card for that app.
    np.error_message = Some("err".to_string());
    np.apply(Some("only|||three|||fields"), "Spotify", false);
    assert_eq!(np.source.as_deref(), Some("Spotify")); // cleared *to* that app
    assert_eq!(np.track_name, "Nothing playing");
    // Clearing to no source drops the failure state too.
    np.clear_track(None);
    assert!(np.error_message.is_none());
    assert!(np.source.is_none());
}

#[test]
fn nowplaying_source_ordering_and_poll_pick() {
    let running: HashSet<String> = [
        "com.spotify.client".to_string(),
        "com.apple.Music".to_string(),
        "com.other".to_string(),
    ]
    .into_iter()
    .collect();
    // Spotify is always probed first.
    assert_eq!(running_players(&running), vec!["Spotify", "Music"]);
    // The shown source asks first.
    let ordered = ordered_running(running_players(&running), Some("Music"));
    assert_eq!(ordered, vec!["Music", "Spotify"]);
    assert!(lifecycle_is_player("com.spotify.client"));
    assert!(!lifecycle_is_player("com.other"));

    // A playing second app beats a paused first.
    let replies = vec![
        (
            "Music".to_string(),
            Some("S|||A|||paused|||0|||0".to_string()),
        ),
        (
            "Spotify".to_string(),
            Some("T|||B|||playing|||0|||0".to_string()),
        ),
    ];
    let (app, out) = poll_pick(&replies);
    assert_eq!(app, "Spotify");
    assert!(out.unwrap().contains("playing"));

    // Nobody playing: first non-empty (paused) reply wins over later ones.
    let replies = vec![
        ("Music".to_string(), None),
        (
            "Spotify".to_string(),
            Some("T|||B|||paused|||0|||0".to_string()),
        ),
        (
            "Other".to_string(),
            Some("X|||Y|||paused|||0|||0".to_string()),
        ),
    ];
    let (app, _) = poll_pick(&replies);
    assert_eq!(app, "Spotify");

    // All empty: the last app's empty reply is applied (clears card).
    let replies = vec![
        ("Music".to_string(), None),
        ("Spotify".to_string(), Some(String::new())),
    ];
    let (app, out) = poll_pick(&replies);
    assert_eq!(app, "Spotify");
    assert!(out.unwrap().is_empty());
}

#[test]
fn nowplaying_commands_and_queue_decisions() {
    let mut np = NowPlayingCore::new();
    // No source: no scripts.
    assert!(np.command_script("playpause").is_none());
    assert!(np.seek_script(0.5).is_none());
    assert!(np.set_volume(0.5).is_none());

    np.apply(
        Some("Song|||Artist|||playing|||30|||120|||50"),
        "Music",
        false,
    );
    assert_eq!(
        np.command_script("playpause").as_deref(),
        Some("tell application \"Music\" to playpause")
    );
    assert_eq!(
        np.seek_script(0.5).as_deref(),
        Some("tell application \"Music\" to set player position to 60")
    );
    let (vol, pct, script) = np.set_volume(1.4).unwrap();
    assert_eq!(vol, 1.0);
    assert_eq!(pct, 100);
    assert!(script.contains("set sound volume to 100"));
    assert!(np.set_volume(f64::NAN).is_none());

    // Browser source: transportable gate blocks commands.
    np.clear_track(None);
    let cand = BrowserCandidate {
        source: "Safari".to_string(),
        bundle_id: "com.apple.Safari".to_string(),
        title: "T".to_string(),
        artist: "A".to_string(),
        site: "YouTube".to_string(),
        confidence: Confidence::High,
    };
    np.apply_browser(&cand);
    assert_eq!(np.source.as_deref(), Some("Safari"));
    assert!(!np.is_playing);
    assert!(np.command_script("playpause").is_none());
    assert!(np.set_volume(0.2).is_none());
    assert_eq!(
        np.browser_detail.as_deref(),
        Some("YouTube tab · from the tab title · clear split")
    );
    assert_eq!(
        np.up_next_note.as_deref(),
        Some("Browser tabs don't share what's next")
    );

    // refreshQueue: no source → nothing playing; Spotify → honest note;
    // Music → the script.
    np.clear_track(None);
    assert!(matches!(
        np.refresh_queue_decision(),
        QueueDecision::SetQueue { ref note, .. } if note == "Nothing playing"
    ));
    np.apply(Some("S|||A|||playing|||0|||1|||0"), "Spotify", false);
    match np.refresh_queue_decision() {
        QueueDecision::SetQueue { note, detail } => {
            assert_eq!(note, "Spotify doesn't share what's next");
            assert_eq!(
                detail.as_deref(),
                Some(MediaSourceSupport::SPOTIFY_QUEUE_DETAIL)
            );
        }
        _ => panic!("expected SetQueue"),
    }
    np.apply(Some("S|||A|||playing|||0|||1|||0"), "Music", false);
    assert!(matches!(
        np.refresh_queue_decision(),
        QueueDecision::RunScript(_)
    ));

    // Replies: shuffle, no output, empty, tracks.
    assert!(matches!(
        np.queue_reply_decision(Some("shuffle")),
        QueueReply::SetQueue { ref note, .. } if note == "Shuffle is on, so the order isn't known"
    ));
    assert!(matches!(
        np.queue_reply_decision(None),
        QueueReply::SetQueue { ref note, .. } if note == "Music isn't sharing what's next"
    ));
    match np.queue_reply_decision(Some("")) {
        QueueReply::Tracks { tracks, note } => {
            assert!(tracks.is_empty());
            assert_eq!(note.as_deref(), Some("Nothing queued after this"));
        }
        _ => panic!("expected Tracks"),
    }

    // play() only works for Music.
    let t = QueuedTrack {
        id: 3,
        name: "n".to_string(),
        artist: "a".to_string(),
    };
    assert!(np
        .play_track_script(&t)
        .unwrap()
        .contains("play track 3 of current playlist"));
    np.apply(Some("S|||A|||playing|||0|||1|||0"), "Spotify", false);
    assert!(np.play_track_script(&t).is_none());
}

#[test]
fn nowplaying_watchers_and_poll_adjustment() {
    let mut np = NowPlayingCore::new();
    // No source, browser off: no timer.
    assert_eq!(np.adjusted_poll_interval(false, Some(30.0)), None);
    // No source, browser on: 5s tick.
    assert_eq!(np.adjusted_poll_interval(true, None), Some(5.0));
    np.apply(Some("S|||A|||playing|||0|||1|||0"), "Music", false);
    // Playing, unwatched: 8s.
    assert_eq!(np.adjusted_poll_interval(false, None), Some(8.0));
    // First watcher edges in and forces 1.5s.
    assert!(np.set_watched("island", true));
    assert_eq!(np.adjusted_poll_interval(false, Some(8.0)), Some(1.5));
    // Within 0.1 of scheduled: keep the current timer.
    assert_eq!(np.adjusted_poll_interval(false, Some(1.55)), Some(1.55));
    // Second watcher is not an edge; leaving one of two isn't either —
    // only the transition to empty is.
    assert!(!np.set_watched("player", true));
    assert!(!np.set_watched("island", false));
    assert!(np.set_watched("player", false));
    // A browser source polls at 5s regardless.
    np.apply_browser(&BrowserCandidate {
        source: "Safari".to_string(),
        bundle_id: "com.apple.Safari".to_string(),
        title: "t".to_string(),
        artist: "a".to_string(),
        site: "s".to_string(),
        confidence: Confidence::Medium,
    });
    assert_eq!(np.adjusted_poll_interval(false, Some(1.5)), Some(5.0));
}

#[test]
fn media_source_strings_are_verbatim() {
    assert_eq!(
        MediaSourceSupport::queue_detail("Spotify"),
        MediaSourceSupport::SPOTIFY_QUEUE_DETAIL
    );
    assert_eq!(
        MediaSourceSupport::queue_detail("Music"),
        MediaSourceSupport::GENERIC_QUEUE_DETAIL
    );
    assert_eq!(
        MediaSourceSupport::note("YouTube Music"),
        Some(MediaSourceSupport::YOUTUBE_MUSIC_NOTE)
    );
    assert_eq!(
        MediaSourceSupport::note("youtubemusic"),
        Some(MediaSourceSupport::YOUTUBE_MUSIC_NOTE)
    );
    assert!(MediaSourceSupport::note("Spotify").is_none());
}

#[test]
fn browser_registry_and_scripts() {
    assert!(BrowserRegistry::is_browser_source("Safari"));
    assert!(BrowserRegistry::is_browser_source("Brave"));
    assert!(!BrowserRegistry::is_browser_source("Firefox"));
    assert_eq!(
        BrowserRegistry::target_for_bundle_id("com.google.Chrome")
            .unwrap()
            .display_name,
        "Chrome"
    );
    assert!(BrowserRegistry::target_for_bundle_id("org.mozilla.firefox").is_none());

    let safari = BrowserRegistry::SAFARI;
    let script = BrowserMetadataParser::script_for(&safari);
    assert!(script.contains("name of front document"));
    let chrome = BrowserRegistry::CHROME;
    let script = BrowserMetadataParser::script_for(&chrome);
    assert!(script.contains("title of active tab of front window"));

    // Probe: off → no script; unknown bundle → none; Brave → chromium script.
    assert!(BrowserMetadataParser::probe_script(false, Some("com.brave.Browser")).is_none());
    assert!(BrowserMetadataParser::probe_script(true, Some("com.other")).is_none());
    assert!(BrowserMetadataParser::probe_script(true, None).is_none());
    assert!(
        BrowserMetadataParser::probe_script(true, Some("com.brave.Browser"))
            .unwrap()
            .contains("Brave Browser")
    );

    // Tab output: needs two non-empty parts; error envelope never parses.
    assert!(BrowserMetadataParser::parse_tab_output(Some("T|||http://x")).is_some());
    assert!(BrowserMetadataParser::parse_tab_output(Some("|||http://x")).is_none());
    assert!(BrowserMetadataParser::parse_tab_output(Some("__DROPPY_SCRIPT_ERROR__5")).is_none());
    assert!(BrowserMetadataParser::parse_tab_output(None).is_none());
}

#[test]
fn browser_metadata_parse() {
    // Allowlist: only the YouTube hosts, http/https only.
    assert_eq!(
        BrowserMetadataParser::site_for("https://music.youtube.com/watch?v=x"),
        Some("YouTube Music")
    );
    assert_eq!(
        BrowserMetadataParser::site_for("https://youtu.be/x"),
        Some("YouTube")
    );
    assert!(BrowserMetadataParser::site_for("https://vimeo.com/x").is_none());
    assert!(BrowserMetadataParser::site_for("ftp://www.youtube.com/x").is_none());
    assert!(BrowserMetadataParser::site_for("not a url").is_none());

    // High confidence: "Song · Artist" on YouTube Music.
    let (title, artist, site, conf) =
        BrowserMetadataParser::parse("Midnight City · M83", "https://music.youtube.com/watch?v=1")
            .unwrap();
    assert_eq!(
        (title.as_str(), artist.as_str(), site, conf),
        ("Midnight City", "M83", "YouTube Music", Confidence::High)
    );

    // Medium: "Artist - Title - YouTube" with the suffix stripped.
    let (title, artist, _, conf) = BrowserMetadataParser::parse(
        "Daft Punk - Get Lucky - YouTube",
        "https://www.youtube.com/watch?v=2",
    )
    .unwrap();
    assert_eq!(
        (title.as_str(), artist.as_str(), conf),
        ("Get Lucky", "Daft Punk", Confidence::Medium)
    );

    // Annotation brackets strip; "feat." is kept.
    let (title, _, _, _) = BrowserMetadataParser::parse(
        "Song Name (Official Music Video) · Artist",
        "https://music.youtube.com/watch?v=3",
    )
    .unwrap();
    assert_eq!(title, "Song Name");
    let (title, _, _, _) = BrowserMetadataParser::parse(
        "Track (feat. Drake) · Artist",
        "https://music.youtube.com/watch?v=4",
    )
    .unwrap();
    assert_eq!(title, "Track (feat. Drake)");

    // No separator or a generic title gives nothing honest.
    assert!(BrowserMetadataParser::parse("just a title", "https://youtu.be/x").is_none());
    assert!(BrowserMetadataParser::parse("YouTube - x", "https://youtu.be/x").is_none());

    // Detail wording.
    let cand = BrowserCandidate {
        source: "Safari".to_string(),
        bundle_id: "b".to_string(),
        title: "t".to_string(),
        artist: "a".to_string(),
        site: "YouTube".to_string(),
        confidence: Confidence::Medium,
    };
    assert_eq!(
        BrowserMetadataParser::detail(&cand),
        "YouTube tab · from the tab title · best guess"
    );

    // Automation codes and copy.
    assert_eq!(
        automation_status_for_code(0),
        BrowserAutomationStatus::Authorized
    );
    assert_eq!(
        automation_status_for_code(-1743),
        BrowserAutomationStatus::NotDetermined
    );
    assert_eq!(
        automation_status_for_code(-1744),
        BrowserAutomationStatus::Denied
    );
    assert_eq!(
        automation_status_for_code(42),
        BrowserAutomationStatus::Unknown
    );
    assert!(automation_copy::needs_settings_action(
        BrowserAutomationStatus::Denied
    ));
    assert!(!automation_copy::needs_settings_action(
        BrowserAutomationStatus::Authorized
    ));
}

#[test]
fn battery_and_memory_snapshots() {
    let b = BatterySnapshot {
        has_battery: true,
        level: 55,
        is_charging: true,
        is_plugged_in: true,
        time_remaining_minutes: Some(75),
    };
    assert_eq!(b.status_description(), "Charging · 1h 15m to full");
    assert_eq!(b.symbol_name(), "battery.100.bolt");
    let b = BatterySnapshot {
        is_charging: false,
        is_plugged_in: false,
        time_remaining_minutes: Some(45),
        ..b
    };
    assert_eq!(b.status_description(), "45m remaining");
    let b = BatterySnapshot {
        is_plugged_in: true,
        ..b
    };
    assert_eq!(b.status_description(), "Power adapter");
    let b = BatterySnapshot {
        level: 10,
        ..b.clone()
    };
    assert_eq!(b.symbol_name(), "battery.0");
    let b = BatterySnapshot { level: 90, ..b };
    assert_eq!(b.symbol_name(), "battery.100");
    // Swift init defaults: level 100, plugged in.
    let d = BatterySnapshot::default();
    assert_eq!((d.level, d.is_plugged_in), (100, true));

    let m = MemorySnapshot {
        used_bytes: 1_610_612_736,
        total_bytes: 8_589_934_592,
    };
    assert_eq!(m.formatted(), "1.5 / 8 GB");
    assert!((m.fraction() - 0.1875).abs() < 1e-9);
    assert_eq!(MemorySnapshot::default().fraction(), 0.0);

    assert_eq!(format_rate(512.0), "512 KB/s");
    assert_eq!(format_rate(1536.0), "1.5 MB/s");
}

#[test]
fn cpu_delta_and_stats_core() {
    // First read seeds and reports 0; deltas are busy/total; wrap works.
    let mut prev = None;
    let a = HostCpuLoad {
        user: 10,
        system: 10,
        idle: 80,
        nice: 0,
    };
    assert_eq!(cpu_usage(&mut prev, a), 0.0);
    let b = HostCpuLoad {
        user: 20,
        system: 20,
        idle: 160,
        nice: 0,
    };
    assert_eq!(cpu_usage(&mut prev, b), 0.2);
    // Counter wrap: u32::MAX + small delta.
    let c = HostCpuLoad {
        user: u32::MAX - 4,
        system: 0,
        idle: 0,
        nice: 0,
    };
    let mut prev = Some(c);
    let d = HostCpuLoad {
        user: 5,
        system: 5,
        idle: 90,
        nice: 0,
    };
    let usage = cpu_usage(&mut prev, d);
    assert!(usage > 0.0 && usage < 1.0);

    // Disk sampler: 30 s cache.
    let mut sampler = DiskSampler::new();
    assert_eq!(
        sampler.sample(0.0, || Some((Some(1.0), Some(2.0)))),
        Some((Some(1.0), Some(2.0)))
    );
    assert_eq!(
        sampler.sample(10.0, || Some((Some(9.0), Some(9.0)))),
        Some((Some(1.0), Some(2.0)))
    );
    assert_eq!(
        sampler.sample(31.0, || Some((Some(9.0), Some(9.0)))),
        Some((Some(9.0), Some(9.0)))
    );

    let mut core = StatsCore::new();
    // Sequence guard: out-of-order samples drop.
    let s1 = Sample {
        battery: BatterySnapshot {
            is_plugged_in: false,
            ..Default::default()
        },
        memory: MemorySnapshot {
            used_bytes: 1,
            total_bytes: 4,
        },
        cpu: 0.5,
        counters: NetworkCounters {
            received: 1024,
            sent: 2048,
            connection: "Wi-Fi".to_string(),
        },
        disk: Some((Some(10.0), Some(100.0))),
        sequence: 1,
        monotonic_time: 100.0,
    };
    assert!(core.apply(&s1));
    let mut s2 = s1.clone();
    s2.sequence = 1;
    assert!(!core.apply(&s2));
    // Next sample computes rates; counter reset counts as no traffic.
    let s2 = Sample {
        counters: NetworkCounters {
            received: 512,
            sent: 2048,
            connection: "Wi-Fi".to_string(),
        },
        sequence: 2,
        monotonic_time: 101.0,
        ..s1.clone()
    };
    assert!(core.apply(&s2));
    assert_eq!(core.current_download_kbps, 0.0);
    assert_eq!(core.network_name, "Wi-Fi");
    assert_eq!(core.disk_free_gb, 10.0);
    assert_eq!(core.cpu_history.len(), 2);
    assert_eq!(core.memory_history.len(), 2);
    // First network sample establishes baseline only.
    assert_eq!(core.network_download_history.len(), 1);
}

#[test]
fn battery_edge_and_hud() {
    let mut core = StatsCore::new();
    // First read seeds without firing.
    assert_eq!(
        core.apply_battery(BatterySnapshot {
            is_plugged_in: true,
            ..Default::default()
        }),
        BatteryApply::Unchanged
    );
    assert_eq!(
        core.apply_battery(BatterySnapshot {
            is_plugged_in: false,
            ..Default::default()
        }),
        BatteryApply::Unchanged
    );
    assert_eq!(
        core.apply_battery(BatterySnapshot {
            is_plugged_in: true,
            ..Default::default()
        }),
        BatteryApply::PluggedInEdge
    );
    assert_eq!(
        core.apply_battery(BatterySnapshot {
            is_plugged_in: true,
            ..Default::default()
        }),
        BatteryApply::Unchanged
    );

    // HUD gate + cadence switching.
    assert!(StatsCore::charging_hud_allowed(true));
    assert!(!StatsCore::charging_hud_allowed(false));
    assert_eq!(StatsCore::start_interval(true), 60.0);
    assert_eq!(StatsCore::start_interval(false), 2.0);
    assert_eq!(StatsCore::island_open_changed(true, true), (2.0, true));
    assert_eq!(StatsCore::island_open_changed(false, true), (60.0, false));
    assert_eq!(StatsCore::island_open_changed(true, false), (2.0, false));
}

#[test]
fn real_readers_smoke() {
    // The libc-backed readers answer on this machine.
    let counters = read_network_counters();
    assert!(["Wi-Fi", "Ethernet", "Offline"].contains(&counters.connection.as_str()));
    assert!(read_cpu_load().is_some());
    let mem = read_memory().unwrap();
    assert!(mem.total_bytes > 0);
    assert!(physical_memory() > 0);
    assert_ne!(read_chip_name(), "");
    assert!(monotonic_time() > 0.0);
}

#[test]
fn notch_cover_math() {
    let frame = Rect::new(0.0, 0.0, 1512.0, 982.0);
    let visible = Rect::new(0.0, 0.0, 1512.0, 945.0);
    // max(safeTop, frame - visible, statusBar) = 37.
    let strip = cover_strip_frame(frame, visible, 37.0, 24.0);
    assert_eq!(strip, Rect::new(0.0, 982.0 - 37.0, 1512.0, 37.0));
    // A taller menu bar wins when it exceeds the safe area.
    let strip = cover_strip_frame(frame, visible, 20.0, 40.0);
    assert_eq!(strip.h, 40.0);

    // Only notched screens get a strip; off means empty.
    let notched = (frame, visible, 37.0);
    let flat = (
        Rect::new(-1512.0, 0.0, 1512.0, 982.0),
        Rect::new(-1512.0, 0.0, 1512.0, 982.0),
        0.0,
    );
    let frames = cover_frames(true, &[notched, flat], 24.0);
    assert_eq!(frames.len(), 1);
    assert!(cover_frames(false, &[notched], 24.0).is_empty());
}
