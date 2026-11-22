//! `NotesDatabase` + `NoteCapture` + checklist/tidy fixtures — temp dirs
//! only, mirroring `NotesTests`.

use droppy_core::notecapture::*;
use droppy_core::notedates::{at, Note};
use droppy_core::notesdb::*;
use tempfile::TempDir;

fn db(dir: &TempDir) -> NotesDb {
    NotesDb::open(dir.path().join("notes.db").to_str().unwrap()).unwrap()
}

fn note(id: &str, text: &str) -> StoredNote {
    StoredNote {
        id: id.into(),
        text: text.into(),
        ..Default::default()
    }
}

#[test]
fn save_load_round_trip_and_diff_only_writes_changes() {
    let dir = TempDir::new().unwrap();
    let mut db = db(&dir);
    let mut a = note("a", "Alpha");
    a.is_important = true;
    a.due_at = at(2026, 11, 20, 17, 0);
    let b = note("b", "Beta");
    db.save(&[a.clone(), b]);
    let loaded = db.load_all();
    assert_eq!(
        loaded.iter().map(|n| n.text.as_str()).collect::<Vec<_>>(),
        ["Alpha", "Beta"]
    );
    assert!(loaded[0].is_important);
    assert_eq!(loaded[0].due_at, at(2026, 11, 20, 17, 0));

    // Removing b deletes its row; a stays untouched.
    db.save(std::slice::from_ref(&a));
    let loaded = db.load_all();
    assert_eq!(loaded.len(), 1);
    assert_eq!(loaded[0].text, "Alpha");
}

#[test]
fn unencodable_note_keeps_last_good_bytes() {
    let dir = TempDir::new().unwrap();
    let mut db = db(&dir);
    let a = note("a", "Alpha");
    db.save(std::slice::from_ref(&a));
    // NaN sort_index can't encode — the row keeps its old bytes, not a deletion.
    let mut bad = a.clone();
    bad.sort_index = f64::NAN;
    assert!(db.write(&[bad], None));
    let loaded = db.load_all();
    assert_eq!(loaded.len(), 1);
    assert_eq!(loaded[0].text, "Alpha");
}

#[test]
fn meta_round_trip() {
    let dir = TempDir::new().unwrap();
    let mut db = db(&dir);
    assert!(db.meta("k").is_none());
    assert!(db.write(&[], Some(("k", "v"))));
    assert_eq!(db.meta("k").as_deref(), Some("v"));
}

#[test]
fn legacy_duplicate_ids_do_not_overwrite_notes() {
    let dir = TempDir::new().unwrap();
    let mut db = db(&dir);
    let now = at(2026, 11, 11, 10, 0).unwrap();
    // Two legacy notes sharing an id.
    let legacy = serde_json::json!([
        {"id": "same-id", "text": "First", "createdAt": 0.0},
        {"id": "same-id", "text": "Second", "createdAt": 0.0},
    ]);
    let blob = serde_json::to_vec(&legacy).unwrap();
    match db.import_legacy(Some(&blob), now) {
        ImportResult::Imported { count, .. } => assert_eq!(count, 2),
        other => panic!("expected Imported, got {other:?}"),
    }
    let notes = db.load_all();
    let texts: Vec<&str> = notes.iter().map(|n| n.text.as_str()).collect();
    assert_eq!(texts, ["First", "Second"]);
    let ids: std::collections::HashSet<&str> = notes.iter().map(|n| n.id.as_str()).collect();
    assert_eq!(ids.len(), 2, "a duplicate legacy id got a fresh one");
    // A second call is a no-op.
    assert_eq!(
        db.import_legacy(Some(&blob), now),
        ImportResult::AlreadyImported
    );
}

#[test]
fn legacy_nothing_to_import_still_writes_the_marker() {
    let dir = TempDir::new().unwrap();
    let mut db = db(&dir);
    assert_eq!(
        db.import_legacy(None, at(2026, 11, 11, 10, 0).unwrap()),
        ImportResult::NothingToImport
    );
    assert!(db.meta(IMPORTED_MARKER).is_some());
}

#[test]
fn damaged_legacy_entries_survive_through_their_text() {
    let now = at(2026, 11, 11, 10, 0).unwrap();
    let id = || "fresh-id".to_string();
    let blob = br#"[{"id":"ok","text":"Good"},{"text":"Text only"},42,{"nope":1}]"#;
    let notes = decode_legacy(blob, now, &id);
    let texts: Vec<&str> = notes.iter().map(|n| n.text.as_str()).collect();
    assert_eq!(
        texts,
        ["Good", "Text only"],
        "numbers and textless objects dropped"
    );
    // Order is kept in sortIndex.
    assert_eq!(notes[0].sort_index, 0.0);
    assert_eq!(notes[1].sort_index, 1.0);
}

