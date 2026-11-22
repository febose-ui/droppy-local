//! `IslandCalendarView` helpers, `AudioOutput.symbol`, `AwakeService` —
//! mirrors the schedule/audio/awake contracts from the island tests.

use droppy_core::agenda::*;
use droppy_core::audio::*;
use droppy_core::awake::AwakeService;
use droppy_core::homework::CalendarEntry;
use droppy_core::notedates::Moment;
use std::cell::RefCell;
use time::{Date, Month, Time};

fn dt(d: u8, h: u8, m: u8) -> Moment {
    Moment::new_utc(
        Date::from_calendar_date(2026, Month::November, d).unwrap(),
        Time::from_hms(h, m, 0).unwrap(),
    )
}

fn entry(id: &str, title: &str, start: Moment, end: Moment, category: &str) -> CalendarEntry {
    CalendarEntry {
        id: id.to_string(),
        title: title.to_string(),
        start,
        end,
        is_all_day: false,
        calendar_name: String::new(),
        color_hex: None,
        location: None,
        category: category.to_string(),
        link: None,
    }
}

#[test]
fn week_start_is_monday_first() {
    // A Sunday inside the week must return the *preceding* Monday — the
    // Sunday-first-locale bug this helper exists to fix.
    assert_eq!(island_week_start(dt(22, 10, 00)), dt(16, 0, 00));
    assert_eq!(island_week_start(dt(16, 9, 00)), dt(16, 0, 00));
    assert_eq!(island_week_start(dt(18, 23, 59)), dt(16, 0, 00));
    // Week boundary: Monday 00:00 starts a new week.
    assert_eq!(island_week_start(dt(23, 0, 00)), dt(23, 0, 00));
}

#[test]
fn schedule_filters_and_groups_like_swift() {
    let day = dt(16, 8, 00);
    let at = |h: u8, m: u8| day + time::Duration::minutes(h as i64 * 60 + m as i64);
    let lesson = entry("l1", "Maths", at(9, 0), at(10, 0), "sch-maths");
    let tutor = entry("t", "Tutor Time", at(8, 30), at(8, 50), "sch-tutor-time");
    let homework = entry(
        "h",
        "Home Learning Geog [Grade 11 A Level Geography]",
        at(15, 30),
        at(15, 30),
        "canvas-homework",
    );
    let lunch = entry("b", "Lunch", at(12, 0), at(13, 0), "sch-lunch");
    let exam = entry("e", "Mock History", at(11, 0), at(12, 30), "exams");
    let support = entry(
        "s",
        "A Level support lesson",
        at(15, 0),
        at(16, 0),
        "canvas-homework",
    );
    let entries = vec![
        lesson.clone(),
        tutor,
        homework.clone(),
        lunch,
        exam.clone(),
        support.clone(),
    ];

    // island_schedule drops canvas-homework AND tutor-time; support sessions
    // (also canvas-homework) go with them.
    let shown = island_schedule(&entries, day);
    assert_eq!(
        shown.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(),
        ["l1", "e", "b"]
    ); // events(on:) sorts by start

    // Groups appear in allCases order with empties dropped; homework included.
    let groups = schedule_groups(&entries, day);
    let names: Vec<_> = groups.iter().map(|(c, _)| c.title()).collect();
    assert_eq!(names, ["Tests", "Homework", "Lessons", "Breaks"]);
    // The support lesson is a lesson, not homework.
    assert_eq!(schedule_category(&support), ScheduleCategory::Lesson);
    assert_eq!(schedule_category(&homework), ScheduleCategory::Homework);
    assert_eq!(schedule_category(&exam), ScheduleCategory::Test);
    assert_eq!(homework_subject(&homework).as_deref(), Some("Geography"));
    assert_eq!(homework_display_title(&homework), "Home Learning Geog");
}

#[test]
fn now_and_next_only_on_today() {
    let day = dt(16, 8, 00);
    let at = |h: u8, m: u8| day + time::Duration::minutes(h as i64 * 60 + m as i64);
    let nine = entry("nine", "Nine", at(9, 0), at(10, 0), "x");
    let ten = entry("ten", "Ten", at(10, 0), at(11, 0), "x");
    let allday = CalendarEntry {
        is_all_day: true,
        ..entry("ad", "Trip", at(0, 0), at(23, 59), "x")
    };
    let entries = vec![nine.clone(), ten.clone(), allday];

    // Different day → (nil, nil).
    let (c, n) = now_and_next(&entries, dt(17, 8, 00), at(9, 30));
    assert!(c.is_none() && n.is_none());

    // At 9:30: nine is current, ten next; all-day never counts.
    let (c, n) = now_and_next(&entries, day, at(9, 30));
    assert_eq!(c.unwrap().id, "nine");
    assert_eq!(n.unwrap().id, "ten");
    // At 10:30 nine has ended: current=ten, next=none.
    let (c, n) = now_and_next(&entries, day, at(10, 30));
    assert_eq!(c.unwrap().id, "ten");
    assert!(n.is_none());
    // Before first lesson: nothing current, nine is next.
    let (c, n) = now_and_next(&entries, day, at(8, 15));
    assert!(c.is_none());
    assert_eq!(n.unwrap().id, "nine");
}

