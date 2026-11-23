//! `ScreenshotMonitorService` state machine, `WindowList` filter,
//! `IslandMenuTracking` set and `LaunchAtLoginService` decisions.

use droppy_core::capture::*;
use droppy_core::launch_at_login::*;
use droppy_core::windowlist::*;

fn card(name: &str, url: Option<&str>, image: bool) -> ScreenshotItem {
    ScreenshotItem {
        id: "id-1".into(),
        filename: name.into(),
        url: url.map(str::to_string),
        timestamp: 1_000.0,
        has_image: image,
        extracted_text: None,
    }
}

// MARK: - Screenshot monitor

#[test]
fn trigger_hud_resets_extraction_and_notice() {
    let mut m = ScreenshotMonitor::new();
    m.is_extracting_text = true;
    m.annotation_notice = Some("Saved a copy".into());
    m.trigger_hud(card("Screenshot 1.png", None, false));
    assert!(m.is_hud_visible);
    assert!(!m.is_extracting_text);
    assert_eq!(m.annotation_notice, None);
    assert_eq!(m.latest.as_ref().unwrap().filename, "Screenshot 1.png");
}

#[test]
fn dismiss_waits_for_hover_and_extraction() {
    let mut m = ScreenshotMonitor::new();
    assert_eq!(m.dismiss_decision(), DismissDecision::Dismiss);
    m.is_hovered = true;
    assert_eq!(m.dismiss_decision(), DismissDecision::Reschedule);
    m.is_hovered = false;
    m.is_extracting_text = true;
    assert_eq!(m.dismiss_decision(), DismissDecision::Reschedule);
    // Every set to false on a visible card reschedules — didSet has no edge.
    m.is_hud_visible = true;
    assert!(!m.set_hovered(true), "hovered schedules nothing");
    assert!(m.set_hovered(false), "false while visible reschedules");
    assert!(m.set_hovered(false), "still false — didSet still fires");
    m.dismiss();
    m.set_hovered(true);
    assert!(!m.set_hovered(false), "HUD hidden — no schedule");
    assert!(!m.is_hud_visible);
}

#[test]
fn pasteboard_and_pin_choose_by_content() {
    let mut m = ScreenshotMonitor::new();
    assert_eq!(m.copy_to_pasteboard(), PasteboardWrite::Nothing);
    assert_eq!(m.pinned_clip(), None);

    m.trigger_hud(card(
        "Screenshot A.png",
        Some("/Users/ops/Desktop/Screenshot A.png"),
        true,
    ));
    assert_eq!(
        m.copy_to_pasteboard(),
        PasteboardWrite::UrlAndImage("/Users/ops/Desktop/Screenshot A.png".into())
    );
    let clip = m.pinned_clip().unwrap();
    assert_eq!(clip.text, "/Users/ops/Desktop/Screenshot A.png");
    assert_eq!(clip.detail, "Pinned Screenshot");
    assert!(clip.pinned);

    m.trigger_hud(card("Screenshot B.png", None, true));
    assert_eq!(m.copy_to_pasteboard(), PasteboardWrite::ImageOnly);
    assert_eq!(m.pinned_clip().unwrap().text, "Screenshot B.png");

    m.trigger_hud(card("Screenshot C.png", None, false));
    assert_eq!(
        m.copy_to_pasteboard(),
        PasteboardWrite::Filename("Screenshot C.png".into())
    );
}

#[test]
fn annotation_notice_and_card_fields() {
    let mut m = ScreenshotMonitor::new();
    m.trigger_hud(card(
        "Screenshot 1.png",
        Some("/Desktop/Screenshot 1.png"),
        true,
    ));
    m.accept_annotation(true, Some("/Desktop/Screenshot 1 copy.png"), 2_000.0);
    assert_eq!(
        m.annotation_notice.as_deref(),
        Some("Saved Screenshot 1 copy.png")
    );
    let item = m.latest.as_ref().unwrap();
    assert_eq!(item.filename, "Screenshot 1 copy.png");
    assert_eq!(item.url.as_deref(), Some("/Desktop/Screenshot 1 copy.png"));

    m.accept_annotation(true, None, 2_500.0);
    assert_eq!(m.annotation_notice.as_deref(), Some("Saved a copy"));
    // No url → filename stays from the card, url stays too.
    let item = m.latest.as_ref().unwrap();
    assert_eq!(item.filename, "Screenshot 1 copy.png");
    assert_eq!(item.url.as_deref(), Some("/Desktop/Screenshot 1 copy.png"));

    // Hidden HUD reappears for the annotation.
    let mut m2 = ScreenshotMonitor::new();
    m2.accept_annotation(true, Some("/x.png"), 3_000.0);
    assert!(m2.is_hud_visible);
    assert_eq!(m2.latest.as_ref().unwrap().filename, "x.png");
}

#[test]
fn extraction_generations_reject_stale_results() {
    let mut m = ScreenshotMonitor::new();
    // Nothing to read → the failure lands on the card, no generation bump.
    m.trigger_hud(card("Screenshot.png", None, false));
    assert_eq!(m.begin_extraction(false), None);
    assert_eq!(
        m.latest.as_ref().unwrap().extracted_text.as_deref(),
        Some("Couldn't read this screenshot")
    );

    // A decodable card starts a generation.
    m.trigger_hud(card("Screenshot 2.png", None, true));
    let gen = m.begin_extraction(true).unwrap();
    assert!(m.is_extracting_text);
    // A stale generation is dropped entirely.
    assert_eq!(m.apply_extracted("old", "id-1", gen - 1), None);
    assert!(m.is_extracting_text);
    // The right generation but a replaced card's id: no application.
    assert_eq!(m.apply_extracted("txt", "different-id", gen), None);
    // The matching pair lands and is handed to the pasteboard.
    assert_eq!(
        m.apply_extracted("hello text", "id-1", gen),
        Some("hello text".to_string())
    );
    assert!(!m.is_extracting_text);
    // Empty recognition → the "no text" phrase.
    let gen2 = m.begin_extraction(true).unwrap();
    assert_eq!(
        m.apply_extracted("", "id-1", gen2),
        Some("No readable text detected".to_string())
    );
}

