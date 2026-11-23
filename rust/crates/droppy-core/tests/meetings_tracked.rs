//! Batch 11 — calls.rs (Meetings trio), tracked.rs (TrackedFolders +
//! LocalAccount), share.rs additions (ShareLinks, NearbyShare).

use droppy_core::calls as cc;
use droppy_core::share as sh;
use droppy_core::tracked as tk;
use std::collections::HashSet;

// MARK: - CallProvider / CallControl tables

#[test]
fn provider_names_and_symbols() {
    assert_eq!(
        cc::CallProvider::from_name("zoom"),
        Some(cc::CallProvider::Zoom)
    );
    assert_eq!(
        cc::CallProvider::from_name("Microsoft Teams"),
        Some(cc::CallProvider::Teams)
    );
    assert_eq!(
        cc::CallProvider::from_name("GOOGLE MEET"),
        Some(cc::CallProvider::GoogleMeet)
    );
    assert_eq!(
        cc::CallProvider::from_name("webex"),
        Some(cc::CallProvider::Webex)
    );
    assert_eq!(cc::CallProvider::from_name("skype"), None);
    assert_eq!(cc::CallProvider::Unknown.display_name(), "Meeting");
    assert_eq!(cc::CallProvider::Zoom.symbol_name(), "video");
    assert_eq!(
        cc::CallProvider::Unknown.symbol_name(),
        "questionmark.video"
    );
}

#[test]
fn control_labels_and_symbols() {
    assert_eq!(cc::CallControl::Mute.label(), "Mute");
    assert_eq!(cc::CallControl::Leave.label(), "Leave");
    assert_eq!(cc::CallControl::Camera.symbol_name(), "video.slash");
    assert_eq!(cc::CallControl::Leave.symbol_name(), "phone.down");
    assert_eq!(cc::CallControl::ALL.len(), 4);
}

// MARK: - Capability sets

#[test]
fn zoom_capability_map() {
    let caps = cc::call_capabilities(cc::CallProvider::Zoom);
    assert_eq!(caps.default_target.as_deref(), Some("zoom.us"));
    let mute = caps.availability(cc::CallControl::Mute);
    match mute {
        cc::ControlAvailability::Available(k) => {
            assert_eq!(k.key, "a");
            assert!(k.command && k.shift);
            assert!(!k.option && !k.control);
        }
        _ => panic!("mute must be available"),
    }
    // Leave is ⌘W — no shift.
    match caps.availability(cc::CallControl::Leave) {
        cc::ControlAvailability::Available(k) => {
            assert_eq!(k.key, "w");
            assert!(k.command && !k.shift);
        }
        _ => panic!("leave must be available"),
    }
    assert!(!caps.is_entirely_unavailable());
}

#[test]
fn webex_and_unknown_are_fully_unavailable() {
    let webex = cc::call_capabilities(cc::CallProvider::Webex);
    assert!(webex.is_entirely_unavailable());
    assert_eq!(
        webex
            .availability(cc::CallControl::Mute)
            .unavailable_reason(),
        Some("Webex shortcuts are not verified in this build.")
    );
    let unknown = cc::call_capabilities(cc::CallProvider::Unknown);
    assert_eq!(
        unknown
            .availability(cc::CallControl::Share)
            .unavailable_reason(),
        Some("Unrecognised meeting provider.")
    );
    // A control missing from the table gets the provider-named fallback.
    let mut caps = cc::call_capabilities(cc::CallProvider::Zoom);
    caps.controls.remove(&cc::CallControl::Share);
    assert_eq!(
        caps.availability(cc::CallControl::Share)
            .unavailable_reason(),
        Some("This control is not supported for Zoom.")
    );
}

// MARK: - Detection

fn window(owner: &str, title: &str) -> (String, String) {
    (owner.to_string(), title.to_string())
}

#[test]
fn classify_native_and_browser_windows() {
    // Native Zoom wins a generic title for its own name.
    let (p, t, target) = cc::classify_window(&window("zoom.us", "Zoom")).unwrap();
    assert_eq!(p, cc::CallProvider::Zoom);
    assert_eq!(t, "Zoom Meeting");
    assert_eq!(target, "zoom.us");
    // Real meeting name passes through.
    let (_, t, _) = cc::classify_window(&window("zoom.us", "Standup - Zoom")).unwrap();
    assert_eq!(t, "Standup - Zoom");
    // Teams via exact "teams" owner too.
    let (p, _, _) = cc::classify_window(&window("Teams", "Teams")).unwrap();
    assert_eq!(p, cc::CallProvider::Teams);
    // Browser Meet.
    let (p, t, _) = cc::classify_window(&window(
        "Google Chrome",
        "meet.google.com/abc-def-ghi - Google Chrome",
    ))
    .unwrap();
    assert_eq!(p, cc::CallProvider::GoogleMeet);
    assert_eq!(t, "meet.google.com/abc-def-ghi");
    // Browser Teams.
    let (p, _, _) =
        cc::classify_window(&window("Safari", "Planning | Microsoft Teams - Safari")).unwrap();
    assert_eq!(p, cc::CallProvider::Teams);
    // Unrelated window → none.
    assert!(cc::classify_window(&window("Finder", "Documents")).is_none());
    assert!(cc::classify_window(&window("Google Chrome", "News")).is_none());
}

