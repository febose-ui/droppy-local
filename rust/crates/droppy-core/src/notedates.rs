//! `NoteDateParser`, `NoteDue`, `NoteSnooze`, the `NoteReminders` pure rules
//! and `NoteText` — the natural-language date core of the Notes page.
//!
//! Calendar seam: `Moment` is a naive Gregorian `OffsetDateTime` in the
//! user's zone. The Swift suite fixes Europe/London, where every pinned
//! date sits in GMT winter — naive-UTC math is bit-identical there. A real
//! zone database stays an app-side concern for the DST edges.

use fancy_regex::Regex;
use std::sync::LazyLock;
use time::{Date, Duration, Month, OffsetDateTime, PrimitiveDateTime, Time};

pub type Moment = OffsetDateTime;

/// Construct a moment at `y-mo-d h:mi` local; None when the date can't exist.
pub fn at(y: i32, mo: u8, d: u8, h: u8, mi: u8) -> Option<Moment> {
    let date = Date::from_calendar_date(y, Month::try_from(mo).ok()?, d).ok()?;
    Some(PrimitiveDateTime::new(date, Time::from_hms(h, mi, 0).ok()?).assume_utc())
}

/// Locale week start (1 = Sunday … 7 = Saturday); en_GB tests use Monday = 2.
#[derive(Clone, Copy)]
pub struct Cal {
    pub first_weekday: u8,
}

impl Default for Cal {
    fn default() -> Self {
        Self { first_weekday: 1 }
    }
}

pub fn start_of_day(d: Moment) -> Moment {
    d.replace_time(Time::MIDNIGHT)
}

pub fn weekday(d: Moment) -> i64 {
    // Swift weekday: 1 = Sunday … 7 = Saturday.
    i64::from(d.weekday().number_days_from_sunday()) + 1
}

pub fn set_hms(d: Moment, h: u8, m: u8, s: u8) -> Moment {
    d.replace_time(Time::from_hms(h, m, s).unwrap_or(Time::MIDNIGHT))
}

pub fn same_day(a: Moment, b: Moment) -> bool {
    a.date() == b.date()
}

pub fn days_between(a: Moment, b: Moment) -> i64 {
    (start_of_day(b) - start_of_day(a)).whole_days()
}

fn add_years(d: Moment, n: i32) -> Moment {
    // Feb 29 → clamps back to Feb 28 in the off year.
    for back in 0..3u8 {
        if let Some(next) = at(d.year() + n, d.month() as u8, d.day() - back, 0, 0) {
            return next.replace_time(d.time());
        }
    }
    d
}

impl Cal {
    /// `calendar.dateInterval(of: .weekOfYear, for:)` — [start, start+7d).
    pub fn week_interval(&self, now: Moment) -> Option<(Moment, Moment)> {
        let current = weekday(now) as u8;
        let back = (7 + current - self.first_weekday) % 7;
        let start = start_of_day(now) - Duration::days(i64::from(back));
        Some((start, start + Duration::days(7)))
    }
}

// MARK: - NoteDateParser

#[derive(Debug, PartialEq)]
pub struct DateMatch {
    /// The text without the phrase (and a dangling "at"/"on"/"by"/"due").
    pub title: String,
    pub due_at: Moment,
    /// False for a day with no time ("fri", "next week").
    pub has_time: bool,
    /// The words that were read as the date, as typed.
    pub phrase: String,
}

#[derive(Clone, Default)]
struct Piece {
    range: (usize, usize),
    day: Option<Moment>,
    hour: Option<i64>,
    minute: i64,
    exact: Option<Moment>,
    /// A bare hour with no am/pm, so an evening day word can supply the PM.
    bare_hour: bool,
    /// A bare weekday that's today: a gone time means next week's.
    rolls_weekly: bool,
}

const WEEKDAYS: [(&[&str], i64); 7] = [
    (&["sunday", "sun"], 1),
    (&["monday", "mon"], 2),
    (&["tuesday", "tues", "tue"], 3),
    (&["wednesday", "wed"], 4),
    (&["thursday", "thurs", "thur", "thu"], 5),
    (&["friday", "fri"], 6),
    (&["saturday", "sat"], 7),
];
const MONTHS: [&str; 12] = [
    "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec",
];

fn re(pattern: &str) -> Regex {
    Regex::new(&format!("(?i){pattern}")).unwrap()
}