#[test]
fn announce_dedupes_and_drops_stale_checks() {
    let mut m = ScreenshotMonitor::new();
    let g1 = m.next_check_generation();
    let g2 = m.next_check_generation();
    // The older check finishing late is dropped.
    assert!(!m.maybe_announce(
        "/Desktop/Screenshot 1.png",
        g1,
        card("Screenshot 1.png", None, false)
    ));
    assert!(!m.is_hud_visible);
    // The newest check announces — once per file.
    assert!(m.maybe_announce(
        "/Desktop/Screenshot 2.png",
        g2,
        card("Screenshot 2.png", None, false)
    ));
    assert!(m.is_hud_visible);
    assert!(!m.maybe_announce(
        "/Desktop/Screenshot 2.png",
        g2,
        card("Screenshot 2.png", None, false)
    ));
}

#[test]
fn screenshot_folder_prefers_a_custom_location_that_exists() {
    assert_eq!(
        screenshot_folder(true, Some("/else"), "/home/u", |s| s.into(), |_| false),
        Some("/home/u/Desktop".into()),
        "isolated runs always use the Desktop"
    );
    assert_eq!(
        screenshot_folder(
            false,
            Some("~/Shots"),
            "/home/u",
            |s| s.replace('~', "/home/u"),
            |p| p == "/home/u/Shots"
        ),
        Some("/home/u/Shots".into())
    );
    // Custom set but not a directory → falls back to Desktop.
    assert_eq!(
        screenshot_folder(false, Some("~/Gone"), "/home/u", |s| s.into(), |_| false),
        Some("/home/u/Desktop".into())
    );
    // Empty custom → Desktop.
    assert_eq!(
        screenshot_folder(false, Some(""), "/home/u", |s| s.into(), |_| true),
        Some("/home/u/Desktop".into())
    );
    assert_eq!(ARTWORK_PIXELS, 640);
    assert_eq!(QUEUE_PIXELS, 96);
}

// MARK: - WindowList

#[test]
fn window_entries_keep_named_layer_zero_windows() {
    let raw = vec![
        RawWindow {
            layer: Some(0),
            name: Some("Editor".into()),
            owner: Some("Xcode".into()),
            number: Some(42),
        },
        RawWindow {
            layer: Some(25), // menu bar extras etc — not layer 0
            name: Some("Status".into()),
            owner: Some("Control".into()),
            number: Some(1),
        },
        RawWindow {
            layer: Some(0),
            name: Some("".into()), // empty title — dropped
            owner: Some("Finder".into()),
            number: Some(2),
        },
        RawWindow {
            layer: Some(0),
            name: None, // no title key at all
            owner: Some("Safari".into()),
            number: Some(3),
        },
        RawWindow {
            layer: Some(0),
            name: Some("Desktop".into()),
            owner: None,
            number: Some(4),
        },
        RawWindow {
            layer: None, // missing layer → -1 → dropped
            name: Some("Weird".into()),
            owner: Some("Odd".into()),
            number: None,
        },
    ];
    let entries = window_entries(&raw);
    assert_eq!(entries.len(), 1);
    assert_eq!(entries[0].number, 42);
    assert_eq!(entries[0].owner, "Xcode");
    assert_eq!(entries[0].title, "Editor");
    // nil raw list → empty, never a crash.
    assert!(window_entries(&[]).is_empty());
}

// MARK: - IslandMenuTracking

#[test]
fn menu_tracker_holds_while_any_menu_tracks() {
    let mut t = MenuTracker::new();
    assert!(!t.is_tracking());
    t.begin(0x10);
    t.begin(0x20);
    assert!(t.is_tracking());
    t.end(0x10);
    assert!(t.is_tracking(), "the second menu still holds");
    t.end(0x20);
    assert!(!t.is_tracking());
    t.begin(0x30);
    t.stop();
    assert!(!t.is_tracking());
}

// MARK: - LaunchAtLogin

#[test]
fn launch_at_login_gate_and_transition() {
    assert!(!launch_at_login_supported(
        true,
        "local.febose.droppy",
        "local.febose.droppy",
        "app"
    ));
    assert!(!launch_at_login_supported(
        false,
        "other.id",
        "local.febose.droppy",
        "app"
    ));
    assert!(!launch_at_login_supported(
        false,
        "local.febose.droppy",
        "local.febose.droppy",
        ""
    ));
    assert!(launch_at_login_supported(
        false,
        "local.febose.droppy",
        "local.febose.droppy",
        "app"
    ));

    assert_eq!(
        set_enabled_decision(true, false, LoginItemStatus::Other),
        LoginItemAction::Unsupported
    );
    assert_eq!(
        set_enabled_decision(true, true, LoginItemStatus::Enabled),
        LoginItemAction::Nothing,
        "already enabled — no re-register"
    );
    assert_eq!(
        set_enabled_decision(true, true, LoginItemStatus::Other),
        LoginItemAction::Register
    );
    assert_eq!(
        set_enabled_decision(false, true, LoginItemStatus::Enabled),
        LoginItemAction::Unregister
    );
    assert_eq!(
        set_enabled_decision(false, true, LoginItemStatus::Other),
        LoginItemAction::Nothing
    );
}
