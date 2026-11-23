//! Read-only SQLite rows, in-process — this replaces `SQLiteJSON`'s
//! `/usr/bin/sqlite3 -json` subprocess entirely. A query that cost a spawned
//! process plus a JSON parse now costs a prepared statement.
//!
//! Read-only: opened `READ_ONLY` with a 1 s busy timeout; if that can't open
//! the file (no `-shm` beside a WAL database, say) it retries `immutable=1`,
//! which reads the main file only — same fallback the Swift side uses.

use rusqlite::{Connection, OpenFlags};
use serde_json::{Map, Value};
use std::path::Path;

pub fn rows(database: &Path, query: &str) -> Vec<Map<String, Value>> {
    try_rows(database, query).unwrap_or_default()
}

/// `None` when the query itself fails, so the caller can retry with less —
/// the signal `readT3`'s live-columns fallback needs.
pub fn try_rows(database: &Path, query: &str) -> Option<Vec<Map<String, Value>>> {
    if let Some(rows) = run(database, query, OpenFlags::SQLITE_OPEN_READ_ONLY) {
        return Some(rows);
    }
    let uri = format!("file:{}?immutable=1", database.to_string_lossy());
    run(
        Path::new(&uri),
        query,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_URI,
    )
}

fn run(database: &Path, query: &str, flags: OpenFlags) -> Option<Vec<Map<String, Value>>> {
    let conn = Connection::open_with_flags(database, flags).ok()?;
    conn.busy_timeout(std::time::Duration::from_secs(1)).ok()?;
    let mut stmt = conn.prepare(query).ok()?;
    let names: Vec<String> = stmt.column_names().iter().map(|s| s.to_string()).collect();
    let mut out = Vec::new();
    let mut it = stmt.query([]).ok()?;
    while let Some(row) = it.next().ok()? {
        let mut object = Map::with_capacity(names.len());
        for (i, name) in names.iter().enumerate() {
            let value = match row.get_ref(i).ok()? {
                rusqlite::types::ValueRef::Null => Value::Null,
                rusqlite::types::ValueRef::Integer(n) => Value::from(n),
                rusqlite::types::ValueRef::Real(f) => Value::from(f),
                rusqlite::types::ValueRef::Text(t) => {
                    Value::from(String::from_utf8_lossy(t).into_owned())
                }
                rusqlite::types::ValueRef::Blob(b) => {
                    Value::from(String::from_utf8_lossy(b).into_owned())
                }
            };
            object.insert(name.clone(), value);
        }
        out.push(object);
    }
    Some(out)
}