// MARK: - NoteText checklist + tidy

#[test]
fn checklist_lines_move_out_only_once_finished() {
    let typing = extract_checklist("intro\n- [ ] milk", true);
    assert!(typing.1.is_empty(), "the line being typed stays");
    let finished = extract_checklist("intro\n- [ ] milk\n", true);
    assert_eq!(finished.1, [("milk".to_string(), false)]);
    assert_eq!(finished.0, "intro\n");
    assert_eq!(
        checklist_item("* [X] done thing"),
        Some(("done thing".to_string(), true))
    );
    assert_eq!(
        checklist_item("[ ] bare"),
        Some(("bare".to_string(), false))
    );
    assert_eq!(checklist_item("- not a box"), None);
}

#[test]
fn tidied_on_close_promotes_and_cleans() {
    let mut note = Note {
        text: "Groceries".into(),
        body: "Big shop\n- [ ] milk\n- [x] eggs\n".into(),
        checklist: vec![("bread".into(), false), ("  ".into(), false)],
        ..Default::default()
    };
    let tidy = tidied_on_close(&note, " Groceries ").unwrap();
    assert_eq!(tidy.text, "Groceries");
    assert_eq!(tidy.body, "Big shop");
    assert_eq!(
        tidy.checklist,
        [
            ("bread".into(), false),
            ("milk".into(), false),
            ("eggs".into(), true)
        ]
    );

    note.body = "\nNew title\nmore".to_string();
    let promoted = tidied_on_close(&note, "").unwrap();
    assert_eq!(
        promoted.text, "New title",
        "a cleared title takes the body's first line"
    );
    assert_eq!(promoted.body, "more");
    let empty = Note {
        text: "Old".into(),
        ..Default::default()
    };
    assert!(
        tidied_on_close(&empty, "   ").is_none(),
        "nothing left: ask before deleting"
    );
}

#[test]
fn open_note_keeps_island_open_when_the_list_takes_focus() {
    assert!(
        keeps_island_open(Some(false), true),
        "focus in the list keeps an open note"
    );
    assert!(keeps_island_open(Some(true), false));
    assert!(keeps_island_open(Some(true), true));
    assert!(!keeps_island_open(Some(false), false));
    assert!(!keeps_island_open(None, false));
}

// MARK: - NoteCapture

#[test]
fn draft_text_splits_title_and_body_and_caps_the_title() {
    let d = draft_text("Groceries\n\nMilk\nEggs").unwrap();
    assert_eq!(d.title, "Groceries");
    assert_eq!(d.body, "Milk\nEggs");
    // An over-80-char first line cuts at a word and keeps the line in the body.
    let long = format!("{}\nrest", "word ".repeat(30));
    let d = draft_text(&long).unwrap();
    assert!(d.title.chars().count() <= 81);
    assert!(d.title.ends_with('\u{2026}'));
    assert!(d.body.contains("word"));
    assert!(draft_text("   ").is_none());
}

#[test]
fn a_lone_url_becomes_a_link_draft() {
    let d = draft_text("https://example.com/path/to").unwrap();
    assert_eq!(d.title, "example.com/path/to");
    assert_eq!(d.attachments.len(), 1);
    assert!(
        web_url("https://a b").is_none(),
        "whitespace means not a lone link"
    );
    assert!(web_url("ftp://x").is_none());
}

#[test]
fn drop_merges_files_links_and_texts() {
    let file = url::Url::parse("file:///tmp/report.pdf").unwrap();
    let link = url::Url::parse("https://example.com").unwrap();
    let texts = vec![
        "First".to_string(),
        "https://second.com".to_string(),
        "Second".to_string(),
    ];
    let d = draft_drop(&[file], &[link], &texts).unwrap();
    assert_eq!(d.title, "report.pdf");
    // File wins the title; link + text-link become attachments; text → body.
    assert_eq!(d.attachments.len(), 3, "file + two links");
    assert_eq!(d.body, "First\n\nSecond");
}

#[test]
fn draft_links_strips_www_and_counts_more() {
    let a = url::Url::parse("https://www.example.com/a").unwrap();
    let b = url::Url::parse("https://b.com").unwrap();
    let d = draft_links(&[a, b]).unwrap();
    assert_eq!(d.title, "example.com/a + 1 more");
}