/// Capture-group text, lowercased; None when the group didn't participate.
fn group(caps: &fancy_regex::Captures<'_>, index: usize) -> Option<String> {
    caps.get(index).map(|m| m.as_str().to_lowercase())
}

fn find_all<'t>(text: &'t str, regex: &Regex) -> Vec<fancy_regex::Captures<'t>> {
    let mut found = Vec::new();
    let mut iter = regex.captures_iter(text);
    while let Some(Ok(m)) = iter.next() {
        found.push(m)
    }
    found
}

/// Finds a due date in note text as it's typed. Verbatim from the Swift.
pub fn parse(text: &str, now: Moment, _cal: &Cal) -> Option<DateMatch> {
    let today = start_of_day(now);
    let mut days: Vec<Piece> = Vec::new();
    let mut times: Vec<Piece> = Vec::new();

    // "in 2h", "in 30 min", "in 3 days", "in a week"
    static IN_RE: LazyLock<Regex> = LazyLock::new(|| {
        re(r"\bin\s+(\d{1,3}|an?)\s*(m|mins?|minutes?|h|hrs?|hours?|d|days?|w|wks?|weeks?)\b")
    });
    for m in find_all(text, &IN_RE) {
        let full = m.get(0).unwrap();
        let amount: i64 = group(&m, 1)?.parse().unwrap_or(1);
        let unit = group(&m, 2).unwrap_or_default();
        if unit.starts_with('m') {
            times.push(Piece {
                range: (full.start(), full.end()),
                exact: Some(now + Duration::minutes(amount)),
                ..Default::default()
            });
        } else if unit.starts_with('h') {
            times.push(Piece {
                range: (full.start(), full.end()),
                exact: Some(now + Duration::hours(amount)),
                ..Default::default()
            });
        } else {
            let count = if unit.starts_with('w') {
                amount * 7
            } else {
                amount
            };
            days.push(Piece {
                range: (full.start(), full.end()),
                day: Some(today + Duration::days(count)),
                ..Default::default()
            });
        }
    }

    // today / tonight / tomorrow / next week
    static DAY_RE: LazyLock<Regex> =
        LazyLock::new(|| re(r"\b(today|tonight|tomorrow|tmrw|tmr|next\s+week)\b"));
    for m in find_all(text, &DAY_RE) {
        let full = m.get(0).unwrap();
        let word = group(&m, 1).unwrap_or_default();
        if word == "tonight" {
            days.push(Piece {
                range: (full.start(), full.end()),
                day: Some(today),
                hour: Some(20),
                ..Default::default()
            });
        } else if word.starts_with("next") {
            let wd = weekday(today);
            let to_monday = match (9 - wd) % 7 {
                0 => 7,
                n => n,
            };
            days.push(Piece {
                range: (full.start(), full.end()),
                day: Some(today + Duration::days(to_monday)),
                ..Default::default()
            });
        } else {
            let day = if word == "today" {
                today
            } else {
                today + Duration::days(1)
            };
            days.push(Piece {
                range: (full.start(), full.end()),
                day: Some(day),
                ..Default::default()
            });
        }
    }

    // (next) weekday, optional "on"; short forms that are ordinary words
    // ("sat","sun","wed") need not follow "the".
    let names = WEEKDAYS
        .iter()
        .flat_map(|w| w.0.iter().copied())
        .collect::<Vec<_>>()
        .join("|");
    static WD_TMPL: &str = r"(?<!\bthe\s)\b(?:on\s+)?(next\s+|this\s+)?(NAMES)\b";
    let wd_re = re(&WD_TMPL.replace("NAMES", &names));
    for m in find_all(text, &wd_re) {
        let full = m.get(0).unwrap();
        let Some(name) = group(&m, 2) else { continue };
        let Some(&(_, wd)) = WEEKDAYS.iter().find(|(ns, _)| ns.contains(&name.as_str())) else {
            continue;
        };
        let matched = full.as_str().to_lowercase();
        if ["sat", "sun", "wed"].contains(&name.as_str())
            && group(&m, 1).is_none()
            && !matched.starts_with("on")
        {
            // "I sat the exam": only counts at the end or before a time.
            let rest = text[full.end()..].trim_start().to_lowercase();
            let ok = rest.is_empty()
                || rest.chars().next().is_some_and(|c| c.is_ascii_digit())
                || rest.starts_with("at ")
                || rest.starts_with("noon");
            if !ok {
                continue;
            }
        }
        let current = weekday(today);
        let mut ahead = (wd - current + 7) % 7;
        if group(&m, 1).unwrap_or_default().starts_with("next") {
            // The Monday-started week after this one.
            let monday_offset = (current + 5) % 7;
            ahead = 7 - monday_offset + (wd + 5) % 7;
        }
        days.push(Piece {
            range: (full.start(), full.end()),
            day: Some(today + Duration::days(ahead)),
            rolls_weekly: ahead == 0,
            ..Default::default()
        });
    }

    // "20 nov", "nov 20", "20th of november"
    let month_pat = r"(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*";
    static D_M_TMPL: &str = r"\b(?:on\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?MONTH\b";
    static M_D_TMPL: &str = r"\b(?:on\s+)?MONTH\s+(\d{1,2})(?:st|nd|rd|th)?\b";
    let dm_re = re(&D_M_TMPL.replace("MONTH", month_pat));
    let md_re = re(&M_D_TMPL.replace("MONTH", month_pat));
    for m in find_all(text, &dm_re)
        .into_iter()
        .chain(find_all(text, &md_re))
    {
        let full = m.get(0).unwrap();
        let first = group(&m, 1).unwrap_or_default();
        let second = group(&m, 2).unwrap_or_default();
        let (day_text, month_text) = if first.parse::<i64>().is_ok() {
            (first, second)
        } else {
            (second, first)
        };
        let Ok(day_number) = day_text.parse::<u8>() else {
            continue;
        };
        let Some(month) = MONTHS.iter().position(|mo| month_text.starts_with(mo)) else {
            continue;
        };
        let Some(mut date) =
            at(today.year(), (month + 1) as u8, day_number, 0, 0).map(start_of_day)
        else {
            continue;
        };
        if date.day() != day_number {
            continue;
        }
        if date < today {
            date = start_of_day(add_years(date, 1))
        }
        days.push(Piece {
            range: (full.start(), full.end()),
            day: Some(date),
            ..Default::default()
        });
    }

    // "5pm", "5:30 pm"
    static AMPM_RE: LazyLock<Regex> =
        LazyLock::new(|| re(r"\b(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b"));
    for m in find_all(text, &AMPM_RE) {
        let full = m.get(0).unwrap();
        let Ok(mut hour) = group(&m, 1).unwrap_or_default().parse::<i64>() else {
            continue;
        };
        if !(1..=12).contains(&hour) {
            continue;
        }
        let minute: i64 = group(&m, 2).unwrap_or_default().parse().unwrap_or(0);
        if minute >= 60 {
            continue;
        }
        let ampm = group(&m, 3).unwrap_or_default();
        if ampm == "pm" && hour < 12 {
            hour += 12
        }
        if ampm == "am" && hour == 12 {
            hour = 0
        }
        times.push(Piece {
            range: (full.start(), full.end()),
            hour: Some(hour),
            minute,
            ..Default::default()
        });
    }

    // "17:00", "at 9", "noon", "midnight"
    static HM_RE: LazyLock<Regex> =
        LazyLock::new(|| re(r"\b(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)\b(?!\s*(?:am|pm))"));
    for m in find_all(text, &HM_RE) {
        let full = m.get(0).unwrap();
        let hour: i64 = group(&m, 1).unwrap_or_default().parse().unwrap_or(0);
        let minute: i64 = group(&m, 2).unwrap_or_default().parse().unwrap_or(0);
        times.push(Piece {
            range: (full.start(), full.end()),
            hour: Some(hour),
            minute,
            bare_hour: true,
            ..Default::default()
        });
    }
    static AT_RE: LazyLock<Regex> =
        LazyLock::new(|| re(r"\bat\s+(\d{1,2})\b(?!\s*(?::|am|pm|\d|%|st|nd|rd|th))"));
    for m in find_all(text, &AT_RE) {
        let full = m.get(0).unwrap();
        let Ok(mut hour) = group(&m, 1).unwrap_or_default().parse::<i64>() else {
            continue;
        };
        if hour > 23 {
            continue;
        }
        // "at 5" means the afternoon; nobody plans 5am by default.
        if (1..=7).contains(&hour) {
            hour += 12
        }
        times.push(Piece {
            range: (full.start(), full.end()),
            hour: Some(hour),
            bare_hour: true,
            ..Default::default()
        });
    }
    static NOON_RE: LazyLock<Regex> = LazyLock::new(|| re(r"\b(?:at\s+)?(noon|midday|midnight)\b"));
    for m in find_all(text, &NOON_RE) {
        let full = m.get(0).unwrap();
        let hour = if group(&m, 1).unwrap_or_default() == "midnight" {
            0
        } else {
            12
        };
        times.push(Piece {
            range: (full.start(), full.end()),
            hour: Some(hour),
            ..Default::default()
        });
    }

    // The last day word and the last time win; overlapping spans keep the longest.
    let day = longest_last(days);
    let time = longest_last(
        times
            .into_iter()
            .filter(|t| {
                day.as_ref()
                    .map(|d| !overlaps(d.range, t.range))
                    .unwrap_or(true)
            })
            .collect(),
    );
    if day.is_none() && time.is_none() {
        return None;
    }

    let (due, has_time) = if let Some(exact) = time.as_ref().and_then(|t| t.exact) {
        (exact, true)
    } else if let Some(base) = day.as_ref().and_then(|d| d.day) {
        let hour = time
            .as_ref()
            .and_then(|t| t.hour)
            .or(day.as_ref().and_then(|d| d.hour));
        if let Some(mut hour) = hour {
            // "tonight" supplies an evening hint: a bare "8:30" means 20:30.
            if day.as_ref().and_then(|d| d.hour) == Some(20)
                && time.as_ref().is_some_and(|t| t.bare_hour)
                && hour < 12
            {
                hour += 12;
            }
            let mut timed = set_hms(
                base,
                hour as u8,
                time.as_ref().map(|t| t.minute).unwrap_or(0) as u8,
                0,
            );
            if day.as_ref().is_some_and(|d| d.rolls_weekly) && timed <= now {
                timed += Duration::days(7);
            }
            (timed, true)
        } else {
            (base, false)
        }
    } else {
        let hour = time.as_ref().and_then(|t| t.hour)?;
        let candidate = set_hms(
            today,
            hour as u8,
            time.as_ref().map(|t| t.minute).unwrap_or(0) as u8,
            0,
        );
        (
            if candidate > now {
                candidate
            } else {
                candidate + Duration::days(1)
            },
            true,
        )
    };

    let mut ranges = [
        day.as_ref().map(|d| d.range),
        time.as_ref().map(|t| t.range),
    ]
    .into_iter()
    .flatten()
    .collect::<Vec<_>>();
    ranges.sort_by_key(|r| r.0);
    let phrase = text[ranges[0].0..ranges[ranges.len() - 1].1]
        .trim()
        .to_string();
    let mut title = text.to_string();
    for &(a, b) in ranges.iter().rev() {
        title.replace_range(a..b, " ");
    }
    Some(DateMatch {
        title: tidy(&title),
        due_at: due,
        has_time,
        phrase,
    })
}

