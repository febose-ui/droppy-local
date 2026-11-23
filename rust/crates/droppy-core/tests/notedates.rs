//! `NoteDateParser` / `NoteDue` / `NoteReminders` fixtures against a fixed
//! Wednesday 11 Nov 2026, 14:30 London — GMT winter, so naive UTC is exact.
//! Mirrors `NoteDateTests` in `NotesTests.swift`.

use droppy_core::notedates::*;
use time::Duration;

fn now() -> Moment {
    at(2026, 11, 11, 14, 30).unwrap()
}
fn cal() -> Cal {
    Cal { first_weekday: 2 }
} // en_GB Monday-start

fn note(text: &str, due: Option<Moment>, time: bool) -> Note {
    Note {
        id: text.to_string(),
        text: text.to_string(),
        due_at: due,
        due_has_time: time,
        ..Default::default()
    }
}

#[test]
fn the_phrases_from_the_brief() {
    let mum = parse("call mum tomorrow 5pm", now(), &cal()).unwrap();
    assert_eq!(mum.title, "call mum");
    assert_eq!(mum.due_at, at(2026, 11, 12, 17, 0).unwrap());
    assert!(mum.has_time);
    assert_eq!(mum.phrase, "tomorrow 5pm");

    let fri = parse("hand in essay fri", now(), &cal()).unwrap();
    assert_eq!(fri.title, "hand in essay");
    assert_eq!(fri.due_at, at(2026, 11, 13, 0, 0).unwrap());
    assert!(!fri.has_time);

    let soon = parse("check the oven in 2h", now(), &cal()).unwrap();
    assert_eq!(soon.title, "check the oven");
    assert_eq!(soon.due_at, now() + Duration::hours(2));

    let monday = parse("next monday book flights", now(), &cal()).unwrap();
    assert_eq!(monday.title, "book flights");
    assert_eq!(monday.due_at, at(2026, 11, 16, 0, 0).unwrap());
    assert_eq!(
        parse("next friday x", now(), &cal()).unwrap().due_at,
        at(2026, 11, 20, 0, 0).unwrap(),
        "next week's Friday, not this one"
    );
}

#[test]
fn more_shapes() {
    assert_eq!(
        parse("pay rent by 20 nov", now(), &cal()).unwrap().title,
        "pay rent"
    );
    assert_eq!(
        parse("pay rent by 20 nov", now(), &cal()).unwrap().due_at,
        at(2026, 11, 20, 0, 0).unwrap()
    );
    assert_eq!(
        parse("dentist jan 3rd at 9:15", now(), &cal())
            .unwrap()
            .due_at,
        at(2027, 1, 3, 9, 15).unwrap(),
        "a passed month means next year"
    );
    assert_eq!(
        parse("film tonight", now(), &cal()).unwrap().due_at,
        at(2026, 11, 11, 20, 0).unwrap()
    );
    assert_eq!(
        parse("film tonight 8:30", now(), &cal()).unwrap().due_at,
        at(2026, 11, 11, 20, 30).unwrap(),
        "a bare time inherits the evening"
    );
    assert_eq!(
        parse("call at 11 tonight", now(), &cal()).unwrap().due_at,
        at(2026, 11, 11, 23, 0).unwrap(),
        "at 11 tonight is 23:00"
    );
    assert_eq!(
        parse("tonight 8pm", now(), &cal()).unwrap().due_at,
        at(2026, 11, 11, 20, 0).unwrap()
    );
    assert_eq!(
        parse("lunch with sam at noon", now(), &cal())
            .unwrap()
            .due_at,
        at(2026, 11, 12, 12, 0).unwrap(),
        "a time already gone today means tomorrow"
    );
    assert_eq!(
        parse("standup at 9", now(), &cal()).unwrap().due_at,
        at(2026, 11, 12, 9, 0).unwrap()
    );
    assert_eq!(
        parse("call at 5", now(), &cal()).unwrap().due_at,
        at(2026, 11, 11, 17, 0).unwrap()
    );
    assert_eq!(
        parse("deploy 17:45", now(), &cal()).unwrap().due_at,
        at(2026, 11, 11, 17, 45).unwrap()
    );
    assert_eq!(
        parse("wed 9am retro", now(), &cal()).unwrap().due_at,
        at(2026, 11, 18, 9, 0).unwrap(),
        "today's weekday with a passed time is next week"
    );
    assert_eq!(
        parse("wed 4pm retro", now(), &cal()).unwrap().due_at,
        at(2026, 11, 11, 16, 0).unwrap()
    );
    assert_eq!(
        parse("plan next week", now(), &cal()).unwrap().due_at,
        at(2026, 11, 16, 0, 0).unwrap()
    );
    assert_eq!(
        parse("water plants in 3 days", now(), &cal())
            .unwrap()
            .due_at,
        at(2026, 11, 14, 0, 0).unwrap()
    );
    assert_eq!(
        parse("Ship it, on Saturday", now(), &cal()).unwrap().title,
        "Ship it"
    );
}

