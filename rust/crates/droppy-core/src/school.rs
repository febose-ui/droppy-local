//! `StudyEnhancedStorage`, `TimetableSource` and `RevisionSource` — the
//! school-app readers, in-process via `rusqlite` read-only (the Swift
//! version shelled out to `sqlite3`; the port reads the same `ItemTable`
//! directly, so a locked file is still a transient failure, never cached
//! emptiness).

use crate::homework::CalendarEntry;
use crate::notedates::{days_between, start_of_day, Moment};
use rusqlite::{Connection, OpenFlags};
use std::collections::{HashMap, HashSet};
use time::{Date, Duration, PrimitiveDateTime, Time};

// MARK: - StudyEnhancedStorage

/// WebKit stores strings as UTF-16, so a NUL in the first bytes is the tell.
pub fn text_from_blob(data: &[u8]) -> Option<String> {
    if data.is_empty() {
        return None;
    }
    if data.len() > 1 && data[1] == 0 {
        let units: Vec<u16> = data
            .as_chunks::<2>()
            .0
            .iter()
            .map(|c| u16::from_le_bytes(*c))
            .collect();
        return String::from_utf16(&units).ok();
    }
    String::from_utf8(data.to_vec()).ok()
}

/// Every value whose key matches a SQL LIKE pattern, plus whether every
/// database could be read. A failed read is not an empty store.
pub fn read_values(pattern: &str, paths: &[String]) -> (HashMap<String, String>, bool) {
    if pattern.contains('\'') || pattern.contains(';') {
        return (HashMap::new(), false);
    }
    let mut values = HashMap::new();
    let mut ok = true;
    for path in paths.iter().filter(|p| !p.is_empty()) {
        let (rows, success) = query(pattern, path);
        if !success {
            ok = false
        }
        values.extend(rows);
    }
    (values, ok)
}

fn query(pattern: &str, path: &str) -> (HashMap<String, String>, bool) {
    if !std::path::Path::new(path).exists() {
        return (HashMap::new(), true);
    }
    let conn = match Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY) {
        Ok(c) => c,
        Err(_) => return (HashMap::new(), false),
    };
    let _ = conn.busy_timeout(std::time::Duration::from_millis(1000));
    let mut stmt = match conn.prepare(
        "SELECT hex(key) || ':' || hex(value) FROM ItemTable WHERE value IS NOT NULL AND key LIKE ?1 LIMIT 500",
    ) {
        Ok(s) => s,
        Err(_) => return (HashMap::new(), false),
    };
    let rows = match stmt.query_map([pattern], |r| r.get::<_, String>(0)) {
        Ok(r) => r,
        Err(_) => return (HashMap::new(), false),
    };
    let mut values = HashMap::new();
    let mut failed = false;
    for line in rows {
        let Ok(line) = line else {
            failed = true;
            break;
        };
        let Some((key_hex, value_hex)) = line.split_once(':') else {
            continue;
        };
        let (Some(key_data), Some(value_data)) = (hex_decode(key_hex), hex_decode(value_hex))
        else {
            continue;
        };
        let (Some(key), Some(value)) = (text_from_blob(&key_data), text_from_blob(&value_data))
        else {
            continue;
        };
        values.insert(key, value);
    }
    (values, !failed)
}

/// `Data(hexString:)` — hex digits only, even length.
fn hex_decode(s: &str) -> Option<Vec<u8>> {
    let clean: String = s.chars().filter(|c| c.is_ascii_hexdigit()).collect();
    if clean.is_empty() || !clean.len().is_multiple_of(2) {
        return None;
    }
    (0..clean.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&clean[i..i + 2], 16).ok())
        .collect()
}

/// The local-storage databases for StudyEnhanced's app bundles.
pub fn database_paths(home: &str) -> Vec<String> {
    let roots = [
        format!("{home}/Library/WebKit/local.ops.studyenhanced/WebsiteData/Default"),
        format!("{home}/Library/WebKit/local.studyenhanced.app/WebsiteData/Default"),
    ];
    let mut paths = Vec::new();
    for root in roots {
        for entry in walk(&root) {
            if entry.ends_with("localstorage.sqlite3") {
                paths.push(entry)
            }
        }
    }
    paths
}

fn walk(root: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut stack = vec![root.to_string()];
    while let Some(dir) = stack.pop() {
        let Ok(read) = std::fs::read_dir(&dir) else {
            continue;
        };
        for entry in read.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') {
                continue;
            }
            let path = format!("{dir}/{name}");
            let Ok(meta) = entry.metadata() else { continue };
            if meta.is_dir() {
                stack.push(path)
            } else {
                out.push(path)
            }
        }
    }
    out
}