fn overlaps(a: (usize, usize), b: (usize, usize)) -> bool {
    a.0 < b.1 && b.0 < a.1
}

/// Swift's `max(by:)`: keeps the last winner under its custom order —
/// overlapping spans prefer the longer, otherwise the later start wins.
fn longest_last(pieces: Vec<Piece>) -> Option<Piece> {
    pieces.into_iter().reduce(|a, b| {
        let a_less = if overlaps(a.range, b.range) {
            (a.range.1 - a.range.0) < (b.range.1 - b.range.0)
        } else {
            a.range.0 < b.range.0
        };
        if a_less {
            b
        } else {
            a
        }
    })
}

/// Joins the words left around a removed phrase and drops a dangling connector.
fn tidy(text: &str) -> String {
    let dangling = [
        "at", "on", "by", "due", "for", "until", "before", "-", ",", "and",
    ];
    let leading = ["on", "at", "by", "-", ","];
    let mut words: Vec<&str> = text.split_whitespace().collect();
    while words
        .last()
        .is_some_and(|w| dangling.contains(&w.to_lowercase().as_str()))
    {
        words.pop();
    }
    while words
        .first()
        .is_some_and(|w| leading.contains(&w.to_lowercase().as_str()))
    {
        words.remove(0);
    }
    let mut result = words.join(" ");
    while result.chars().last().is_some_and(|c| ",;-".contains(c)) {
        result.pop();
    }
    result.trim().to_string()
}

