//! Phase 3b fixtures: ClipImporters, ClipboardEncryption, RichTextClipboard
//! rules, and the capture/window predicates — mirroring
//! `ClipboardParityTests`, `CaptureStudioTests`, `ScreenshotMonitorTests`.

use droppy_core::capture;
use droppy_core::encryption::{ClipboardEncryption, EncryptionError};
use droppy_core::importers::{self, ImportSource};
use droppy_core::richtext;
use serde_json::{json, Map, Value};

// MARK: - ClipImporters

#[test]
fn maccy_and_raycast_parsers_and_dedupe() {
    let maccy =
        r#"{"items":[{"value":"first","type":"text"},{"value":"second"},{"value":"first"}]}"#;
    let texts = importers::parse_maccy(maccy.as_bytes());
    assert_eq!(texts, ["first", "second", "first"]);
    let clips = importers::items_from(&texts, ImportSource::Maccy);
    let got: Vec<&str> = clips.iter().map(|c| c.text.as_str()).collect();
    assert_eq!(got, ["first", "second"]);
    assert!(clips.iter().all(|c| c.detail == "Imported from Maccy"
        && c.bundle_id == "com.p0deje.Maccy"
        && !c.code));

    let raycast = r#"[{"text":"alpha"},{"content":"beta"},{"text":"gamma"}]"#;
    assert_eq!(
        importers::parse_raycast_export(raycast.as_bytes()),
        ["alpha", "beta", "gamma"]
    );
    let csv = "text,createdAt\n\"hello, world\",2024-01-01\nplain,2024-01-02\n";
    assert_eq!(
        importers::parse_raycast_export(csv.as_bytes()),
        ["hello, world", "plain"]
    );

    let rows: Vec<Map<String, Value>> = vec![
        json!({"text": "one"}).as_object().unwrap().clone(),
        json!({"content": "two"}).as_object().unwrap().clone(),
        json!({"other": 1}).as_object().unwrap().clone(),
        json!({"text": ""}).as_object().unwrap().clone(),
    ];
    assert_eq!(importers::parse_raycast_rows(&rows), ["one", "two"]);
}

#[test]
fn raycast_database_uses_read_only_argv_and_parsed_rows() {
    let seen = std::cell::RefCell::new(Vec::<Vec<String>>::new());
    let texts = importers::raycast_database_texts(true, "/tmp/raycast-fixture.sqlite", &|args| {
        seen.borrow_mut().push(args.to_vec());
        Some(vec![
            json!({"text": "copied from db"})
                .as_object()
                .unwrap()
                .clone(),
            json!({"text": "copied from db"})
                .as_object()
                .unwrap()
                .clone(),
        ])
    });
    assert_eq!(texts, ["copied from db"]);
    let seen = seen.borrow();
    assert_eq!(seen.len(), 1);
    assert!(seen[0].contains(&"-readonly".to_string()));
    assert!(seen[0].contains(&"-json".to_string()));
    assert!(seen[0].last().unwrap().starts_with("SELECT"));
    // A missing database never reaches the runner.
    let texts = importers::raycast_database_texts(false, "/nope", &|_| panic!("must not run"));
    assert!(texts.is_empty());
}

#[test]
fn csv_reader_keeps_quoted_newlines_and_survives_a_bom() {
    let csv = "\u{FEFF}text,createdAt\n\"line one\nline two\",1\nplain,2\n";
    assert_eq!(
        importers::parse_raycast_export(csv.as_bytes()),
        ["line one\nline two", "plain"]
    );
}

#[test]
fn items_from_guesses_code_like_swift() {
    let texts = vec![
        "func main() {}".to_string(),
        "import Foundation".to_string(),
        "class Foo {}".to_string(),
        "just a note".to_string(),
        "  func trimmed() {}".to_string(),
    ];
    let clips = importers::items_from(&texts, ImportSource::Raycast);
    let code: Vec<bool> = clips.iter().map(|c| c.code).collect();
    assert_eq!(code, [true, true, true, false, true]);
    assert!(clips.iter().all(|c| c.bundle_id == "com.raycast.macos"));
}

// MARK: - ClipboardEncryption

