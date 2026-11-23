//! `IslandCalendarView`/`IslandHelpers` pure schedule logic: week-start,
//! now/next, category grouping, progress, and due labels — over the shared
//! `CalendarEntry` with a naive-UTC calendar (London/GMT fixtures, like
//! `notedates`).

use crate::homework::CalendarEntry;
use crate::notedates::Moment;
use crate::school::is_support_session;
use crate::text::fold;

// MARK: - ScheduleCategory

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScheduleCategory {
    Test,
    Homework,
    Lesson,
    Breaks,
    Event,
}

impl ScheduleCategory {
    /// `allCases` order drives chip and section order.
    pub const ALL: [Self; 5] = [
        Self::Test,
        Self::Homework,
        Self::Lesson,
        Self::Breaks,
        Self::Event,
    ];

    pub fn title(self) -> &'static str {
        match self {
            Self::Test => "Tests",
            Self::Homework => "Homework",
            Self::Lesson => "Lessons",
            Self::Breaks => "Breaks",
            Self::Event => "Events",
        }
    }
}

/// "… [Grade 11 A Level Mathematics (Year 1)]" → (clean title, subject).
/// Mirrors `homeworkParts`.
pub fn homework_parts(title: &str) -> (String, Option<String>) {
    if !title.ends_with(']') {
        return (title.to_string(), None);
    }
    let Some(at) = title.rfind(" [") else {
        return (title.to_string(), None);
    };
    let name = title[..at].to_string();
    let mut subject = title[at + 2..title.len() - 1].to_string();
    for prefix in ["Grade 11 A Level ", "Grade 11 ", "A Level "] {
        if let Some(rest) = subject.strip_prefix(prefix) {
            subject = rest.to_string();
        }
    }
    (
        name,
        if subject.is_empty() {
            None
        } else {
            Some(subject)
        },
    )
}

pub fn homework_display_title(entry: &CalendarEntry) -> String {
    homework_parts(&entry.title).0
}

/// `homeworkSubject` — first word of the subject, for a chip.
pub fn homework_subject(entry: &CalendarEntry) -> Option<String> {
    homework_parts(&entry.title)
        .1
        .and_then(|s| s.split(' ').next().map(str::to_string))
}

/// `isHomeworkDeadline` — a Canvas deadline, not a timetabled session.
pub fn is_homework_deadline(entry: &CalendarEntry) -> bool {
    entry.category == "canvas-homework" && !is_support_session(&entry.title)
}

/// `isAssessment` — timetabled exams (`exams` category) or homework whose
/// title carries a test/exam/quiz/mock word.
pub fn is_assessment(entry: &CalendarEntry) -> bool {
    if entry.category == "exams" {
        return true;
    }
    let (title, _) = homework_parts(&entry.title);
    fold(&title).split(|c: char| !c.is_alphabetic()).any(|w| {
        matches!(
            w,
            "test" | "tests" | "exam" | "exams" | "quiz" | "mock" | "mocks"
        )
    })
}

/// `scheduleCategory`. `category` empty is the EventKit nil.
pub fn schedule_category(entry: &CalendarEntry) -> ScheduleCategory {
    if is_assessment(entry) {
        return ScheduleCategory::Test;
    }
    if is_homework_deadline(entry) {
        return ScheduleCategory::Homework;
    }
    match entry.category.as_str() {
        "sch-break" | "sch-lunch" | "sch-free" => ScheduleCategory::Breaks,
        "" => ScheduleCategory::Event,
        _ => ScheduleCategory::Lesson,
    }
}

// MARK: - Island schedule helpers

/// `islandSchedule(on:)` — everything on `day` except homework deadlines
/// (they live in the Homework tab) and Tutor Time registration.
pub fn island_schedule(entries: &[CalendarEntry], day: Moment) -> Vec<CalendarEntry> {
    events_on(entries, day)
        .into_iter()
        .filter(|e| e.category != "canvas-homework" && e.category != "sch-tutor-time")
        .collect()
}

/// `scheduleGroups(on:)` — categories in `allCases` order, empty dropped.
pub fn schedule_groups(
    entries: &[CalendarEntry],
    day: Moment,
) -> Vec<(ScheduleCategory, Vec<CalendarEntry>)> {
    let day: Vec<CalendarEntry> = events_on(entries, day)
        .into_iter()
        .filter(|e| e.category != "sch-tutor-time")
        .collect();
    ScheduleCategory::ALL
        .iter()
        .filter_map(|&cat| {
            let matching: Vec<CalendarEntry> = day
                .iter()
                .filter(|e| schedule_category(e) == cat)
                .cloned()
                .collect();
            (!matching.is_empty()).then_some((cat, matching))
        })
        .collect()
}