// MARK: - IslandNote (the fields the rules touch)

#[derive(Clone, Debug)]
pub struct Note {
    pub id: String,
    pub text: String,
    pub is_important: bool,
    pub is_completed: bool,
    pub created_at: Moment,
    pub completed_at: Option<Moment>,
    pub due_at: Option<Moment>,
    pub due_has_time: bool,
    pub remind_at: Option<Moment>,
    pub reminded_for: Option<Moment>,
    pub body: String,
    pub checklist: Vec<(String, bool)>,
    pub tags: Vec<String>,
    /// Attachment display names (domain / filename / text) for `matches`.
    pub attachment_names: Vec<String>,
    pub sort_index: f64,
}

impl Default for Note {
    fn default() -> Self {
        Self {
            id: String::new(),
            text: String::new(),
            is_important: false,
            is_completed: false,
            created_at: Moment::UNIX_EPOCH,
            completed_at: None,
            due_at: None,
            due_has_time: true,
            remind_at: None,
            reminded_for: None,
            body: String::new(),
            checklist: Vec::new(),
            tags: Vec::new(),
            attachment_names: Vec::new(),
            sort_index: 0.0,
        }
    }
}

impl Note {
    /// A snooze if there is one, else the due time (9:00 on a day-only date).
    pub fn reminder_time(&self) -> Option<Moment> {
        if let Some(remind) = self.remind_at {
            return Some(remind);
        }
        let due = self.due_at?;
        if self.due_has_time {
            return Some(due);
        }
        Some(set_hms(due, 9, 0, 0))
    }
}

