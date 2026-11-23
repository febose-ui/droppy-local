//! `TimetableSource`/`RevisionSource`/`StudyEnhancedStorage` fixtures —
//! real temp sqlite stores with UTF-16LE blobs, mirroring `RegressionTests`
//! and `SchoolAuditTests`.

use droppy_core::homework::CalendarEntry;
use droppy_core::notedates::{at, Moment};
use droppy_core::school::*;
use rusqlite::Connection;
use tempfile::TempDir;

fn utf16le_hex(text: &str) -> String {
    text.encode_utf16()
        .flat_map(|u| u.to_le_bytes())
        .map(|b| format!("{b:02x}"))
        .collect()
}

fn store(dir: &TempDir, rows: &[(&str, &str)]) -> String {
    let path = dir.path().join("localstorage.sqlite3");
    let conn = Connection::open(&path).unwrap();
    conn.execute_batch("CREATE TABLE ItemTable (key TEXT, value BLOB);")
        .unwrap();
    for (k, v) in rows {
        conn.execute(
            &format!(
                "INSERT INTO ItemTable VALUES ('{k}', X'{}')",
                utf16le_hex(v)
            ),
            [],
        )
        .unwrap();
    }
    path.to_string_lossy().to_string()
}

fn entry(id: &str, start: Moment, end: Moment, category: &str) -> CalendarEntry {
    CalendarEntry {
        id: id.into(),
        title: id.into(),
        start,
        end,
        is_all_day: false,
        calendar_name: "School".into(),
        color_hex: None,
        location: None,
        category: category.into(),
        link: None,
    }
}

#[test]
fn timetable_reads_utf16_readonly_and_includes_zero_duration_items() {
    let dir = TempDir::new().unwrap();
    let json = r#"[{"id":"deadline","date":"2026-10-29","startTime":"00:00","endTime":"00:00","category":"canvas-homework","title":"Assignment"},{"id":"lesson","date":"2026-10-29","startTime":"09:00","endTime":"10:00","category":"sch-maths","title":"Maths"},{"id":"hidden","date":"2026-10-29","startTime":"09:00","category":"excluded","title":"Hidden"}]"#;
    let path = store(&dir, &[(TIMETABLE_KEY, json)]);
    let before = std::fs::read(&path).unwrap();
    let mut source = Timetable::new(vec![path.clone()]);
    let now = at(2026, 10, 29, 8, 0).unwrap();
    let start = at(2026, 10, 29, 0, 0).unwrap();
    let end = at(2026, 10, 30, 0, 0).unwrap();
    let events = source.events_in(start, end, now);
    let ids: Vec<&str> = events.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(ids, ["deadline", "lesson"]);
    assert!(source.available());
    assert_eq!(
        std::fs::read(&path).unwrap(),
        before,
        "read leaves the file untouched"
    );
}

#[test]
fn empty_timetable_remains_available() {
    let dir = TempDir::new().unwrap();
    let path = store(&dir, &[(TIMETABLE_KEY, "[]")]);
    let mut source = Timetable::new(vec![path]);
    source.reload_if_needed(at(2026, 11, 11, 10, 0).unwrap(), 0.0);
    assert!(source.available());
    assert!(source.entries().is_empty());
}

#[test]
fn missing_timetable_does_not_create_database() {
    let dir = TempDir::new().unwrap();
    let path = dir
        .path()
        .join("missing.sqlite3")
        .to_string_lossy()
        .to_string();
    let mut source = Timetable::new(vec![path.clone()]);
    source.reload_if_needed(at(2026, 11, 11, 10, 0).unwrap(), 0.0);
    assert!(!source.available());
    assert!(!std::path::Path::new(&path).exists());
}

#[test]
fn timetable_survives_a_transient_read_failure_and_retries() {
    let dir = TempDir::new().unwrap();
    let json = r#"[{"date":"2026-11-18","startTime":"09:00","endTime":"10:00","category":"sch-maths","title":"Maths"}]"#;
    let path = store(&dir, &[(TIMETABLE_KEY, json)]);
    let now = at(2026, 11, 11, 10, 0).unwrap();
    let mut source = Timetable::new(vec![path.clone()]);
    source.reload_if_needed(now, 0.0);
    assert!(source.available());
    assert_eq!(source.entries().len(), 1);

    // The store becomes unreadable; the last good timetable stays.
    std::fs::write(&path, b"not a sqlite file").unwrap();
    source.reload_if_needed(now, 0.0);
    assert!(source.available(), "a failed read must not wipe the cache");
    assert_eq!(
        source.entries().len(),
        1,
        "the last good timetable survives"
    );

    // Repaired: the very next reload sees it, not a cached failure.
    std::fs::remove_file(&path).unwrap();
    let path = store(&dir, &[(TIMETABLE_KEY, "[]")]);
    let mut source = Timetable::new(vec![path]);
    source.reload_if_needed(now, 0.0);
    assert!(source.available(), "a repaired store is picked up at once");
    assert!(source.entries().is_empty());
}

