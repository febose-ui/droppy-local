//! `ClipImporters` — read-only importers for Maccy and Raycast exports:
//! recursive JSON text extraction, an RFC-4180 CSV reader (BOM, quoted
//! multiline), the sqlite `-json` row path and the read-only argv.

use serde_json::Value;
use std::collections::HashSet;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImportSource {
    Maccy,
    Raycast,
}

impl ImportSource {
    pub fn label(self) -> &'static str {
        match self {
            Self::Maccy => "Maccy",
            Self::Raycast => "Raycast",
        }
    }
    pub fn detail(self) -> String {
        format!("Imported from {}", self.label())
    }
    pub fn bundle_id(self) -> &'static str {
        match self {
            Self::Maccy => "com.p0deje.Maccy",
            Self::Raycast => "com.raycast.macos",
        }
    }
}

/// A clip shape the import path hands the service — type is guessed exactly
/// the way `ClipImporters.items` does, and each carries the source stamp.
pub struct ClipDraft {
    pub code: bool,
    pub text: String,
    pub detail: String,
    pub bundle_id: &'static str,
}

/// `ClipImporters.items(from:source:)` — trims, drops empties, dedupes
/// within the one export (the service still dedupes against history), and
/// guesses `.code` when the text looks like code.
pub fn items_from(texts: &[String], source: ImportSource) -> Vec<ClipDraft> {
    let mut seen = HashSet::new();
    texts
        .iter()
        .filter_map(|raw| {
            let text = raw.trim().to_string();
            if text.is_empty() || !seen.insert(text.clone()) {
                return None;
            }
            let code =
                text.contains("func ") || text.contains("import ") || text.contains("class ");
            Some(ClipDraft {
                code,
                text,
                detail: source.detail(),
                bundle_id: source.bundle_id(),
            })
        })
        .collect()
}

const MACCY_KEYS: [&str; 6] = ["value", "text", "string", "content", "plainText", "body"];
const RAYCAST_KEYS: [&str; 7] = [
    "text",
    "clipboardText",
    "content",
    "value",
    "string",
    "plainText",
    "body",
];
const RAYCAST_TABLES: [&str; 4] = ["clipboard_history", "clipboard", "history", "items"];
const RAYCAST_COLUMNS: [&str; 5] = ["text", "content", "value", "string", "clipboard_text"];

/// Maccy's export is JSON, usually an object with an `items` array of
/// records whose text is under `value`.
pub fn parse_maccy(data: &[u8]) -> Vec<String> {
    text_values(&serde_json::from_slice::<Value>(data).ok(), &MACCY_KEYS)
}

/// A Raycast export can be JSON records or a CSV with a text column.
pub fn parse_raycast_export(data: &[u8]) -> Vec<String> {
    let from_json = text_values(&serde_json::from_slice::<Value>(data).ok(), &RAYCAST_KEYS);
    if !from_json.is_empty() {
        return from_json;
    }
    std::str::from_utf8(data).map(parse_csv).unwrap_or_default()
}

/// Rows returned by sqlite3's `-json` mode. Unknown columns are skipped.
pub fn parse_raycast_rows(rows: &[serde_json::Map<String, Value>]) -> Vec<String> {
    rows.iter()
        .filter_map(|row| {
            let mut found: Option<String> = None;
            for key in RAYCAST_COLUMNS {
                if let Some(v) = row.get(key).and_then(|v| v.as_str()) {
                    found = Some(v.to_string());
                    break;
                }
            }
            if found.is_none() {
                found = row.values().find_map(|v| v.as_str().map(str::to_string));
            }
            let text = found.unwrap_or_default().trim().to_string();
            (!text.is_empty()).then_some(text)
        })
        .collect()
}

/// The exact argv used for a local database read. `-readonly` and a bounded
/// timeout are always present; the runner never sees a write statement.
pub fn sqlite_arguments(database: &str, query: &str) -> Vec<String> {
    [
        "-readonly",
        "-cmd",
        ".timeout 2000",
        "-json",
        database,
        query,
    ]
    .iter()
    .map(|s| s.to_string())
    .collect()
}

/// Reads an owner-picked Raycast database: each known table newest-first,
/// first non-empty unique list wins. `run` is injectable — the app's runner
/// shells out exactly like the Swift one (or goes in-process later).
type Rows = Vec<serde_json::Map<String, Value>>;