// MARK: - TimetableSource

pub const TIMETABLE_KEY: &str = "cadence_curated_schedule_v11";

const INCLUDED_CATEGORIES: [&str; 13] = [
    "sch-tutor-time",
    "sch-computer-science",
    "sch-geography",
    "sch-global-perspectives",
    "sch-maths",
    "sch-year-group",
    "sch-rise",
    "sch-break",
    "sch-lunch",
    "sch-free",
    "exams",
    "canvas-homework",
    "tutor",
];

fn colour_for(category: &str) -> &'static str {
    match category {
        "sch-tutor-time" => "#3B5BDB",
        "sch-computer-science" => "#0A84FF",
        "sch-geography" => "#32D74B",
        "sch-global-perspectives" => "#FF9F0A",
        "sch-maths" => "#8B5CF6",
        "sch-year-group" => "#64D2FF",
        "sch-rise" => "#FF453A",
        "sch-break" => "#5E5CE6",
        "sch-lunch" => "#FF2D92",
        "sch-free" => "#D4B106",
        "exams" => "#FF453A",
        "canvas-homework" => "#FF9F0A",
        "tutor" => "#AF52DE",
        _ => "#0A84FF",
    }
}

/// "yyyy-MM-dd HH:mm", the shape StudyEnhanced writes.
fn parse_slot(date: &str, time_: &str) -> Option<Moment> {
    let mut d = date.split('-');
    let (y, mo, da) = (
        d.next()?.parse::<i32>().ok()?,
        d.next()?.parse::<u8>().ok()?,
        d.next()?.parse::<u8>().ok()?,
    );
    if d.next().is_some() {
        return None;
    }
    let mut t = time_.split(':');
    let (h, mi) = (t.next()?.parse::<u8>().ok()?, t.next()?.parse::<u8>().ok()?);
    if t.next().is_some() {
        return None;
    }
    let date = Date::from_calendar_date(y, time::Month::try_from(mo).ok()?, da).ok()?;
    let time = Time::from_hms(h, mi, 0).ok()?;
    Some(PrimitiveDateTime::new(date, time).assume_utc())
}

/// Two identical id-less slots would derive the same id; number repeats in
/// store order so each stays unique and stable across reads.
fn unique(id: String, counts: &mut HashMap<String, usize>) -> String {
    let seen = *counts.get(&id).unwrap_or(&0);
    counts.insert(id.clone(), seen + 1);
    if seen == 0 {
        id
    } else {
        format!("{id}#{}", seen + 1)
    }
}

/// An entry without an id must still have the same identity on every read —
/// `completedHomework` is keyed by it.
fn stable_id(
    item: &serde_json::Map<String, serde_json::Value>,
    date: &str,
    start_time: &str,
    category: &str,
) -> String {
    if let Some(id) = item.get("id").and_then(|v| v.as_str()) {
        if !id.is_empty() {
            return id.to_string();
        }
    }
    let title = item
        .get("title")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    let end_time = item.get("endTime").and_then(|v| v.as_str()).unwrap_or("");
    format!("sch-{date}-{start_time}-{end_time}-{category}-{title}")
}

/// Canvas files timetabled support lessons under homework; they are lessons,
/// not assignments, so the island never lists them as work.
pub fn is_support_session(title: &str) -> bool {
    let lowered = title.to_lowercase();
    lowered.contains("support lesson") || lowered.contains("support session")
}

/// Drop leading non-ASCII non-alphanumerics, then whitespace-trim; a
/// fully-stripped title keeps its original text.
fn clean(title: &str) -> String {
    let scalars: String = title
        .chars()
        .skip_while(|c| !(c.is_alphanumeric() || c.is_ascii()))
        .collect();
    let trimmed = scalars.trim().to_string();
    if trimmed.is_empty() {
        title.to_string()
    } else {
        trimmed
    }
}