#[test]
fn ordinary_words_stay_words() {
    assert!(parse("I sat the exam", now(), &cal()).is_none());
    assert!(parse("look at the sun rise", now(), &cal()).is_none());
    assert!(parse("Fried rice recipe", now(), &cal()).is_none());
    assert!(parse("Read chapter 12", now(), &cal()).is_none());
    assert!(parse("buy 2 apples", now(), &cal()).is_none());
    assert!(parse("picnic sat", now(), &cal()).is_some());
}

#[test]
fn labels_and_order() {
    let overdue = note("late", at(2026, 11, 10, 9, 0), true);
    let today = note("today", at(2026, 11, 11, 17, 0), true);
    let tomorrow = note("tomorrow", at(2026, 11, 12, 0, 0), false);
    let friday = note("friday", at(2026, 11, 13, 9, 30), true);
    let later = note("later", at(2026, 11, 30, 0, 0), false);
    assert_eq!(label(&overdue, now()), Some("Overdue".to_string()));
    assert_eq!(label(&today, now()), Some("Today 17:00".to_string()));
    assert_eq!(label(&tomorrow, now()), Some("Tomorrow".to_string()));
    assert_eq!(label(&friday, now()), Some("Fri 09:30".to_string()));
    assert_eq!(label(&later, now()), Some("30 Nov".to_string()));
    let day_only_today = note("x", at(2026, 11, 11, 0, 0), false);
    assert!(
        !is_overdue(&day_only_today, now()),
        "a day-only note due today isn't late yet"
    );

    let mut starred = note("starred", None, true);
    starred.is_important = true;
    starred.sort_index = 5.0;
    let mut first = note("first", None, true);
    first.sort_index = 1.0;
    let mut second = note("second", None, true);
    second.sort_index = 2.0;
    let mut done = note("done", None, true);
    done.is_completed = true;
    let order = ordered(&[
        second.clone(),
        later,
        starred,
        today,
        done,
        first,
        overdue,
        friday,
        tomorrow,
    ]);
    let texts: Vec<&str> = order.0.iter().map(|n| n.text.as_str()).collect();
    assert_eq!(
        texts,
        ["late", "today", "tomorrow", "friday", "later", "starred", "first", "second"]
    );
    assert_eq!(order.1.len(), 1);
    assert_eq!(ago(now() - Duration::seconds(7300), now()), "2h ago");
}

#[test]
fn reminders_plan_only_ahead_and_fire_once() {
    let soon = note("soon", Some(now() + Duration::seconds(600)), true);
    let day_only = note("day", at(2026, 11, 12, 0, 0), false);
    let mut done = note("done", Some(now() + Duration::seconds(900)), true);
    done.is_completed = true;
    let past = note("past", Some(now() - Duration::seconds(120)), true);
    let ancient = note("ancient", Some(now() - Duration::hours(3)), true);
    let mut handled = note("handled", Some(now() - Duration::seconds(60)), true);
    handled.reminded_for = handled.due_at;

    let plan = reminder_plan(
        &[
            soon.clone(),
            day_only.clone(),
            done.clone(),
            past.clone(),
            ancient.clone(),
            handled.clone(),
        ],
        now(),
    );
    assert_eq!(plan.len(), 2);
    assert_eq!(plan[0].0, reminder_identifier("soon"));
    assert_eq!(plan[0].1, soon.due_at.unwrap());
    // A day-only note reminds at 9:00 that day.
    assert_eq!(plan[1].1, at(2026, 11, 12, 9, 0).unwrap());

    let pool = vec![soon, past.clone(), ancient, handled, done];
    let due = reminders_due(&pool, now());
    let texts: Vec<&str> = due.iter().map(|(n, _)| n.text.as_str()).collect();
    assert_eq!(texts, ["past", "ancient"]);
    let pulses: Vec<bool> = due.iter().map(|(_, p)| *p).collect();
    assert_eq!(
        pulses,
        [true, false],
        "a reminder missed by hours doesn't flash"
    );

    let mut snoozed = past.clone();
    snoozed.reminded_for = past.due_at;
    snoozed.remind_at = Some(Snooze::FifteenMinutes.date(now()));
    assert_eq!(
        reminder_plan(&[snoozed], now())[0].1,
        now() + Duration::seconds(900)
    );
    assert_eq!(
        Snooze::Tomorrow.date(now()),
        at(2026, 11, 12, 9, 0).unwrap()
    );
    assert_eq!(Snooze::OneHour.date(now()), now() + Duration::hours(1));
}