#[test]
fn display_title_drops_browser_suffix() {
    // Only known suffixes drop; unknown stays.
    let (p, t, _) = cc::classify_window(&window(
        "Brave Browser",
        "Call - Google Meet - Brave Browser",
    ))
    .unwrap();
    assert_eq!(p, cc::CallProvider::GoogleMeet);
    assert_eq!(t, "Call - Google Meet");
    // Whitespace-only title → "Meeting".
    let (_, t, _) = cc::classify_window(&window("Google Chrome", "google meet")).unwrap();
    assert_eq!(t, "google meet".trim());
}

#[test]
fn detect_prefers_native_over_browser() {
    let evidence = cc::CallEvidence {
        process_names: vec!["zoom.us".to_string(), "Google Chrome".to_string()],
        windows: vec![
            window("Google Chrome", "meet.google.com/x - Google Chrome"),
            window("zoom.us", "Weekly Sync"),
        ],
    };
    let session = cc::detect_call(&evidence, 1000.0).unwrap();
    // Native match wins despite listing second.
    assert_eq!(session.provider, cc::CallProvider::Zoom);
    assert_eq!(session.title, "Weekly Sync");
    assert_eq!(session.started_at, 1000.0);
    // Zoom's control target prefers the running process name.
    assert_eq!(session.target_process, "zoom.us");
    // elapsed clamps at zero.
    assert_eq!(session.elapsed(999.0), 0.0);
    assert_eq!(session.elapsed(1061.0), 61.0);
}

#[test]
fn detect_falls_back_to_browser_and_target_resolution() {
    let evidence = cc::CallEvidence {
        process_names: vec!["MSTeams".to_string()],
        windows: vec![window(
            "Microsoft Edge",
            "Daily | Microsoft Teams - Microsoft Edge",
        )],
    };
    let session = cc::detect_call(&evidence, 0.0).unwrap();
    assert_eq!(session.provider, cc::CallProvider::Teams);
    // Teams target prefers a running "teams" process over the window owner.
    assert_eq!(session.target_process, "MSTeams");
    // No windows → no call.
    let empty = cc::CallEvidence::default();
    assert!(cc::detect_call(&empty, 0.0).is_none());
}

// MARK: - AppleScript builder

#[test]
fn quote_sanitizes_for_string_literal() {
    assert_eq!(cc::applescript_quote("zoom.us"), "\"zoom.us\"");
    // Newlines dropped, quotes/backslashes escaped.
    assert_eq!(cc::applescript_quote("a\"b\nc\\d\re"), "\"a\\\"bc\\\\de\"");
}

#[test]
fn modifiers_and_keystroke_script() {
    let key = cc::Keystroke {
        key: "a".into(),
        command: true,
        shift: true,
        option: false,
        control: false,
    };
    assert_eq!(cc::applescript_modifiers(&key), "command down, shift down");
    let script = cc::keystroke_script("zoom.us", &key);
    assert!(script.contains("tell application \"System Events\""));
    assert!(script.contains("tell process \"zoom.us\""));
    assert!(script.contains("keystroke \"a\" using {command down, shift down}"));
    // No modifiers → bare keystroke.
    let bare = cc::keystroke_script("P", &cc::Keystroke::new("x"));
    assert!(bare.contains("keystroke \"x\"\n"));
}

// MARK: - Perform chain

fn zoom_session() -> cc::CallSession {
    cc::CallSession {
        provider: cc::CallProvider::Zoom,
        title: "Weekly".into(),
        target_process: "zoom.us".into(),
        started_at: 0.0,
        capabilities: cc::call_capabilities(cc::CallProvider::Zoom),
    }
}

