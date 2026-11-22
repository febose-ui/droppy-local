//! `HomeworkBoard` — the Homework page's rules: buckets, sorting, the
//! "due this week" count, tonight/due-soon treatment and quick-add parsing.

use crate::notedates::{days_between, set_hms, start_of_day, weekday, Moment};
use time::Duration;

/// A task the user typed into the Homework page — local only.
#[derive(Clone, Debug, PartialEq)]
pub struct LocalTask {
    pub id: String,
    pub title: String,
    pub subject: Option<String>,
    pub due: Moment,
}

/// A deadline as the page sees it (Canvas or local) — the fields the rules use.
#[derive(Clone, Debug, PartialEq)]
pub struct CalendarEntry {
    pub id: String,
    pub title: String,
    pub start: Moment,
    pub end: Moment,
    pub is_all_day: bool,
    pub calendar_name: String,
    pub color_hex: Option<String>,
    pub location: Option<String>,
    pub category: String,
    pub link: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HomeworkBucket {
    Overdue,
    Today,
    Tomorrow,
    ThisWeek,
    Later,
}

impl HomeworkBucket {
    pub const ALL: [Self; 5] = [
        Self::Overdue,
        Self::Today,
        Self::Tomorrow,
        Self::ThisWeek,
        Self::Later,
    ];
    pub fn title(self) -> &'static str {
        match self {
            Self::Overdue => "Overdue",
            Self::Today => "Today",
            Self::Tomorrow => "Tomorrow",
            Self::ThisWeek => "This week",
            Self::Later => "Later",
        }
    }
}

pub const LOCAL_PREFIX: &str = "local-";

/// A local task shaped like a Canvas deadline, so the page, the done
/// tick-offs and the day list treat both the same way.
pub fn entry_for(task: &LocalTask) -> CalendarEntry {
    let title = task
        .subject
        .as_ref()
        .map(|s| format!("{} [{}]", task.title, s))
        .unwrap_or_else(|| task.title.clone());
    CalendarEntry {
        id: format!("{LOCAL_PREFIX}{}", task.id),
        title,
        start: task.due,
        end: task.due,
        is_all_day: false,
        calendar_name: "Droppy".to_string(),
        color_hex: task.subject.as_deref().map(color_for_subject),
        location: None,
        category: "canvas-homework".to_string(),
        link: None,
    }
}

pub fn is_local(entry: &CalendarEntry) -> bool {
    entry.id.starts_with(LOCAL_PREFIX)
}

/// Anything due before now is overdue, even earlier today.
pub fn bucket(due: Moment, now: Moment) -> HomeworkBucket {
    if due < now {
        return HomeworkBucket::Overdue;
    }
    match days_between(now, due) {
        i64::MIN..=0 => HomeworkBucket::Today,
        1 => HomeworkBucket::Tomorrow,
        2..=6 => HomeworkBucket::ThisWeek,
        _ => HomeworkBucket::Later,
    }
}

/// Soonest first; ties keep a stable order by title.
pub fn sorted(items: &[CalendarEntry]) -> Vec<CalendarEntry> {
    let mut out = items.to_vec();
    out.sort_by(|a, b| {
        if a.start != b.start {
            a.start.cmp(&b.start)
        } else {
            a.title.cmp(&b.title)
        }
    });
    out
}

/// Non-empty buckets in `HomeworkBucket` order.
pub fn groups(pending: &[CalendarEntry], now: Moment) -> Vec<(HomeworkBucket, Vec<CalendarEntry>)> {
    let ordered = sorted(pending);
    HomeworkBucket::ALL
        .iter()
        .filter_map(|&b| {
            let items: Vec<CalendarEntry> = ordered
                .iter()
                .filter(|e| bucket(e.start, now) == b)
                .cloned()
                .collect();
            (!items.is_empty()).then_some((b, items))
        })
        .collect()
}

/// Pending work due in the next seven days, overdue included.
pub fn due_this_week(pending: &[CalendarEntry], now: Moment) -> usize {
    pending
        .iter()
        .filter(|e| bucket(e.start, now) != HomeworkBucket::Later)
        .count()
}

pub fn overdue_count(pending: &[CalendarEntry], now: Moment) -> usize {
    pending.iter().filter(|e| e.start < now).count()
}

