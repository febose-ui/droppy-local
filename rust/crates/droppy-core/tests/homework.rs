//! `HomeworkBoard` fixtures — mirroring `HomeworkTonightTests`,
//! `HomeworkScheduleTests` and `SchoolAuditTests` quick-add pins.
//! Wednesday 11 Nov 2026, 10:00 London (GMT winter → naive UTC exact).

use droppy_core::homework::*;
use droppy_core::notedates::{at, set_hms, start_of_day, Moment};
use time::Duration;

fn wednesday() -> Moment {
    at(2026, 11, 11, 10, 0).unwrap()
}

fn on(day_offset: i64, hour: u8, minute: u8) -> Moment {
    set_hms(
        start_of_day(wednesday()) + Duration::days(day_offset),
        hour,
        minute,
        0,
    )
}

fn hw(id: &str, due: Moment) -> CalendarEntry {
    CalendarEntry {
        id: id.to_string(),
        title: format!("{id} [Geography]"),
        start: due,
        end: due,
        is_all_day: false,
        calendar_name: "School".to_string(),
        color_hex: None,
        location: None,
        category: "canvas-homework".to_string(),
        link: None,
    }
}

#[test]
fn tonight_membership_at_midnight_2359_overdue_and_future() {
    let items = vec![
        hw("fri", on(2, 17, 0)),     // far future — out
        hw("late", on(0, 23, 59)),   // 23:59 today — in
        hw("after", on(1, 0, 1)),    // tomorrow 00:01 — out
        hw("old", on(-1, 17, 0)),    // overdue — in
        hw("midnight", on(1, 0, 0)), // start of tomorrow — out
        hw("now", wednesday()),      // due right now — in
        hw("morning", on(0, 9, 0)),  // overdue earlier today — in
    ];
    let tonight_set = tonight(&items, wednesday());
    let ids: Vec<&str> = tonight_set.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(ids, ["old", "morning", "now", "late"]);
}

#[test]
fn tonight_is_soonest_first_with_stable_title_ties() {
    let mut zebra = hw("zebra", on(0, 17, 0));
    zebra.title = "zebra".into();
    let mut early = hw("early", on(0, 12, 0));
    early.title = "early".into();
    let mut alpha = hw("alpha", on(0, 17, 0));
    alpha.title = "alpha".into();
    let tonight_set = tonight(&[zebra, early, alpha], wednesday());
    let ids: Vec<&str> = tonight_set.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(ids, ["early", "alpha", "zebra"]);
}

#[test]
fn visible_pending_follows_the_chip_selection() {
    let items = vec![
        hw("old", on(-1, 17, 0)),
        hw("today", on(0, 17, 0)),
        hw("fri", on(2, 17, 0)),
    ];
    let off = visible_pending(&items, false, wednesday());
    assert_eq!(off.len(), items.len());
    let on_chip = visible_pending(&items, true, wednesday());
    let ids: Vec<&str> = on_chip.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(ids, ["old", "today"]);
}

#[test]
fn due_soon_boundary_at_24_hours_and_overdue_exclusion() {
    assert!(is_due_soon(
        wednesday() + Duration::seconds(23 * 3600 + 59 * 60 + 59),
        wednesday()
    ));
    assert!(
        is_due_soon(wednesday() + Duration::hours(24), wednesday()),
        "exactly 24h counts"
    );
    assert!(!is_due_soon(
        wednesday() + Duration::seconds(24 * 3600 + 1),
        wednesday()
    ));
    assert!(
        is_due_soon(wednesday(), wednesday()),
        "due right now counts"
    );
    assert!(
        !is_due_soon(on(-1, 17, 0), wednesday()),
        "overdue keeps its red treatment"
    );
    assert!(
        !is_due_soon(on(2, 17, 0), wednesday()),
        "far-off work stays plain"
    );
}