/// Parses the stored JSON array into entries, newest-source order → start order.
pub fn parse_timetable(text: &str) -> Vec<CalendarEntry> {
    let Ok(serde_json::Value::Array(items)) = serde_json::from_str::<serde_json::Value>(text)
    else {
        return Vec::new();
    };
    let mut loaded = Vec::new();
    let mut counts: HashMap<String, usize> = HashMap::new();
    for item in items {
        let Some(o) = item.as_object() else { continue };
        let (Some(date), Some(start_time), Some(category)) = (
            o.get("date").and_then(|v| v.as_str()),
            o.get("startTime").and_then(|v| v.as_str()),
            o.get("category").and_then(|v| v.as_str()),
        ) else {
            continue;
        };
        if !INCLUDED_CATEGORIES.contains(&category) {
            continue;
        }
        let Some(start) = parse_slot(date, start_time) else {
            continue;
        };
        let end_time = o
            .get("endTime")
            .and_then(|v| v.as_str())
            .unwrap_or(start_time);
        let end = parse_slot(date, end_time).unwrap_or(start + Duration::hours(1));
        let title = o
            .get("title")
            .and_then(|v| v.as_str())
            .unwrap_or("Untitled")
            .trim();
        let location = o
            .get("location")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|l| !l.is_empty())
            .map(str::to_string);
        loaded.push(CalendarEntry {
            id: unique(stable_id(o, date, start_time, category), &mut counts),
            title: clean(title),
            start,
            end,
            is_all_day: false,
            calendar_name: "School".to_string(),
            color_hex: Some(colour_for(category).to_string()),
            location,
            category: category.to_string(),
            link: o
                .get("link")
                .and_then(|v| v.as_str())
                .and_then(|s| url::Url::parse(s).ok())
                .map(|u| u.to_string()),
        });
    }
    loaded.sort_by_key(|e| e.start);
    loaded
}

/// Overlap filter for `events(from:to)`.
pub fn events_in_range(events: &[CalendarEntry], start: Moment, end: Moment) -> Vec<CalendarEntry> {
    events
        .iter()
        .filter(|e| (e.end > start || e.start >= start) && e.start < end)
        .cloned()
        .collect()
}

/// Homework due in the next `days` days — and overdue by up to `days_back`,
/// so a slipped deadline never silently drops out of the feed.
pub fn upcoming_homework(
    events: &[CalendarEntry],
    now: Moment,
    days: i64,
    days_back: i64,
) -> Vec<CalendarEntry> {
    let today = start_of_day(now);
    let end = today + Duration::days(days);
    let since = today - Duration::days(days_back);
    let mut out: Vec<CalendarEntry> = events
        .iter()
        .filter(|e| {
            e.category == "canvas-homework"
                && !is_support_session(&e.title)
                && e.start >= since
                && e.start < end
        })
        .cloned()
        .collect();
    out.sort_by_key(|e| e.start);
    out
}

// MARK: - RevisionSource

#[derive(Clone, Debug, PartialEq)]
pub struct RevisionTopic {
    /// StudyEnhanced's unit key, e.g. "A Level|9618|01-information-representation".
    pub id: String,
    pub stage: String,
    pub subject_code: String,
    pub title: String,
    pub cards_done: usize,
}

#[derive(Clone, Debug, PartialEq)]
pub struct RevisionSubject {
    pub code: String,
    pub name: String,
}

impl RevisionSubject {
    pub fn maths() -> Self {
        Self {
            code: "9709".into(),
            name: "Maths".into(),
        }
    }
    pub fn computer_science() -> Self {
        Self {
            code: "9618".into(),
            name: "Computer Science".into(),
        }
    }
    pub fn geography() -> Self {
        Self {
            code: "9696".into(),
            name: "Geography".into(),
        }
    }
    pub fn global_perspectives() -> Self {
        Self {
            code: "9239".into(),
            name: "Global Perspectives".into(),
        }
    }

    /// An explicit syllabus code ("0478 Computer Science: Paper 2") wins
    /// over the keyword, so an IGCSE exam never pulls up the A Level decks.
    pub fn matching(text: &str) -> Option<Self> {
        if let Some(code) = code_named_in(text) {
            if let Some(name) = name_for(&code) {
                return Some(Self {
                    code,
                    name: name.to_string(),
                });
            }
        }
        let lowered = text.to_lowercase();
        if lowered.contains("math") {
            return Some(Self::maths());
        }
        if lowered.contains("computer") {
            return Some(Self::computer_science());
        }
        if lowered.contains("geograph") {
            return Some(Self::geography());
        }
        if lowered.contains("global") || lowered.contains("perspectives") {
            return Some(Self::global_perspectives());
        }
        None
    }

    /// "A Level" when the entry names a stage, so decks for the right syllabus win.
    pub fn stage_named_in(text: &str) -> Option<&'static str> {
        let lowered = text.to_lowercase();
        if lowered.contains("a level") || lowered.contains("a-level") {
            return Some("A Level");
        }
        if lowered.contains("igcse") {
            return Some("IGCSE");
        }
        None
    }
}

/// A four-digit syllabus code in the text, but never a year.
fn code_named_in(text: &str) -> Option<String> {
    text.split(|c: char| !c.is_ascii_digit())
        .find(|s| s.len() == 4 && !(1900..=2100).contains(&s.parse::<i64>().unwrap_or(0)))
        .map(str::to_string)
}