/// Pending work still to come before the end of tomorrow — overdue left out.
pub fn due_soon_count(pending: &[CalendarEntry], now: Moment) -> usize {
    let end = start_of_day(now) + Duration::days(2);
    pending
        .iter()
        .filter(|e| e.start >= now && e.start < end)
        .count()
}

/// The evening's workload: overdue or due before midnight tonight —
/// the bound is the *start of tomorrow*.
pub fn tonight(pending: &[CalendarEntry], now: Moment) -> Vec<CalendarEntry> {
    let start_of_tomorrow = start_of_day(now) + Duration::days(1);
    sorted(
        &pending
            .iter()
            .filter(|e| e.start < start_of_tomorrow)
            .cloned()
            .collect::<Vec<_>>(),
    )
}

/// Off keeps the full pending list, on narrows to the tonight set.
pub fn visible_pending(
    pending: &[CalendarEntry],
    tonight_only: bool,
    now: Moment,
) -> Vec<CalendarEntry> {
    if tonight_only {
        tonight(pending, now)
    } else {
        pending.to_vec()
    }
}

/// A deadline in the next 24 hours that isn't yet overdue.
pub fn is_due_soon(due: Moment, now: Moment) -> bool {
    let interval = (due - now).whole_seconds();
    (0..=24 * 3600).contains(&interval)
}

// MARK: - Quick add

const WEEKDAY_NAMES: [&[&str]; 7] = [
    &["sun", "sunday"],
    &["mon", "monday"],
    &["tue", "tues", "tuesday"],
    &["wed", "weds", "wednesday"],
    &["thu", "thur", "thurs", "thursday"],
    &["fri", "friday"],
    &["sat", "saturday"],
];

fn offset_for(word: &str, today_weekday: i64) -> Option<i64> {
    match word {
        "today" | "tonight" => return Some(0),
        "tomorrow" | "tmrw" | "tmr" => return Some(1),
        _ => {}
    }
    let index = WEEKDAY_NAMES
        .iter()
        .position(|names| names.contains(&word))? as i64;
    // Today's own weekday means today, not a week away.
    Some((index + 1 - today_weekday + 7) % 7)
}

/// "Essay plan fri #Geography" → ("Essay plan", "Geography", Friday 17:00).
/// A day word may sit anywhere; without one the task is due tomorrow.
/// Due times are 17:00, or 23:59 when 17:00 that day has already passed.
pub fn parse_quick_add(text: &str, now: Moment, new_id: impl Fn() -> String) -> Option<LocalTask> {
    let mut words: Vec<String> = Vec::new();
    let mut subject: Option<String> = None;
    let mut day_offset: Option<i64> = None;
    let today = start_of_day(now);
    let wd = weekday(now);

    for raw in text.split_whitespace() {
        let lower = raw.to_lowercase();
        if raw.starts_with('#') && raw.len() > 1 {
            subject = Some(raw[1..].replace('_', " "));
            continue;
        }
        if day_offset.is_none() {
            if let Some(offset) = offset_for(&lower, wd) {
                day_offset = Some(offset);
                continue;
            }
        }
        words.push(raw.to_string());
    }

    let title = words.join(" ").trim().to_string();
    if title.is_empty() {
        return None;
    }
    let day = today + Duration::days(day_offset.unwrap_or(1));
    let five = set_hms(day, 17, 0, 0);
    let late = set_hms(day, 23, 59, 0);
    Some(LocalTask {
        id: new_id(),
        title,
        subject,
        due: if five > now { five } else { late },
    })
}

// MARK: - Colour

/// One colour per subject, shared by Canvas deadlines and local tasks.
pub fn color_for_subject(subject: &str) -> String {
    let lower = subject.to_lowercase();
    let hex = if lower.contains("math") {
        "#8B5CF6"
    } else if lower.contains("computer") || lower == "cs" {
        "#0A84FF"
    } else if lower.contains("geog") {
        "#32D74B"
    } else if lower.contains("global") || lower.contains("perspectives") {
        "#FF9F0A"
    } else if lower.contains("physic") {
        "#64D2FF"
    } else if lower.contains("chem") {
        "#FF375F"
    } else if lower.contains("bio") {
        "#30D158"
    } else if lower.contains("english") || lower.contains("literature") {
        "#BF5AF2"
    } else if lower.contains("hist") {
        "#AC8E68"
    } else {
        "#FF9F0A"
    };
    hex.to_string()
}