#[test]
fn encryption_round_trip_tamper_and_wrong_key() {
    let crypto = ClipboardEncryption::generate();
    let payload = b"formatted clipboard payload";
    let cipher = crypto.encrypt(payload).unwrap();
    assert_ne!(cipher, payload);
    assert_eq!(crypto.decrypt(&cipher).unwrap(), payload);
    let mut tampered = cipher.clone();
    let last = tampered.len() - 1;
    tampered[last] ^= 0x01;
    assert!(crypto.decrypt(&tampered).is_err());
    let other = ClipboardEncryption::generate();
    assert!(other.decrypt(&cipher).is_err());
}

#[test]
fn encryption_key_length_is_validated() {
    assert!(matches!(
        ClipboardEncryption::new(&[0u8; 16]),
        Err(EncryptionError::InvalidKey)
    ));
    assert!(ClipboardEncryption::new(&[7u8; 32]).is_ok());
}

// MARK: - RichTextClipboard rules

#[test]
fn sanitize_strips_scripts_and_remote_images() {
    let html = r#"<p>hi</p><script>alert(1)</script><img src="https://x/y.png"><script/>"#;
    let cleaned = richtext::sanitize_html(html);
    assert!(cleaned.contains("<p>hi</p>"));
    assert!(!cleaned.contains("script"));
    assert!(!cleaned.contains("img"));
    // A local image tag is not remote — kept.
    let local = r#"<img src="file:///tmp/a.png">"#;
    assert_eq!(richtext::sanitize_html(local), local);
}

#[test]
fn unsafe_links_match_the_swift_rules() {
    assert!(richtext::is_unsafe_link("javascript:alert(1)"));
    assert!(richtext::is_unsafe_link("JavaScript:x"));
    assert!(richtext::is_unsafe_link("https://evil.com/i.PNG"));
    assert!(!richtext::is_unsafe_link("https://evil.com/page"));
    assert!(!richtext::is_unsafe_link("ftp://host/i.png"));
    assert!(richtext::is_remote_image("http://a/b.jpg?sz=1"));
    assert!(!richtext::is_remote_image("https://a/b.txt"));
}

#[test]
fn richtext_bounds_match_constants() {
    assert_eq!(richtext::MAXIMUM_SOURCE_BYTES, 2 * 1024 * 1024);
    assert_eq!(richtext::MAXIMUM_CHARACTERS, 50_000);
    assert_eq!(richtext::MAXIMUM_RTF_BYTES, 128 * 1024);
    assert!(richtext::accepts_source(1));
    assert!(!richtext::accepts_source(0));
    assert!(!richtext::accepts_source(
        richtext::MAXIMUM_SOURCE_BYTES + 1
    ));
    // Character truncation is by chars, not bytes.
    let long = "a".repeat(richtext::MAXIMUM_CHARACTERS + 10);
    assert_eq!(
        richtext::truncate_characters(&long).chars().count(),
        richtext::MAXIMUM_CHARACTERS
    );
}

#[test]
fn bounded_rtf_halves_until_it_fits() {
    // encode(n) returns a blob of n bytes.
    let encode = |n: usize| Some(n);
    let size_of = |b: &usize| *b;
    // 200k source, cap 128k — 100k fits.
    assert_eq!(
        richtext::bounded_rtf(200 * 1024, encode, size_of),
        Some(100 * 1024)
    );
    // Under the cap first try.
    assert_eq!(
        richtext::bounded_rtf(64 * 1024, encode, size_of),
        Some(64 * 1024)
    );
    // Empty encode is nil.
    let empty = |_: usize| Some(0usize);
    assert_eq!(richtext::bounded_rtf(1024, empty, size_of), None);
}

// MARK: - WindowPickerFilter + CaptureNaming

fn win(
    id: u32,
    f: (f64, f64, f64, f64),
    pid: i32,
    layer: i32,
    on_screen: bool,
) -> capture::CaptureWindow {
    capture::CaptureWindow {
        id,
        owner_pid: pid,
        layer,
        on_screen,
        frame: capture::Rect {
            x: f.0,
            y: f.1,
            w: f.2,
            h: f.3,
        },
    }
}