#[test]
fn filter_leaves_pill_header_and_home_counts_unchanged() {
    let items = vec![
        hw("old", on(-1, 17, 0)),
        hw("early", on(0, 8, 0)),
        hw("late", on(0, 17, 0)),
        hw("tmr", on(1, 23, 59)),
        hw("fri", on(2, 17, 0)),
        hw("far", on(9, 17, 0)),
    ];
    assert_eq!(overdue_count(&items, wednesday()), 2);
    assert_eq!(due_soon_count(&items, wednesday()), 2);
    assert_eq!(due_this_week(&items, wednesday()), 5);
    let home_overdue = groups(&items, wednesday())
        .iter()
        .find(|(b, _)| *b == HomeworkBucket::Overdue)
        .map(|(_, i)| i.len())
        .unwrap_or(0);
    assert_eq!(home_overdue, 2);
    // Toggling the filter never touches the arrays those counts read.
    let _ = visible_pending(&items, true, wednesday());
    assert_eq!(overdue_count(&items, wednesday()), 2);
    assert_eq!(due_this_week(&items, wednesday()), 5);
}

#[test]
fn quick_add_reads_day_word_and_subject_tag() {
    let seq = std::cell::Cell::new(0u32);
    let id = || {
        seq.set(seq.get() + 1);
        format!("id-{}", seq.get())
    };
    let fri = parse_quick_add("Essay plan fri #Geography", wednesday(), id).unwrap();
    assert_eq!(fri.title, "Essay plan");
    assert_eq!(fri.subject.as_deref(), Some("Geography"));
    assert_eq!(fri.due, on(2, 17, 0));

    let plain = parse_quick_add("Read chapter 4", wednesday(), id).unwrap();
    assert_eq!(plain.due, on(1, 17, 0), "no day word means tomorrow");
    assert!(plain.subject.is_none());

    // Today's own weekday is today, not next week.
    let wed = parse_quick_add("Quiz prep Wednesday", wednesday(), id).unwrap();
    assert_eq!(wed.due, on(0, 17, 0));

    // Past 17:00 the task is due at 23:59 instead of already overdue.
    let evening = on(0, 19, 0);
    let tonight = parse_quick_add("tonight Past_paper #Computer_Science", evening, id).unwrap();
    assert_eq!(tonight.due, on(0, 23, 59));
    assert_eq!(tonight.subject.as_deref(), Some("Computer Science"));

    assert!(
        parse_quick_add("  tomorrow #Maths ", wednesday(), id).is_none(),
        "no title"
    );
}

#[test]
fn quick_add_keeps_a_second_day_word_and_uses_tonight_fallback() {
    let seq = std::cell::Cell::new(0u32);
    let id = || {
        seq.set(seq.get() + 1);
        format!("id-{}", seq.get())
    };
    let two = parse_quick_add("Read notes tomorrow fri #Geography", wednesday(), id).unwrap();
    assert_eq!(
        two.title, "Read notes fri",
        "first day word wins; second stays"
    );
    assert_eq!(two.due, on(1, 17, 0));
    let tonight = parse_quick_add("Past paper tonight", on(0, 19, 0), id).unwrap();
    assert_eq!(tonight.due, on(0, 23, 59));
}

#[test]
fn subject_colours_dont_cross_match() {
    assert_eq!(color_for_subject("Physics"), "#64D2FF");
    assert_eq!(color_for_subject("Computer Science"), "#0A84FF");
    assert_eq!(color_for_subject("Politics"), "#FF9F0A");
}

#[test]
fn local_task_shapes_like_a_canvas_deadline() {
    let task = LocalTask {
        id: "abc".to_string(),
        title: "Essay".into(),
        subject: Some("Geography".into()),
        due: on(2, 17, 0),
    };
    let e = entry_for(&task);
    assert_eq!(e.id, "local-abc");
    assert_eq!(e.title, "Essay [Geography]");
    assert_eq!(e.color_hex.as_deref(), Some("#32D74B"));
    assert!(is_local(&e));
}