#[test]
fn perform_plan_ordering() {
    // No session → unavailable, verbatim string.
    let (pane, plan) = cc::perform_plan(cc::CallControl::Mute, None, true, true);
    assert_eq!(pane, None);
    assert!(matches!(
        plan,
        cc::PerformPlan::Done(cc::CallControlResult::Unavailable(ref s))
            if s == "No active call to control."
    ));
    // Unsupported control → "Not controllable …" prefix.
    let mut session = zoom_session();
    session.capabilities = cc::call_capabilities(cc::CallProvider::Webex);
    let (_, plan) = cc::perform_plan(cc::CallControl::Mute, Some(&session), true, true);
    match plan {
        cc::PerformPlan::Done(cc::CallControlResult::Unavailable(s)) => {
            assert!(s.starts_with("Not controllable in this build — "));
        }
        _ => panic!("expected unavailable"),
    }
    // Feature off → featureOff (before any permission check).
    let (_, plan) = cc::perform_plan(cc::CallControl::Mute, Some(&zoom_session()), false, true);
    assert_eq!(
        plan,
        cc::PerformPlan::Done(cc::CallControlResult::FeatureOff)
    );
    // No Accessibility → opens the pane and reports needsPermission.
    let (pane, plan) = cc::perform_plan(cc::CallControl::Mute, Some(&zoom_session()), true, false);
    assert_eq!(pane, Some(cc::CallPermission::Accessibility));
    assert_eq!(
        plan,
        cc::PerformPlan::Done(cc::CallControlResult::NeedsPermission(
            cc::CallPermission::Accessibility
        ))
    );
    // All gates pass → the script text.
    let (_, plan) = cc::perform_plan(cc::CallControl::Mute, Some(&zoom_session()), true, true);
    match plan {
        cc::PerformPlan::RunScript(script) => {
            assert!(script.contains("tell process \"zoom.us\""));
            assert!(script.contains("keystroke \"a\""));
        }
        _ => panic!("expected RunScript"),
    }
}

#[test]
fn script_result_and_outcome() {
    assert_eq!(cc::script_result(None), cc::CallScriptResult::Success);
    assert_eq!(cc::script_result(Some(-1743)), cc::CallScriptResult::Denied);
    assert_eq!(
        cc::script_result(Some(-25211)),
        cc::CallScriptResult::Denied
    );
    match cc::script_result(Some(-1719)) {
        cc::CallScriptResult::Failed(s) => {
            assert!(s.contains("(error -1719)"));
            assert!(s.contains("Check its default bindings."));
        }
        _ => panic!("expected failed"),
    }
    // Outcome: denied opens Automation prefs.
    let (pane, result) = cc::script_outcome(cc::CallControl::Mute, cc::CallScriptResult::Denied);
    assert_eq!(pane, Some(cc::CallPermission::Automation));
    assert_eq!(
        result,
        cc::CallControlResult::NeedsPermission(cc::CallPermission::Automation)
    );
    // Status lines verbatim.
    assert_eq!(
        cc::CallControlResult::Ran(cc::CallControl::Camera).status_line(),
        "Camera sent."
    );
    assert_eq!(
        cc::CallControlResult::FeatureOff.status_line(),
        "Turn on meeting controls in Settings first."
    );
    assert_eq!(
        cc::CallPermission::Accessibility.label(),
        "Accessibility access needed to send meeting keys."
    );
    assert!(cc::CallPermission::Automation
        .settings_url()
        .contains("Privacy_Automation"));
}

#[test]
fn controls_enabled_defaults_off() {
    assert_eq!(cc::CONTROLS_ENABLED_KEY, "settings.meetings.controls");
    assert!(!cc::controls_enabled(|_| None));
    assert!(cc::controls_enabled(|_| Some(true)));
}

// MARK: - TrackedFolders

#[test]
fn is_settled_filters_temp_names() {
    assert!(!tk::is_settled("~$doc.docx"));
    assert!(!tk::is_settled("file.crdownload"));
    assert!(!tk::is_settled("FILE.DOWNLOAD"));
    assert!(!tk::is_settled("part.part"));
    assert!(tk::is_settled("report.pdf"));
    assert!(tk::is_settled(".partial")); // not a known in-progress suffix
    let names = tk::listing_filter(
        vec![
            ".DS_Store".to_string(),
            "x.crdownload".to_string(),
            "done.txt".to_string(),
        ]
        .into_iter(),
    );
    assert_eq!(names, HashSet::from(["done.txt".to_string()]));
}

#[test]
fn apply_settings_diff() {
    let watching: HashSet<String> = HashSet::from(["/a".to_string(), "/b".to_string()]);
    let wanted: HashSet<String> = HashSet::from(["/b".to_string(), "/c".to_string()]);
    let (cancel, watch) = tk::apply_settings(watching.iter(), &wanted);
    assert_eq!(cancel, vec!["/a".to_string()]);
    assert_eq!(watch, vec!["/c".to_string()]);
}