#[test]
fn picker_drops_own_windows_odd_layers_and_slivers() {
    let good = win(1, (10.0, 10.0, 800.0, 600.0), 99, 0, true);
    let ours = win(2, (0.0, 0.0, 400.0, 300.0), 7, 0, true);
    let offscreen = win(3, (0.0, 0.0, 400.0, 300.0), 99, 0, false);
    let menu_layer = win(4, (0.0, 0.0, 400.0, 300.0), 99, 25, true);
    let sliver = win(5, (0.0, 0.0, 20.0, 600.0), 99, 0, true);
    let got = capture::pickable(&[good, ours, offscreen, menu_layer, sliver], Some(7), 40.0);
    assert_eq!(got.iter().map(|w| w.id).collect::<Vec<_>>(), [1]);
}

#[test]
fn picker_topmost_includes_right_and_bottom_edges() {
    let front = win(1, (0.0, 0.0, 400.0, 400.0), 99, 0, true);
    let behind = win(2, (0.0, 0.0, 400.0, 400.0), 98, 0, true);
    let windows = vec![front.clone(), behind];
    // The pass-10 pin: CGRect.contains misses right/bottom edges.
    assert!(capture::topmost_at(400.0, 200.0, &windows).unwrap().id == 1);
    assert!(capture::topmost_at(200.0, 400.0, &windows).unwrap().id == 1);
    assert!(capture::topmost_at(10.0, 10.0, &windows).unwrap().id == 1);
    assert!(capture::topmost_at(500.0, 500.0, &windows).is_none());
    // Arrow-key cycling wraps in z-order.
    assert_eq!(capture::next_window(&windows, None).unwrap().id, 1);
    assert_eq!(capture::next_window(&windows, Some(2)).unwrap().id, 1);
    assert!(capture::next_window(&[], None).is_none());
}

#[test]
fn unique_destination_skips_taken_names() {
    let taken = |n: &str| n.ends_with("Capture.png") || n.ends_with("Capture 2.png");
    assert_eq!(
        capture::unique_destination("Capture", "png", "/tmp", &taken),
        "/tmp/Capture 3.png"
    );
    let blank = capture::unique_destination("   ", "png", "/tmp", &|_| false);
    assert_eq!(blank, "/tmp/Capture.png");
}

#[test]
fn clamped_range_and_clock() {
    assert_eq!(
        capture::clamped_range(-5.0, 20.0, 10.0, 0.1),
        Some((0.0, 10.0))
    );
    assert_eq!(capture::clamped_range(5.0, 5.01, 10.0, 0.1), None);
    assert_eq!(capture::clamped_range(0.0, 1.0, 0.0, 0.1), None);
    assert_eq!(capture::clock(65.7), "01:05");
    assert_eq!(capture::clock(0.0), "00:00");
    assert_eq!(capture::clock(-3.0), "00:00");
}

// MARK: - ScreenshotMonitorService predicates

#[test]
fn only_screenshot_names_are_considered() {
    assert!(capture::is_screenshot_name(
        "Screenshot 2026-11-17 at 08.00.00.png"
    ));
    assert!(capture::is_screenshot_name("Screen Shot 2026-11-17.png"));
    assert!(!capture::is_screenshot_name("notes.txt"));
    assert!(!capture::is_screenshot_name("my-Screenshot.png"));
}

#[test]
fn newest_picks_latest_recent_and_ignores_stale() {
    let now = 1_000_000.0;
    let entries = vec![
        ("/tmp/Screenshot old.png".to_string(), now - 3600.0),
        ("/tmp/Screenshot recent.png".to_string(), now - 2.0),
        ("/tmp/Screen Shot latest.png".to_string(), now - 1.0),
        ("/tmp/notes.txt".to_string(), now),
    ];
    assert_eq!(
        capture::newest(&entries, now).unwrap().0,
        "/tmp/Screen Shot latest.png"
    );
    let stale = vec![("/tmp/Screenshot old.png".to_string(), now - 3600.0)];
    assert!(capture::newest(&stale, now).is_none());
    assert!(capture::newest(&[], now).is_none());
}

#[test]
fn applied_text_only_lands_on_the_right_card() {
    assert_eq!(capture::applied_text(Some("a"), "b", "x"), None);
    assert_eq!(capture::applied_text(None, "a", "x"), None);
    assert_eq!(
        capture::applied_text(Some("a"), "a", ""),
        Some("No readable text detected".into())
    );
    assert_eq!(
        capture::applied_text(Some("a"), "a", "hello"),
        Some("hello".into())
    );
}