fn name_for(code: &str) -> Option<&'static str> {
    match code {
        "9709" => Some("Maths"),
        "9618" | "0478" => Some("Computer Science"),
        "9696" | "0460" => Some("Geography"),
        "9239" | "8021" => Some("Global Perspectives"),
        _ => None,
    }
}

const DONE_PREFIX: &str = "se.notes.cardDone.";
const CARD_PREFIX: &str = "se.notes.card.";
const DECK_PREFIX: &str = "se.notes.deck.";

fn done_count(value: &str) -> usize {
    let Ok(serde_json::Value::Object(done)) = serde_json::from_str::<serde_json::Value>(value)
    else {
        return 0;
    };
    done.values().filter(|v| v.as_bool() == Some(true)).count()
}

/// "caie-9618-1-information-representation" and "P1-01-quadratics" carry a
/// source marker, the syllabus code and section numbers before the words.
pub fn topic_title(unit: &str, code: &str) -> String {
    let mut parts: Vec<&str> = unit.split('-').collect();
    while let Some(first) = parts.first() {
        if first.is_empty() {
            break;
        }
        let lowered = first.to_lowercase();
        let marker = lowered == "caie" || lowered == "official" || lowered == code.to_lowercase();
        let section_number = first.chars().all(|c| c.is_ascii_digit());
        let short_code = parts.len() > 1
            && first.len() <= 3
            && first.chars().any(|c| c.is_alphabetic())
            && lowered != "sql";
        if !(marker || section_number || short_code) {
            break;
        }
        parts.remove(0);
    }
    let words = parts.join(" ").trim().to_string();
    match words.chars().next() {
        Some(first) => first.to_uppercase().collect::<String>() + &words[1..],
        None => unit.to_string(),
    }
}

pub struct RevisionSnapshot {
    pub topics: Vec<RevisionTopic>,
    /// The unit last opened in StudyEnhanced, if any.
    pub last_studied: Option<String>,
}

/// Builds the deck snapshot from the raw `se.notes.%` values.
pub fn revision_snapshot(values: &HashMap<String, String>) -> RevisionSnapshot {
    let mut done_by_unit: HashMap<String, usize> = HashMap::new();
    let mut units: HashSet<String> = HashSet::new();
    for (key, value) in values {
        if let Some(unit) = key.strip_prefix(DONE_PREFIX) {
            units.insert(unit.to_string());
            done_by_unit.insert(unit.to_string(), done_count(value));
        } else if let Some(unit) = key
            .strip_prefix(CARD_PREFIX)
            .or_else(|| key.strip_prefix(DECK_PREFIX))
        {
            // Opening a deck records its position even before any card is
            // ticked, so the topic exists with no progress.
            units.insert(unit.to_string());
        }
    }
    let mut topics: Vec<RevisionTopic> = units
        .into_iter()
        .filter_map(|unit| {
            let parts: Vec<&str> = unit.splitn(3, '|').collect();
            if parts.len() != 3 {
                return None;
            }
            let code = parts[1].to_string();
            Some(RevisionTopic {
                stage: parts[0].to_string(),
                title: topic_title(parts[2], &code),
                subject_code: code,
                cards_done: done_by_unit.get(&unit).copied().unwrap_or(0),
                id: unit,
            })
        })
        .collect();
    topics.sort_by(|a, b| {
        b.cards_done
            .cmp(&a.cards_done)
            .then_with(|| a.title.cmp(&b.title))
    });
    RevisionSnapshot {
        topics,
        last_studied: values.get("se.notes.last").cloned(),
    }
}

/// Decks for a subject, narrowed to the stage the timetable names.
pub fn topics_for<'a>(
    topics: &'a [RevisionTopic],
    subject: &RevisionSubject,
    stage: Option<&str>,
) -> Vec<&'a RevisionTopic> {
    let matches: Vec<&RevisionTopic> = topics
        .iter()
        .filter(|t| t.subject_code == subject.code)
        .collect();
    let Some(stage) = stage else { return matches };
    let stage_lower = stage.to_lowercase();
    let staged: Vec<&RevisionTopic> = matches
        .iter()
        .filter(|t| t.stage.to_lowercase().contains(&stage_lower))
        .copied()
        .collect();
    if staged.is_empty() {
        matches
    } else {
        staged
    }
}

/// A day difference for the school views — kept for call sites that need
/// the homework days window.
pub fn days_from_to(from: Moment, to: Moment) -> i64 {
    days_between(from, to)
}

/// Construct a `Date` for tests/fixtures.
pub fn date(y: i32, mo: u8, d: u8) -> Option<Date> {
    Date::from_calendar_date(y, time::Month::try_from(mo).ok()?, d).ok()
}