#[test]
fn schedule_shows_notes_due_that_day_and_overdue_on_today() {
    let overdue = note("late", at(2026, 11, 9, 0, 0), true);
    let today = note("today", at(2026, 11, 11, 17, 0), true);
    let friday = note("friday", at(2026, 11, 13, 0, 0), false);
    let mut finished = note("finished", at(2026, 11, 11, 9, 0), true);
    finished.is_completed = true;
    let undated = note("undated", None, true);
    let all = vec![friday, finished, today, overdue, undated];
    let on_today = notes_due(&all, now(), now());
    let texts: Vec<&str> = on_today.iter().map(|n| n.text.as_str()).collect();
    assert_eq!(texts, ["late", "today"]);
    let fri = at(2026, 11, 13, 0, 0).unwrap();
    let on_fri = notes_due(&all, fri, now());
    let texts: Vec<&str> = on_fri.iter().map(|n| n.text.as_str()).collect();
    assert_eq!(texts, ["friday"]);
}

#[test]
fn focus_is_read_from_the_store() {
    let home = "/tmp/focus-home";
    let none = |_: &str| None;
    assert!(!is_focus_active(&none, home));
    let empty = |_: &str| Some(r#"{"data":[{"storeAssertionRecords":[]}]}"#.as_bytes().to_vec());
    assert!(!is_focus_active(&empty, home));
    let active = |_: &str| {
        Some(
            r#"{"data":[{"storeAssertionRecords":[{"assertionUUID":"x"}]}]}"#
                .as_bytes()
                .to_vec(),
        )
    };
    assert!(is_focus_active(&active, home));
}

#[test]
fn header_counts_done_this_calendar_week() {
    let c = cal();
    // Wednesday 11 Nov 2026 12:00.
    let w = at(2026, 11, 11, 12, 0).unwrap();
    let monday = at(2026, 11, 9, 8, 0).unwrap();
    let last_sunday = at(2026, 11, 8, 22, 0).unwrap();
    assert_eq!(header_tag(&[], w, &c), "Empty");
    let open = note("Open", None, true);
    assert_eq!(header_tag(std::slice::from_ref(&open), w, &c), "1 to do");

    let mut done_monday = note("A", None, true);
    done_monday.is_completed = true;
    done_monday.completed_at = Some(monday);
    let mut done_last = note("B", None, true);
    done_last.is_completed = true;
    done_last.completed_at = Some(last_sunday);
    let mut done_undated = note("C", None, true);
    done_undated.is_completed = true;
    done_undated.completed_at = None;
    assert_eq!(
        done_this_week(
            &[
                done_monday.clone(),
                done_last.clone(),
                done_undated,
                open.clone()
            ],
            w,
            &c
        ),
        1
    );
    assert_eq!(
        header_tag(&[open, done_monday.clone(), done_last.clone()], w, &c),
        "1 to do · 1 done this week"
    );
    assert_eq!(
        header_tag(&[done_monday], w, &c),
        "All done · 1 done this week"
    );
    assert_eq!(
        header_tag(&[done_last], w, &c),
        "All done",
        "last week's work doesn't count"
    );

    assert_eq!(ago(w - Duration::seconds(30), w), "just now");
    assert_eq!(ago(w - Duration::seconds(7_200), w), "2h ago");
    assert_eq!(ago(w - Duration::days(3), w), "3d ago");
}

#[test]
fn note_text_tags_title_and_search() {
    assert_eq!(
        note_tags("Fix the #bug in #UI and #bug again"),
        ["bug", "ui"]
    );
    assert_eq!(display_title("Buy milk #groceries #food"), "Buy milk");
    let mut n = note("Résume draft", None, true);
    n.body = "send to Alice".to_string();
    assert!(note_matches(&n, "resume alice")); // case + accent folded
    assert!(note_matches(&n, "draft"));
    assert!(!note_matches(&n, "bob"));
    let mut tagged = note("Plain", None, true);
    tagged.tags = vec!["tax".to_string()];
    assert!(note_matches(&tagged, "#tax")); // tags searched with the #
}