pub fn raycast_database_texts(
    exists: bool,
    database: &str,
    run: &dyn Fn(&[String]) -> Option<Rows>,
) -> Vec<String> {
    if !exists {
        return Vec::new();
    }
    for table in RAYCAST_TABLES {
        let query = format!("SELECT * FROM {table} ORDER BY rowid DESC LIMIT 500;");
        let rows = run(&sqlite_arguments(database, &query)).unwrap_or_default();
        let texts = parse_raycast_rows(&rows);
        let mut seen = HashSet::new();
        let unique: Vec<String> = texts
            .into_iter()
            .filter(|t| seen.insert(t.clone()))
            .collect();
        if !unique.is_empty() {
            return unique;
        }
    }
    Vec::new()
}

/// Recursively collects strings under the given keys. Known containers are
/// searched first, then any nested object — a `{"items": [...]}` wrapper
/// works as well as a bare array.
fn text_values(json: &Option<Value>, keys: &[&str]) -> Vec<String> {
    let Some(json) = json else { return Vec::new() };
    if let Some(strings) = json.as_array() {
        if strings.iter().all(|s| s.is_string()) {
            return strings
                .iter()
                .filter_map(|s| s.as_str().map(str::to_string))
                .collect();
        }
        return strings
            .iter()
            .flat_map(|v| text_values(&Some(v.clone()), keys))
            .collect();
    }
    if let Some(object) = json.as_object() {
        for key in keys {
            if let Some(value) = object.get(*key).and_then(|v| v.as_str()) {
                let text = value.trim().to_string();
                if !text.is_empty() {
                    return vec![text];
                }
            }
        }
        for key in [
            "items", "history", "clips", "entries", "records", "data", "values",
        ] {
            let Some(nested) = object.get(key) else {
                continue;
            };
            let found = text_values(&Some(nested.clone()), keys);
            if !found.is_empty() {
                return found;
            }
        }
        return object
            .values()
            .flat_map(|v| text_values(&Some(v.clone()), keys))
            .collect();
    }
    Vec::new()
}

/// Minimal RFC 4180 reader for an export with a header row.
fn parse_csv(text: &str) -> Vec<String> {
    let records = csv_records(text);
    let Some(header) = records.first() else {
        return Vec::new();
    };
    let columns: Vec<String> = split_csv(header)
        .iter()
        .map(|c| c.trim().to_lowercase())
        .collect();
    let Some(index) = columns
        .iter()
        .position(|c| RAYCAST_COLUMNS.contains(&c.as_str()) || c == "clipboardtext")
    else {
        return Vec::new();
    };
    records
        .iter()
        .skip(1)
        .filter_map(|record| {
            let cells = split_csv(record);
            cells
                .get(index)
                .map(|v| v.trim().to_string())
                .filter(|v| !v.is_empty())
        })
        .collect()
}

/// One element per record, split only on unquoted line breaks — a quoted
/// field may keep its embedded newlines. A leading BOM is not whitespace
/// and would otherwise poison the header's first column.
fn csv_records(text: &str) -> Vec<String> {
    let normalized = text.replace("\r\n", "\n");
    let normalized = normalized.strip_prefix('\u{FEFF}').unwrap_or(&normalized);
    let chars: Vec<char> = normalized.chars().collect();
    let mut records = Vec::new();
    let mut record = String::new();
    let mut quoted = false;
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        if quoted {
            record.push(c);
            if c == '"' {
                if i + 1 < chars.len() && chars[i + 1] == '"' {
                    // "" is an escaped quote inside the field: still quoted.
                    record.push('"');
                    i += 1;
                } else {
                    quoted = false;
                }
            }
        } else if c == '"' {
            quoted = true;
            record.push(c);
        } else if c == '\n' {
            records.push(std::mem::take(&mut record));
        } else {
            record.push(c);
        }
        i += 1;
    }
    records.push(record);
    records
        .into_iter()
        .filter(|r| !r.trim().is_empty())
        .collect()
}

fn split_csv(line: &str) -> Vec<String> {
    let mut cells = Vec::new();
    let mut current = String::new();
    let mut quoted = false;
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        if quoted {
            if c == '"' {
                match chars.next() {
                    Some('"') => current.push('"'),
                    Some(',') => {
                        // A comma right after the closing quote ends the cell.
                        quoted = false;
                        cells.push(std::mem::take(&mut current));
                    }
                    Some(next) => {
                        quoted = false;
                        current.push(next)
                    }
                    None => quoted = false,
                }
            } else {
                current.push(c);
            }
        } else if c == '"' {
            quoted = true;
        } else if c == ',' {
            cells.push(std::mem::take(&mut current));
        } else {
            current.push(c);
        }
    }
    cells.push(current);
    cells
}