// MARK: - NoteDue

#[derive(Debug, PartialEq, Eq)]
pub enum Urgency {
    Overdue,
    Today,
    Soon,
    Later,
}

pub fn is_overdue(note: &Note, now: Moment) -> bool {
    let Some(due) = note.due_at else { return false };
    if note.is_completed {
        return false;
    }
    if note.due_has_time {
        due < now
    } else {
        start_of_day(due) < start_of_day(now)
    }
}

pub fn urgency(note: &Note, now: Moment) -> Option<Urgency> {
    let due = note.due_at?;
    if is_overdue(note, now) {
        return Some(Urgency::Overdue);
    }
    if same_day(due, now) {
        return Some(Urgency::Today);
    }
    let days = days_between(now, due);
    Some(if days <= 2 {
        Urgency::Soon
    } else {
        Urgency::Later
    })
}

/// 24-hour "17:00".
pub fn clock(d: Moment) -> String {
    format!("{:02}:{:02}", d.hour(), d.minute())
}

/// "Overdue", "Today 17:00", "Tomorrow", "Fri 09:30", "20 Nov".
pub fn label(note: &Note, now: Moment) -> Option<String> {
    let due = note.due_at?;
    if is_overdue(note, now) {
        return Some("Overdue".to_string());
    }
    Some(label_due(due, note.due_has_time, now))
}

pub fn label_due(due: Moment, has_time: bool, now: Moment) -> String {
    let time = if has_time {
        format!(" {}", clock(due))
    } else {
        String::new()
    };
    if same_day(due, now) {
        return format!("Today{time}");
    }
    if same_day(due, now + Duration::days(1)) {
        return format!("Tomorrow{time}");
    }
    let days = days_between(now, due);
    if (0..7).contains(&days) {
        return format!("{}{time}", weekday_short(due));
    }
    format!("{} {}{}", due.day(), month_short(due), time)
}

fn weekday_short(d: Moment) -> &'static str {
    match d.weekday() {
        time::Weekday::Monday => "Mon",
        time::Weekday::Tuesday => "Tue",
        time::Weekday::Wednesday => "Wed",
        time::Weekday::Thursday => "Thu",
        time::Weekday::Friday => "Fri",
        time::Weekday::Saturday => "Sat",
        time::Weekday::Sunday => "Sun",
    }
}

fn month_short(d: Moment) -> &'static str {
    match d.month() {
        Month::January => "Jan",
        Month::February => "Feb",
        Month::March => "Mar",
        Month::April => "Apr",
        Month::May => "May",
        Month::June => "Jun",
        Month::July => "Jul",
        Month::August => "Aug",
        Month::September => "Sep",
        Month::October => "Oct",
        Month::November => "Nov",
        Month::December => "Dec",
    }
}

/// When the due date counts for ordering: a day-only date sorts after that
/// day's timed ones.
fn sort_date(note: &Note) -> Option<Moment> {
    let due = note.due_at?;
    if note.due_has_time {
        Some(due)
    } else {
        Some(set_hms(due, 23, 59, 0))
    }
}

