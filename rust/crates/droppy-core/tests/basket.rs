//! `BasketSlots`/`BasketDelivery`/`TrackedFolders`/`DroppyURLRouter`
//! fixture tests — mirrors `Pass4Tests`, `IntegrationsTests` URL cases.

use droppy_core::basket::*;
use droppy_core::tray::Item;
use droppy_core::url_router::{parse, Command, RouteError};
use std::collections::HashSet;

fn set(v: &[usize]) -> HashSet<usize> {
    v.iter().copied().collect()
}

#[test]
fn choose_picks_like_a_shake() {
    // multi off → always slot 0
    assert_eq!(choose(&set(&[1, 2]), &set(&[]), false), 0);
    // first visible empty slot wins
    assert_eq!(choose(&set(&[0, 2]), &set(&[2]), true), 0);
    // smallest parked-but-hidden slot next
    assert_eq!(choose(&set(&[0, 2]), &set(&[0, 1, 2]), true), 1);
    // a free slot after that
    assert_eq!(choose(&set(&[0]), &set(&[0]), true), 1);
    // a hidden parked slot still wins over a visible filled one
    assert_eq!(choose(&set(&[3]), &set(&[0, 1, 2, 3]), true), 0);
    assert_eq!(choose(&set(&[]), &set(&[]), true), 0);
}

#[test]
fn deliver_picks_the_shake_slot_and_dedupes_on_identity() {
    // "One visible empty basket wins over a parked one, like a shake."
    let parked: HashSet<String> = ["/p/parked.txt".to_string()].into_iter().collect();
    let (slot, fresh) = deliver(
        &["/p/fresh.txt".to_string()],
        &parked,
        &set(&[0]),
        &set(&[1]),
        true,
        MAXIMUM,
    );
    assert_eq!(slot, Some(0));
    assert_eq!(fresh, ["/p/fresh.txt"]);

    // "The same file offered again is skipped on its original path."
    let (slot, fresh) = deliver(
        &["/p/parked.txt".to_string()],
        &parked,
        &set(&[0]),
        &set(&[0, 1]),
        true,
        MAXIMUM,
    );
    assert_eq!(fresh.len(), 0);
    assert!(slot.is_some(), "the slot is still reported");

    assert_eq!(
        deliver(&["/x".to_string()], &parked, &set(&[]), &set(&[]), true, 0).0,
        None
    );
}

#[test]
fn delivery_slot_joins_the_smallest_parked() {
    // "a delivery joins the smallest already-parked slot so files stay together"
    assert_eq!(delivery_slot(&[0, 0, 2, 0], true), 2);
    assert_eq!(delivery_slot(&[0, 0, 0, 0], true), 0);
    assert_eq!(delivery_slot(&[0, 0, 2, 0], false), 0);
}

#[test]
fn all_items_sorted_newest_first_across_slots() {
    let mk = |p: &str, added: f64| Item {
        id: p.into(),
        path: p.into(),
        added,
        source: None,
        copy_failed: false,
        pinned: false,
        folder_id: None,
    };
    let all = all_items(vec![
        vec![mk("/s0/new", 3.0), mk("/s0/old", 1.0)],
        vec![mk("/s2/mid", 2.0)],
    ]);
    assert_eq!(
        all.iter().map(|i| i.path.as_str()).collect::<Vec<_>>(),
        ["/s0/new", "/s2/mid", "/s0/old"],
        "per-slot order is newest first, so the union re-sorts by added"
    );
}

#[test]
fn parked_paths_use_source_identity_and_skip_failures() {
    let item = |path: &str, source: Option<&str>, failed: bool| Item {
        id: path.into(),
        path: path.into(),
        added: 0.0,
        source: source.map(str::to_string),
        copy_failed: failed,
        pinned: false,
        folder_id: None,
    };
    let paths = parked_paths(&[
        item("/copies/u/a.txt", Some("/r/a.txt"), false),
        item("/r/b.txt", None, false),
        item("/r/retry.txt", None, true), // placeholder never blocks
    ]);
    assert!(paths.contains("/r/a.txt"));
    assert!(paths.contains("/r/b.txt"));
    assert!(!paths.contains("/r/retry.txt"));
    assert!(
        !paths.contains("/copies/u/a.txt"),
        "the copy's own path is not the identity"
    );
}