#[test]
fn tracked_folders_lifecycle() {
    let mut t = tk::TrackedFolders::default();
    t.begin_watch("/dl", "g1");
    assert!(t.watched_paths().contains("/dl"));
    // begin with the wrong generation fails.
    assert!(!t.begin("/dl", HashSet::new(), "wrong"));
    let names: HashSet<String> = ["a.txt".to_string()].into_iter().collect();
    assert!(t.begin("/dl", names.clone(), "g1"));
    // First finish: nothing fresh.
    assert_eq!(t.folder_changed("/dl"), tk::FolderChange::Started);
    assert!(t.is_refreshing("/dl"));
    assert!(t.finish("/dl", names.clone(), "g1", false).is_none());
    // Second change adds a file → fresh sorted path, tray gate off.
    let mut names2 = names.clone();
    names2.insert("b.txt".to_string());
    t.folder_changed("/dl");
    let (fresh, tray) = t.finish("/dl", names2, "g1", false).unwrap();
    assert_eq!(fresh, vec!["/dl/b.txt".to_string()]);
    assert!(!tray);
    // Coalescing: change during refresh marks dirty.
    t.folder_changed("/dl");
    assert_eq!(t.folder_changed("/dl"), tk::FolderChange::Coalesced);
    assert!(t.is_dirty("/dl"));
    // finish clears dirty and re-triggers a refresh.
    let mut names3 = HashSet::from(["a.txt".to_string(), "b.txt".to_string()]);
    names3.insert("c.txt".to_string());
    let result = t.finish("/dl", names3, "g1", true);
    assert_eq!(result, Some((vec!["/dl/c.txt".to_string()], true)));
    assert!(t.is_refreshing("/dl")); // re-triggered by dirty
                                     // Stale generation finish is dropped.
    assert!(t.finish("/dl", HashSet::new(), "old-gen", false).is_none());
    // cancelFailedOpen only for the live generation.
    t.cancel_failed_open("/dl", "old-gen");
    assert!(t.watched_paths().contains("/dl"));
    t.cancel_failed_open("/dl", "g1");
    assert!(t.watched_paths().is_empty());
    // stop clears everything.
    t.begin_watch("/x", "g2");
    t.stop();
    assert!(t.watched_paths().is_empty());
}

// MARK: - LocalAccount

#[test]
fn local_account_validation() {
    assert_eq!(tk::LOCAL_ACCOUNT_KEY, "localAccount.v1");
    assert_eq!(
        tk::INVALID_NAME_MESSAGE,
        "Enter a name between 1 and 80 characters."
    );
    assert_eq!(
        tk::validated_account_name("  Sam  ").as_deref(),
        Some("Sam")
    );
    assert!(tk::validated_account_name("   ").is_none());
    assert!(tk::validated_account_name(&"x".repeat(80)).is_some());
    assert!(tk::validated_account_name(&"x".repeat(81)).is_none());
    // Multi-byte counts as characters, not bytes.
    let emoji_name = "🎒".repeat(80);
    assert!(tk::validated_account_name(&emoji_name).is_some());
}

// MARK: - ShareLinks / NearbyShare

#[test]
fn zip_folder_and_base_name() {
    assert_eq!(tk::LOCAL_ACCOUNT_KEY, "localAccount.v1"); // sanity
    assert_eq!(sh::zip_folder(Some("/out"), Some("/a/f.txt")), "/out");
    assert_eq!(sh::zip_folder(None, Some("/a/b/f.txt")), "/a/b");
    assert_eq!(sh::zip_folder(None, Some("/f.txt")), "/");
    assert_eq!(sh::zip_folder(None, None), "/tmp");
    assert_eq!(sh::zip_base_name(Some("/a/My Files.zip")), "My Files");
    assert_eq!(sh::zip_base_name(None), "Droppy Share");
    assert_eq!(
        sh::zip_failure_message("exit 9"),
        "Couldn\u{2019}t make the zip: exit 9"
    );
    // ShareProgress / ShareResult.
    assert_eq!(
        sh::ShareResult::Success("/x.zip".into()).archive(),
        Some("/x.zip")
    );
    assert_eq!(sh::ShareResult::Failure("bad".into()).archive(), None);
    // NearbyShare: empty never produces a service.
    assert!(!sh::nearby_share_available(true, true));
    assert!(sh::nearby_share_available(false, true));
    assert!(!sh::nearby_share_available(false, false));
}