/// `Time::MIDNIGHT` re-export for fixtures.
pub fn midnight() -> Time {
    Time::MIDNIGHT
}

// MARK: - Live readers (last-good cache)

/// The stored blob for one key. A missing file is a real absence; an
/// existing file that fails to read is a transient failure and must not be
/// cached as empty.
pub fn read_key(path: &str, key: &str) -> (Option<Vec<u8>>, bool) {
    if !std::path::Path::new(path).exists() {
        return (None, true);
    }
    let conn = match Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY) {
        Ok(c) => c,
        Err(_) => return (None, false),
    };
    let _ = conn.busy_timeout(std::time::Duration::from_millis(1000));
    let row = conn.query_row(
        "SELECT hex(value) FROM ItemTable WHERE key = ?1 LIMIT 1",
        [key],
        |r| r.get::<_, String>(0),
    );
    match row {
        Ok(hex) => (hex_decode(&hex), true),
        Err(rusqlite::Error::QueryReturnedNoRows) => (None, true),
        Err(_) => (None, false),
    }
}

/// `TimetableSource` — keeps the last good timetable through transient
/// read failures; only a successful read starts the cache clock.
pub struct Timetable {
    storage_paths: Vec<String>,
    events: Vec<CalendarEntry>,
    available: bool,
    last_loaded: Option<Moment>,
}

impl Timetable {
    pub fn new(storage_paths: Vec<String>) -> Self {
        Self {
            storage_paths,
            events: Vec::new(),
            available: false,
            last_loaded: None,
        }
    }

    /// `reloadIfNeeded(maxAge:)` — a failed read retries on the next call
    /// and never wipes a good timetable.
    pub fn reload_if_needed(&mut self, now: Moment, max_age: f64) {
        if let Some(last) = self.last_loaded {
            if (now - last).as_seconds_f64() < max_age {
                return;
            }
        }
        let (data, ok) = self.read_value();
        if !ok {
            return;
        }
        self.last_loaded = Some(now);
        let Some(bytes) = data else {
            self.available = false;
            self.events = Vec::new();
            return;
        };
        let events = text_from_blob(&bytes).map(|t| parse_timetable(&t));
        match events {
            Some(loaded) => {
                self.available = true;
                self.events = loaded;
            }
            None => {
                self.available = false;
                self.events = Vec::new();
            }
        }
    }

    /// First hit wins; a failure on a later path marks the whole read bad.
    fn read_value(&self) -> (Option<Vec<u8>>, bool) {
        let mut ok = true;
        for path in &self.storage_paths {
            if path.is_empty() || !std::path::Path::new(path).exists() {
                continue;
            }
            let (data, success) = read_key(path, TIMETABLE_KEY);
            if let Some(d) = data {
                return (Some(d), true);
            }
            if !success {
                ok = false
            }
        }
        (None, ok)
    }

    pub fn available(&self) -> bool {
        self.available
    }
    pub fn entries(&self) -> &[CalendarEntry] {
        &self.events
    }

    pub fn events_in(&mut self, start: Moment, end: Moment, now: Moment) -> Vec<CalendarEntry> {
        self.reload_if_needed(now, 20.0);
        events_in_range(&self.events, start, end)
    }

    pub fn upcoming_homework(
        &mut self,
        now: Moment,
        days: i64,
        days_back: i64,
    ) -> Vec<CalendarEntry> {
        self.reload_if_needed(now, 20.0);
        upcoming_homework(&self.events, now, days, days_back)
    }
}

/// `RevisionSource` — the same keep-last-good contract over `se.notes.%`.
pub struct RevisionReader {
    storage_paths: Vec<String>,
    current: RevisionSnapshot,
    last_loaded: Option<Moment>,
}

impl RevisionReader {
    pub fn new(storage_paths: Vec<String>) -> Self {
        Self {
            storage_paths,
            current: RevisionSnapshot {
                topics: Vec::new(),
                last_studied: None,
            },
            last_loaded: None,
        }
    }

    /// `load(maxAge:)` — a failed read keeps the last good snapshot and
    /// retries on the next call.
    pub fn load(&mut self, now: Moment, max_age: f64) -> &RevisionSnapshot {
        if let Some(last) = self.last_loaded {
            if (now - last).as_seconds_f64() < max_age {
                return &self.current;
            }
        }
        let (values, ok) = read_values("se.notes.%", &self.storage_paths);
        if ok {
            self.current = revision_snapshot(&values);
            self.last_loaded = Some(now);
        }
        &self.current
    }
}