/// Pending notes: overdue and dated soonest first, then starred, then the
/// rest in their hand order. Finished ones newest first.
pub fn ordered(notes: &[Note]) -> (Vec<Note>, Vec<Note>) {
    let mut pending: Vec<Note> = notes.iter().filter(|n| !n.is_completed).cloned().collect();
    pending.sort_by(|a, b| {
        use std::cmp::Ordering::*;
        let (da, db) = (sort_date(a), sort_date(b));
        match (da, db) {
            (Some(x), Some(y)) if x != y => return x.cmp(&y),
            (None, Some(_)) => return Greater,
            (Some(_), None) => return Less,
            _ => {}
        }
        if a.is_important != b.is_important {
            return b.is_important.cmp(&a.is_important);
        }
        if a.sort_index != b.sort_index {
            return a.sort_index.partial_cmp(&b.sort_index).unwrap_or(Equal);
        }
        a.created_at.cmp(&b.created_at)
    });
    let mut done: Vec<Note> = notes.iter().filter(|n| n.is_completed).cloned().collect();
    done.sort_by(|a, b| {
        b.completed_at
            .unwrap_or(Moment::UNIX_EPOCH)
            .cmp(&a.completed_at.unwrap_or(Moment::UNIX_EPOCH))
    });
    (pending, done)
}

/// Which notes can be dragged among each other: undated pending ones,
/// starred and plain apart.
pub fn reorder_group(note: &Note) -> Option<i32> {
    if note.is_completed || note.due_at.is_some() {
        return None;
    }
    Some(if note.is_important { 1 } else { 2 })
}

/// Notes finished in the current calendar week, by `completed_at`.
pub fn done_this_week(notes: &[Note], now: Moment, cal: &Cal) -> usize {
    let Some((start, end)) = cal.week_interval(now) else {
        return 0;
    };
    notes
        .iter()
        .filter(|n| n.is_completed && n.completed_at.is_some_and(|d| d >= start && d < end))
        .count()
}

/// The Notes header tag: "3 to do", "All done", "Empty", then
/// "· N done this week" once anything was finished this week.
pub fn header_tag(notes: &[Note], now: Moment, cal: &Cal) -> String {
    let pending = notes.iter().filter(|n| !n.is_completed).count();
    let lead = if pending == 0 {
        if notes.is_empty() {
            "Empty".to_string()
        } else {
            "All done".to_string()
        }
    } else {
        format!("{pending} to do")
    };
    let done = done_this_week(notes, now, cal);
    if done == 0 {
        lead
    } else {
        format!("{lead} · {done} done this week")
    }
}

/// "just now", "2h ago", "3d ago".
pub fn ago(date: Moment, now: Moment) -> String {
    let seconds = (now - date).whole_seconds().max(0);
    if seconds < 60 {
        return "just now".to_string();
    }
    if seconds < 3600 {
        return format!("{}m ago", seconds / 60);
    }
    if seconds < 86_400 {
        return format!("{}h ago", seconds / 3600);
    }
    format!("{}d ago", seconds / 86_400)
}

/// `IslandDayList.notesDue` — pending notes due on `day`; on today, overdue
/// ones too, soonest first.
pub fn notes_due(notes: &[Note], day: Moment, now: Moment) -> Vec<Note> {
    let is_today = same_day(day, now);
    ordered(notes)
        .0
        .into_iter()
        .filter(|note| {
            let Some(due) = note.due_at else { return false };
            same_day(due, day) || (is_today && is_overdue(note, now))
        })
        .collect()
}

// MARK: - NoteSnooze + reminders

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Snooze {
    FifteenMinutes,
    OneHour,
    Tomorrow,
}

impl Snooze {
    /// Tomorrow means 9:00 the next day.
    pub fn date(self, now: Moment) -> Moment {
        match self {
            Self::FifteenMinutes => now + Duration::minutes(15),
            Self::OneHour => now + Duration::hours(1),
            Self::Tomorrow => set_hms(start_of_day(now) + Duration::days(1), 9, 0, 0),
        }
    }
}

/// A reminder missed by more than this doesn't flash the notch.
pub const PULSE_WINDOW: f64 = 10.0 * 60.0;

pub fn reminder_identifier(id: &str) -> String {
    format!("note-{id}")
}