#[test]
fn malformed_timetable_json_falls_back_cleanly() {
    let dir = TempDir::new().unwrap();
    let path = store(&dir, &[(TIMETABLE_KEY, "{not json")]);
    let mut source = Timetable::new(vec![path]);
    source.reload_if_needed(at(2026, 11, 11, 10, 0).unwrap(), 0.0);
    assert!(
        source.available(),
        "a readable-but-empty schedule is a real reading"
    );
    assert!(source.entries().is_empty());
}

#[test]
fn homework_feed_keeps_overdue_and_drops_support_sessions() {
    let now = at(2026, 11, 11, 10, 0).unwrap();
    let events = vec![
        entry(
            "old",
            at(2026, 10, 20, 17, 0).unwrap(),
            at(2026, 10, 20, 17, 0).unwrap(),
            "canvas-homework",
        ),
        {
            let mut support = entry(
                "s",
                at(2026, 11, 12, 15, 0).unwrap(),
                at(2026, 11, 12, 15, 0).unwrap(),
                "canvas-homework",
            );
            support.title = "Mathematics support lesson".into();
            support
        },
        entry(
            "soon",
            at(2026, 11, 13, 17, 0).unwrap(),
            at(2026, 11, 13, 17, 0).unwrap(),
            "canvas-homework",
        ),
        entry(
            "lesson",
            at(2026, 11, 13, 9, 0).unwrap(),
            at(2026, 11, 13, 10, 0).unwrap(),
            "sch-maths",
        ),
        entry(
            "ancient",
            at(2026, 9, 1, 17, 0).unwrap(),
            at(2026, 9, 1, 17, 0).unwrap(),
            "canvas-homework",
        ),
    ];
    let hw = upcoming_homework(&events, now, 10, 30);
    let ids: Vec<&str> = hw.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(
        ids,
        ["old", "soon"],
        "overdue ≤30d stays; support + non-homework + ancient out"
    );
}

#[test]
fn revision_reads_deck_progress() {
    let mut values = std::collections::HashMap::new();
    values.insert(
        "se.notes.cardDone.A Level|9618|caie-9618-1-information-representation".to_string(),
        r#"{"0_0":true,"0_1":true,"0_2":false}"#.to_string(),
    );
    values.insert(
        "se.notes.cardDone.IGCSE|0478|01-data".to_string(),
        r#"{"1_0":true}"#.to_string(),
    );
    values.insert(
        "se.notes.deck.A Level|9618|caie-9618-1-information-representation".to_string(),
        "3".into(),
    );
    values.insert(
        "se.notes.card.A Level|9709|P1-01-quadratics".to_string(),
        "0".into(),
    );
    values.insert(
        "se.notes.last".to_string(),
        "A Level|9618|caie-9618-1-information-representation".into(),
    );
    let snap = revision_snapshot(&values);
    assert_eq!(snap.topics.len(), 3);
    assert_eq!(
        snap.last_studied.as_deref(),
        Some("A Level|9618|caie-9618-1-information-representation")
    );
    let topic = snap
        .topics
        .iter()
        .find(|t| t.subject_code == "9618")
        .unwrap();
    assert_eq!(topic.cards_done, 2);
    assert_eq!(topic.title, "Information representation");
}

#[test]
fn revision_subject_matching_prefers_an_explicit_code() {
    assert_eq!(
        RevisionSubject::matching("0478 Computer Science: Paper 2")
            .unwrap()
            .code,
        "0478"
    );
    assert_eq!(
        RevisionSubject::matching("Maths 2026 revision")
            .unwrap()
            .code,
        "9709"
    );
    assert_eq!(
        RevisionSubject::matching("Geography fieldwork")
            .unwrap()
            .code,
        "9696"
    );
    assert_eq!(
        RevisionSubject::stage_named_in("A Level Maths"),
        Some("A Level")
    );
    assert_eq!(RevisionSubject::stage_named_in("IGCSE exam"), Some("IGCSE"));
    assert!(RevisionSubject::matching("English essay").is_none());
}

#[test]
fn topic_title_strips_markers_and_numbers() {
    assert_eq!(
        topic_title("caie-9618-1-information-representation", "9618"),
        "Information representation"
    );
    assert_eq!(topic_title("P1-01-quadratics", "9709"), "Quadratics");
    assert_eq!(topic_title("01-data", "0478"), "Data");
    // sql is not treated as a short marker.
    assert_eq!(topic_title("sql-joins", "9618"), "Sql joins");
}

#[test]
fn utf16_detection_matches_webkit_storage() {
    assert_eq!(text_from_blob(&[]), None);
    let utf16: Vec<u8> = "hi".encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
    assert_eq!(text_from_blob(&utf16).as_deref(), Some("hi"));
    assert_eq!(text_from_blob(b"hi").as_deref(), Some("hi"));
}