#[test]
fn is_settled_blocks_partial_and_lock_names() {
    for bad in [
        "a.crdownload",
        "b.download",
        "c.PART",
        "~$lock.docx",
        "~tmp",
    ] {
        assert!(!is_settled(bad), "{bad}");
    }
    for good in ["a.txt", "b.PARTLY", "download.pdf", ".part-hidden"] {
        // .part-hidden is hidden, not a suffix match — is_settled lets it
        // through and `listing` still filters the leading dot.
        assert!(is_settled(good), "{good}");
    }
    let listed = listing([
        "a.txt".to_string(),
        ".ds".to_string(),
        "x.crdownload".to_string(),
    ]);
    assert_eq!(listed, ["a.txt".to_string()].into_iter().collect());
}

#[test]
fn fresh_files_reports_sorted_newcomers_only() {
    let known: HashSet<String> = ["a.txt".to_string()].into_iter().collect();
    let names: HashSet<String> = [
        "a.txt".to_string(),
        "z.txt".to_string(),
        "b.txt".to_string(),
    ]
    .into_iter()
    .collect();
    assert_eq!(
        fresh_files("/w", &names, &known),
        Some(vec!["/w/b.txt".into(), "/w/z.txt".into()])
    );
    assert_eq!(fresh_files("/w", &known, &known), None);
}

// MARK: - DroppyURLRouter

#[test]
fn parses_every_supported_command() {
    assert_eq!(parse("droppy-local://open/island"), Ok(Command::OpenIsland));
    assert_eq!(
        parse("droppy-local://open/settings"),
        Ok(Command::OpenSettings)
    );
    assert_eq!(
        parse("droppy-local://open/page?tab=agents"),
        Ok(Command::OpenPage("agents".into()))
    );
    assert_eq!(
        parse("droppy-local://copy/text?text=hello%20world"),
        Ok(Command::CopyText("hello world".into()))
    );
    assert_eq!(
        parse("droppy-local://add/tray?url=file:///tmp/a.txt&url=file:///tmp/b.txt"),
        Ok(Command::AddToTray(vec![
            "/tmp/a.txt".into(),
            "/tmp/b.txt".into()
        ]))
    );
    // `+` is a literal plus in a query value, not a space.
    assert_eq!(
        parse("droppy-local://copy/text?text=a+b"),
        Ok(Command::CopyText("a+b".into()))
    );
}

#[test]
fn rejects_invalid_commands() {
    use RouteError::*;
    let cases: [(&str, RouteError); 12] = [
        ("https://open/island", UnsupportedScheme),
        ("droppy-local://stranger/island", UnknownHost),
        ("droppy-local://open/unknown", UnknownPath),
        ("droppy-local://user@open/island", UnexpectedUserInfo),
        ("droppy-local://open:1234/island", UnexpectedPort),
        ("droppy-local://open/island#x", UnexpectedFragment),
        ("droppy-local://open/page?tab=not-a-tab", InvalidTab),
        (
            "droppy-local://open/page?tab=agents&extra=1",
            UnexpectedQueryKey("extra".into()),
        ),
        ("droppy-local://open/page", MissingValue("tab".into())),
        (
            "droppy-local://add/tray?url=https://example.com/a.txt",
            InvalidFileUrl,
        ),
        ("droppy-local://copy/text?text=", EmptyText),
        (
            "droppy-local://copy/text?text=a&text=b",
            DuplicateValue("text".into()),
        ),
    ];
    for (input, expected) in cases {
        assert_eq!(parse(input), Err(expected), "for {input}");
    }
    assert_eq!(
        parse("droppy-local://open/island?x=1"),
        Err(UnexpectedQueryKey("x".into()))
    );
}

#[test]
fn rejects_oversized_text_and_too_many_files() {
    let long = "x".repeat(4_001);
    assert_eq!(
        parse(&format!("droppy-local://copy/text?text={long}")),
        Err(RouteError::TextTooLong)
    );
    let files = (0..17)
        .map(|i| format!("url=file%3A%2F%2F%2Ftmp%2F{i}.txt"))
        .collect::<Vec<_>>()
        .join("&");
    assert_eq!(
        parse(&format!("droppy-local://add/tray?{files}")),
        Err(RouteError::TooManyFiles)
    );
}

#[test]
fn nil_and_empty_values_route_differently() {
    // `?tab` has no `=` — a nil value, which compactMap drops, so it reads
    // as a duplicate check failure like Swift's values.count == 0…
    assert_eq!(
        parse("droppy-local://open/page?tab"),
        Err(RouteError::DuplicateValue("tab".into()))
    );
    // …while `?tab=` is one empty value, rejected by the tab whitelist.
    assert_eq!(
        parse("droppy-local://open/page?tab="),
        Err(RouteError::InvalidTab)
    );
}