/// `nowAndNext(on:now:)` — only on `day == today`; timed, non-deadline,
/// non-all-day entries still ahead of `now`. Current = first sorted entry
/// already started; next = first not yet started.
pub fn now_and_next(
    entries: &[CalendarEntry],
    day: Moment,
    now: Moment,
) -> (Option<CalendarEntry>, Option<CalendarEntry>) {
    if !same_day(day, now) {
        return (None, None);
    }
    let mut timed: Vec<CalendarEntry> = events_on(entries, day)
        .into_iter()
        .filter(|e| {
            e.category != "sch-tutor-time"
                && !is_homework_deadline(e)
                && !e.is_all_day
                && e.end > now
        })
        .collect();
    timed.sort_by_key(|a| a.start);
    let current = timed.iter().find(|e| e.start <= now).cloned();
    let next = timed.iter().find(|e| e.start > now).cloned();
    (current, next)
}

/// `islandWeekStart(containing:)` — Monday of `date`'s week on a
/// Monday-first calendar (a Sunday-first locale would return the *next*
/// Monday and skip today).
pub fn island_week_start(date: Moment) -> Moment {
    let day = day_start(date);
    // Offset from Monday: weekday() is Mon=0..Sun=6 on OffsetDateTime already.
    let back = day.weekday().number_days_from_monday() as i64;
    day - time::Duration::days(back)
}

/// `progress(_:)` — `now`'s position through a timed event, clamped 0…1;
/// zero-length events report 0.
pub fn entry_progress(entry: &CalendarEntry, now: Moment) -> f64 {
    let total = (entry.end - entry.start).as_seconds_f64();
    if total <= 0.0 {
        return 0.0;
    }
    ((now - entry.start).as_seconds_f64() / total).clamp(0.0, 1.0)
}

/// `islandTimeLeft` — "<1m", "23m", "1h 5m", "2h" (minutes round up).
pub fn island_time_left(seconds: f64) -> String {
    let minutes = (seconds / 60.0).ceil() as i64;
    if minutes < 1 {
        return "<1m".to_string();
    }
    if minutes < 60 {
        return format!("{minutes}m");
    }
    let (hours, rest) = (minutes / 60, minutes % 60);
    if rest == 0 {
        format!("{hours}h")
    } else {
        format!("{hours}h {rest}m")
    }
}

/// `islandDueLabel` — "Today 9:00", "Tomorrow 9:00", "Wed 9:00". The time
/// renders like `islandShortTime` ("HH:mm" on the 24-hour test calendar).
pub fn island_due_label(
    date: Moment,
    now: Moment,
    short_time: impl Fn(Moment) -> String,
) -> String {
    let time = short_time(date);
    if same_day(date, now) {
        format!("Today {time}")
    } else if same_day(date, now + time::Duration::days(1)) {
        format!("Tomorrow {time}")
    } else {
        let weekday = match date.weekday().number_days_from_monday() {
            0 => "Mon",
            1 => "Tue",
            2 => "Wed",
            3 => "Thu",
            4 => "Fri",
            5 => "Sat",
            _ => "Sun",
        };
        format!("{weekday} {time}")
    }
}

// MARK: - day helpers (naive UTC, like notedates)

fn day_start(m: Moment) -> Moment {
    m.replace_time(time::Time::MIDNIGHT)
}

fn same_day(a: Moment, b: Moment) -> bool {
    a.date() == b.date()
}

/// `occurs(on:)` — one predicate for every kind: `start < nextDay &&
/// (end > startOfDay || start >= startOfDay)`. A zero-length deadline inside
/// the day still occurs on it; a midnight-ending event does not.
fn occurs_on(entry: &CalendarEntry, day: Moment) -> bool {
    let start_of_day = day_start(day);
    let next_day = start_of_day + time::Duration::days(1);
    entry.start < next_day && (entry.end > start_of_day || entry.start >= start_of_day)
}

/// `events(on:)` ordering — all-day entries first, then by start.
pub fn events_on(entries: &[CalendarEntry], day: Moment) -> Vec<CalendarEntry> {
    let mut out: Vec<CalendarEntry> = entries
        .iter()
        .filter(|e| occurs_on(e, day))
        .cloned()
        .collect();
    out.sort_by(|a, b| {
        b.is_all_day
            .cmp(&a.is_all_day)
            .then_with(|| a.start.cmp(&b.start))
    });
    out
}