/// Notes whose reminder is still ahead, by notification identifier.
pub fn reminder_plan(notes: &[Note], now: Moment) -> Vec<(String, Moment)> {
    let mut result = Vec::new();
    for note in notes.iter().filter(|n| !n.is_completed) {
        let Some(time) = note.reminder_time() else {
            continue;
        };
        if time <= now || note.reminded_for == Some(time) {
            continue;
        }
        result.push((reminder_identifier(&note.id), time));
    }
    result
}

/// Reminders whose time has come and not been handled, and whether each is
/// recent enough to flash the notch for.
pub fn reminders_due(notes: &[Note], now: Moment) -> Vec<(&Note, bool)> {
    notes
        .iter()
        .filter_map(|note| {
            if note.is_completed {
                return None;
            }
            let time = note.reminder_time()?;
            if time > now || note.reminded_for == Some(time) {
                return None;
            }
            Some((note, (now - time).whole_seconds() as f64 <= PULSE_WINDOW))
        })
        .collect()
}

/// Do Not Disturb or another Focus, from the user's Library. Unreadable
/// means "not focused". `read` is the file seam.
pub fn is_focus_active(read: &dyn Fn(&str) -> Option<Vec<u8>>, home: &str) -> bool {
    let path = format!("{home}/Library/DoNotDisturb/DB/Assertions.json");
    let Some(data) = read(&path) else {
        return false;
    };
    let Ok(object) = serde_json::from_slice::<serde_json::Value>(&data) else {
        return false;
    };
    object
        .get("data")
        .and_then(|d| d.as_array())
        .is_some_and(|entries| {
            entries.iter().any(|e| {
                e.get("storeAssertionRecords")
                    .and_then(|r| r.as_array())
                    .is_some_and(|r| !r.is_empty())
            })
        })
}

// MARK: - NoteText

static TAG_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?:^|(?<=\s))#([\p{L}\p{N}][\p{L}\p{N}_-]*)").unwrap());

/// `#tags`: letters, digits, `-` and `_`, after a space or at the start;
/// lower-cased, unique, in order.
pub fn note_tags(text: &str) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    let mut tags = Vec::new();
    for caps in TAG_RE.captures_iter(text).flatten() {
        if let Some(m) = caps.get(1) {
            let tag = m.as_str().to_lowercase();
            if seen.insert(tag.clone()) {
                tags.push(tag)
            }
        }
    }
    tags
}

static TAG_STRIP_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?:^|(?<=\s))#[\p{L}\p{N}][\p{L}\p{N}_-]*").unwrap());

/// The title as shown: `#tags` lifted out, spaces tidied.
pub fn display_title(text: &str) -> String {
    let stripped = TAG_STRIP_RE.replace_all(text, "");
    let tidy: String = stripped.split_whitespace().collect::<Vec<_>>().join(" ");
    if tidy.is_empty() {
        text.to_string()
    } else {
        tidy
    }
}

/// Case- and diacritic-insensitive fold for `matches`.
fn fold(s: &str) -> String {
    let lowered = s.to_lowercase();
    lowered
        .chars()
        .map(|c| match c {
            'á' | 'à' | 'â' | 'ä' | 'ã' | 'å' | 'ā' => 'a',
            'é' | 'è' | 'ê' | 'ë' | 'ē' => 'e',
            'í' | 'ì' | 'î' | 'ï' | 'ī' => 'i',
            'ó' | 'ò' | 'ô' | 'ö' | 'õ' | 'ō' => 'o',
            'ú' | 'ù' | 'û' | 'ü' | 'ū' => 'u',
            'ç' | 'č' => 'c',
            'ñ' => 'n',
            'ß' => 's',
            'ý' | 'ÿ' => 'y',
            _ => c,
        })
        .collect()
}

/// Every word of `query` appears somewhere in the note: title, body,
/// checklist, tags, or an attachment's name. Case and accents don't matter.
pub fn note_matches(note: &Note, query: &str) -> bool {
    let words: Vec<String> = query.split_whitespace().map(fold).collect();
    if words.is_empty() {
        return true;
    }
    let mut haystack = format!("{}\n{}", note.text, note.body);
    for (c, _) in &note.checklist {
        haystack.push('\n');
        haystack.push_str(c)
    }
    for t in &note.tags {
        haystack.push_str("\n#");
        haystack.push_str(t)
    }
    for a in &note.attachment_names {
        haystack.push('\n');
        haystack.push_str(a)
    }
    let haystack = fold(&haystack);
    words.iter().all(|w| haystack.contains(w))
}