#[test]
fn progress_and_time_labels() {
    let day = dt(16, 8, 00);
    let lesson = entry(
        "l",
        "L",
        day + time::Duration::minutes(60),
        day + time::Duration::minutes(120),
        "x",
    );
    assert_eq!(
        entry_progress(&lesson, day + time::Duration::minutes(90)),
        0.5
    );
    assert_eq!(
        entry_progress(&lesson, day + time::Duration::minutes(50)),
        0.0
    );
    assert_eq!(
        entry_progress(&lesson, day + time::Duration::minutes(200)),
        1.0
    );
    let zero = entry("z", "Z", day, day, "x");
    assert_eq!(entry_progress(&zero, day), 0.0);

    assert_eq!(island_time_left(30.0), "1m"); // 30s rounds up to a full minute
    assert_eq!(island_time_left(1380.0), "23m");
    assert_eq!(island_time_left(3900.0), "1h 5m");
    assert_eq!(island_time_left(7200.0), "2h");
    assert_eq!(island_time_left(59.9), "1m");
    assert_eq!(island_time_left(0.0), "<1m");

    let due = dt(16, 9, 0);
    let fmt = |m: Moment| format!("{:02}:{:02}", m.hour(), m.minute());
    assert_eq!(island_due_label(due, day, fmt), "Today 09:00");
    assert_eq!(
        island_due_label(due, day - time::Duration::days(1), fmt),
        "Tomorrow 09:00"
    );
    assert_eq!(island_due_label(due, dt(13, 9, 0), fmt), "Mon 09:00");
}

#[test]
fn audio_symbol_name_then_transport() {
    assert_eq!(device_symbol("AirPods Max", 0), "airpodsmax");
    assert_eq!(
        device_symbol("airpods pro 2", TRANSPORT_BUILT_IN),
        "airpodspro"
    );
    assert_eq!(device_symbol("My AirPods", TRANSPORT_HDMI), "airpods"); // name wins over transport
    assert_eq!(
        device_symbol("HomePod mini", TRANSPORT_BUILT_IN),
        "homepod.fill"
    );
    assert_eq!(
        device_symbol("Bose Headphones", TRANSPORT_AIRPLAY),
        "headphones"
    );
    assert_eq!(
        device_symbol("MacBook Air Speakers", TRANSPORT_BUILT_IN),
        "laptopcomputer"
    );
    assert_eq!(
        device_symbol("iMac Speakers", TRANSPORT_BUILT_IN),
        "desktopcomputer"
    );
    assert_eq!(
        device_symbol("Sony XM5", TRANSPORT_BLUETOOTH_LE),
        "headphones"
    );
    assert_eq!(
        device_symbol("Living Room", TRANSPORT_AIRPLAY),
        "airplayaudio"
    );
    assert_eq!(
        device_symbol("LG UltraFine", TRANSPORT_DISPLAY_PORT),
        "display"
    );
    assert_eq!(device_symbol("USB DAC", 0), "hifispeaker.fill");
}

#[test]
fn awake_service_is_idempotent_and_balanced() {
    let created = RefCell::new(0i32);
    let released = RefCell::new(Vec::new());
    let create = |_: &str| {
        *created.borrow_mut() += 1;
        42
    };
    let release = |id: u32| released.borrow_mut().push(id);

    let mut svc = AwakeService::new();
    assert!(!svc.is_active());
    svc.set_active(true, create, release);
    assert!(svc.is_active());
    assert_eq!(*created.borrow(), 1);
    // Guarded: second activate is a no-op — assertions never stack.
    svc.set_active(true, create, release);
    assert_eq!(*created.borrow(), 1);
    svc.set_active(false, create, release);
    assert!(!svc.is_active());
    assert_eq!(*released.borrow(), vec![42]);
    // Deactivate while inactive: no-op.
    svc.set_active(false, create, release);
    assert_eq!(released.borrow().len(), 1);
    // Failure leaves the service inactive with no stale id.
    let mut svc = AwakeService::new();
    svc.set_active(true, |_| 0, |_| {});
    assert!(!svc.is_active());
}
