//! `NotesDatabase` — the on-disk notes store, in-process via `rusqlite`
//! (no `sqlite3` subprocess). One row per note: a few sort/query columns
//! plus the whole note as JSON. Writes only touch rows that changed.
//!
//! Port notes: Swift's serial-queue write loop becomes plain synchronous
//! calls — the owner serializes naturally. `save` diffing is identical:
//! `saved` holds each row's last-good bytes; an unencodable note keeps its
//! previous bytes rather than looking like a deletion.

use crate::notedates::Moment;
use rusqlite::{params, Connection};
use std::collections::{HashMap, HashSet};

/// Apple reference-date epoch (2001-01-01) → unix seconds offset.
const REFDATE: f64 = 978_307_200.0;
/// The "no birthday" marker: 2001-01-01T00:00:00Z.
/// The "no birthday" marker: 2001-01-01T00:00:00Z.
pub fn refdate_moment() -> Moment {
    Moment::from_unix_timestamp(978_307_200).unwrap_or(Moment::UNIX_EPOCH)
}

pub const LEGACY_KEY: &str = "islandNotes.v1";
pub const IMPORTED_MARKER: &str = "imported.islandNotes.v1";

/// The note shape stored in `data` — all fields optional on read so a
/// damaged value can't drop the row, mirroring `IslandNote`'s decoder.
#[derive(Clone, Debug, PartialEq)]
pub struct StoredNote {
    pub id: String,
    pub text: String,
    pub is_important: bool,
    pub is_completed: bool,
    /// Unix seconds; the stored JSON keeps reference-date seconds like
    /// Foundation's encoder, converted on the way in and out.
    pub created_at: Moment,
    pub completed_at: Option<Moment>,
    pub due_at: Option<Moment>,
    pub due_has_time: bool,
    pub body: String,
    pub sort_index: f64,
}

impl Default for StoredNote {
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
            body: String::new(),
            sort_index: 0.0,
        }
    }
}

impl StoredNote {
    /// Lenient decode: every field optional with the Swift defaults.
    /// `createdAt` absent → reference-date 0 (2001), the "no birthday" case.
    pub fn decode(data: &[u8]) -> Option<Self> {
        let v: serde_json::Value = serde_json::from_slice(data).ok()?;
        let o = v.as_object()?;
        let num = |k: &str| o.get(k).and_then(|x| x.as_f64());
        let str_ = |k: &str| o.get(k).and_then(|x| x.as_str()).map(str::to_string);
        let bool_ = |k: &str| o.get(k).and_then(|x| x.as_bool());
        let moment = |k: &str| {
            num(k)
                .and_then(|s| Moment::from_unix_timestamp_nanos(((s + REFDATE) * 1e9) as i128).ok())
        };
        Some(Self {
            id: str_("id").unwrap_or_else(uuid_v4),
            text: str_("text").unwrap_or_default(),
            is_important: bool_("isImportant").unwrap_or(false),
            is_completed: bool_("isCompleted").unwrap_or(false),
            created_at: moment("createdAt").unwrap_or_else(refdate_moment),
            completed_at: moment("completedAt"),
            due_at: moment("dueAt"),
            due_has_time: bool_("dueHasTime").unwrap_or(true),
            body: str_("body").unwrap_or_default(),
            sort_index: num("sortIndex").unwrap_or(0.0),
        })
    }

    /// sortedKeys-style JSON: reference-date seconds for dates.
    pub fn encode(&self) -> Option<Vec<u8>> {
        if !self.sort_index.is_finite() {
            return None;
        }
        let ref_secs =
            |m: Moment| (m - Moment::UNIX_EPOCH).whole_nanoseconds() as f64 / 1e9 - REFDATE;
        let mut o = serde_json::Map::new();
        o.insert("id".into(), self.id.clone().into());
        o.insert("text".into(), self.text.clone().into());
        o.insert("isImportant".into(), self.is_important.into());
        o.insert("isCompleted".into(), self.is_completed.into());
        o.insert("createdAt".into(), ref_secs(self.created_at).into());
        if let Some(c) = self.completed_at {
            o.insert("completedAt".into(), ref_secs(c).into());
        }
        if let Some(d) = self.due_at {
            o.insert("dueAt".into(), ref_secs(d).into());
        }
        o.insert("dueHasTime".into(), self.due_has_time.into());
        o.insert("body".into(), self.body.clone().into());
        o.insert("sortIndex".into(), self.sort_index.into());
        serde_json::to_vec(&serde_json::Value::Object(o)).ok()
    }
}

fn uuid_v4() -> String {
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::time::{SystemTime, UNIX_EPOCH};
    static SEQ: AtomicU64 = AtomicU64::new(0);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let rand = nanos
        ^ ((std::process::id() as u128) << 64)
        ^ ((SEQ.fetch_add(1, Ordering::Relaxed) as u128) << 16);
    format!(
        "{:08x}-{:04x}-4{:03x}-{:04x}-{:012x}",
        rand as u32,
        (rand >> 32) as u16,
        (rand >> 48) as u16,
        ((rand >> 64) as u16) | 0x8000,
        (rand >> 80) as u64 & 0xffffffffffff
    )
}

#[derive(Debug, PartialEq)]
pub enum ImportResult {
    AlreadyImported,
    NothingToImport,
    Imported {
        count: usize,
        backup: Option<String>,
    },
    Failed,
}

impl ImportResult {
    pub fn imported_count(&self) -> Option<usize> {
        match self {
            Self::Imported { count, .. } => Some(*count),
            _ => None,
        }
    }
}

/// The database. `url` keeps the file path for backup placement.
pub struct NotesDb {
    conn: Connection,
    /// What each row holds now, so a save writes only the differences.
    saved: HashMap<String, Vec<u8>>,
    folder: String,
}

impl NotesDb {
    /// Open or create: WAL, 2s busy timeout, folder 0700 / files 0600.
    pub fn open(path: &str) -> Option<Self> {
        let folder = std::path::Path::new(path)
            .parent()?
            .to_string_lossy()
            .to_string();
        std::fs::create_dir_all(&folder).ok()?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o700));
        }
        let conn = Connection::open(path).ok()?;
        conn.busy_timeout(std::time::Duration::from_secs(2)).ok()?;
        conn.execute_batch(
            "PRAGMA journal_mode=WAL;
             CREATE TABLE IF NOT EXISTS notes(
               id TEXT PRIMARY KEY, sort_index REAL NOT NULL DEFAULT 0, created_at REAL, due_at REAL,
               completed_at REAL, is_completed INTEGER NOT NULL DEFAULT 0, data TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);",
        ).ok()?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            for suffix in ["", "-wal", "-shm"] {
                let _ = std::fs::set_permissions(
                    format!("{path}{suffix}"),
                    std::fs::Permissions::from_mode(0o600),
                );
            }
        }
        Some(Self {
            conn,
            saved: HashMap::new(),
            folder,
        })
    }

    /// Every note, in saved order. A row that doesn't decode is skipped but
    /// stays in the file untouched.
    pub fn load_all(&mut self) -> Vec<StoredNote> {
        let mut notes = Vec::new();
        let mut stmt = match self
            .conn
            .prepare("SELECT id, data FROM notes ORDER BY sort_index, created_at")
        {
            Ok(s) => s,
            Err(_) => return notes,
        };
        let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)));
        let Ok(rows) = rows else { return notes };
        for row in rows.flatten() {
            if let Some(note) = StoredNote::decode(row.1.as_bytes()) {
                self.saved.insert(row.0, row.1.into_bytes());
                notes.push(note);
            }
        }
        notes
    }

    pub fn meta(&self, key: &str) -> Option<String> {
        self.conn
            .query_row("SELECT value FROM meta WHERE key = ?1", params![key], |r| {
                r.get(0)
            })
            .ok()
    }

    /// Writes the differences from the last save; the list's order becomes
    /// `sort_index` order.
    pub fn save(&mut self, notes: &[StoredNote]) {
        self.write(notes, None);
    }

    /// Upserts changed notes and deletes missing ones in one transaction.
    /// Returns false when the transaction rolled back.
    pub fn write(&mut self, notes: &[StoredNote], meta: Option<(&str, &str)>) -> bool {
        let mut next: HashMap<String, Vec<u8>> = HashMap::new();
        let mut changed: Vec<&StoredNote> = Vec::new();
        for note in notes {
            let data = match note.encode() {
                Some(d) => d,
                None => match self.saved.get(&note.id) {
                    // An unencodable value must not look like a deletion:
                    // keep the last good bytes until the note is repaired.
                    Some(prev) => {
                        next.insert(note.id.clone(), prev.clone());
                        continue;
                    }
                    None => continue,
                },
            };
            if self.saved.get(&note.id) != Some(&data) {
                changed.push(note)
            }
            next.insert(note.id.clone(), data);
        }
        let removed: Vec<String> = self
            .saved
            .keys()
            .filter(|k| !next.contains_key(*k))
            .cloned()
            .collect();
        if changed.is_empty() && removed.is_empty() && meta.is_none() {
            return true;
        }

        let tx = match self.conn.transaction() {
            Ok(t) => t,
            Err(_) => return false,
        };
        let mut ok = true;
        for note in &changed {
            let data = next.get(&note.id).cloned().unwrap_or_default();
            ok &= tx.execute(
                "INSERT INTO notes(id, sort_index, created_at, due_at, completed_at, is_completed, data) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7)
                 ON CONFLICT(id) DO UPDATE SET sort_index = excluded.sort_index, created_at = excluded.created_at,
                   due_at = excluded.due_at, completed_at = excluded.completed_at, is_completed = excluded.is_completed, data = excluded.data",
                params![
                    note.id, note.sort_index, epoch(note.created_at),
                    note.due_at.map(epoch), note.completed_at.map(epoch),
                    note.is_completed as i64, String::from_utf8_lossy(&data).to_string()
                ],
            ).is_ok();
        }
        for id in &removed {
            ok &= tx
                .execute("DELETE FROM notes WHERE id = ?1", params![id])
                .is_ok();
        }
        if let Some((k, v)) = meta {
            ok &= tx
                .execute(
                    "INSERT OR REPLACE INTO meta(key, value) VALUES(?1, ?2)",
                    params![k, v],
                )
                .is_ok();
        }
        if !ok {
            let _ = tx.rollback();
            return false;
        }
        if tx.commit().is_err() {
            return false;
        }
        self.saved = next;
        true
    }

    /// `islandNotes.v1` comes in once: the marker is written in the same
    /// transaction as the notes, so a failure retries next launch.
    /// `legacy` is the old preference blob (None = nothing stored).
    pub fn import_legacy(&mut self, legacy: Option<&[u8]>, now: Moment) -> ImportResult {
        if self.meta(IMPORTED_MARKER).is_some() {
            return ImportResult::AlreadyImported;
        }
        let stamp = iso8601(now);
        let data = match legacy {
            Some(d) if !d.is_empty() => d,
            _ => {
                let current = self.current_notes();
                return if self.write(&current, Some((IMPORTED_MARKER, &stamp))) {
                    ImportResult::NothingToImport
                } else {
                    ImportResult::Failed
                };
            }
        };
        let backup = self.write_backup(data, now);
        let legacy_notes = decode_legacy(data, now, &uuid_v4);
        let mut merged = self.current_notes();
        let known: HashSet<String> = merged.iter().map(|n| n.id.clone()).collect();
        merged.extend(
            legacy_notes
                .iter()
                .filter(|n| !known.contains(&n.id))
                .cloned(),
        );
        if self.write(&merged, Some((IMPORTED_MARKER, &stamp))) {
            ImportResult::Imported {
                count: legacy_notes.len(),
                backup,
            }
        } else {
            ImportResult::Failed
        }
    }

    /// Old notes one by one, so a damaged entry can't take the rest with it.
    fn current_notes(&self) -> Vec<StoredNote> {
        let mut notes = Vec::new();
        if let Ok(mut stmt) = self
            .conn
            .prepare("SELECT data FROM notes ORDER BY sort_index, created_at")
        {
            if let Ok(rows) = stmt.query_map([], |r| r.get::<_, String>(0)) {
                for row in rows.flatten() {
                    if let Some(n) = StoredNote::decode(row.as_bytes()) {
                        notes.push(n)
                    }
                }
            }
        }
        notes
    }

    fn write_backup(&self, data: &[u8], now: Moment) -> Option<String> {
        let stamp = format!(
            "{:04}{:02}{:02}-{:02}{:02}{:02}",
            now.year(),
            now.month() as u8,
            now.day(),
            now.hour(),
            now.minute(),
            now.second()
        );
        let file = format!("{}/notes-v1-backup-{stamp}.json", self.folder);
        std::fs::write(&file, data).ok()?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600));
        }
        Some(file)
    }
}

fn epoch(m: Moment) -> f64 {
    (m - Moment::UNIX_EPOCH).whole_nanoseconds() as f64 / 1e9
}

fn iso8601(m: Moment) -> String {
    m.format(&time::format_description::well_known::Iso8601::DEFAULT)
        .unwrap_or_default()
}

/// Old notes one by one, so a damaged entry can't take the rest with it.
/// An entry that won't decode still keeps its text if it has any.
pub fn decode_legacy(data: &[u8], now: Moment, new_id: &dyn Fn() -> String) -> Vec<StoredNote> {
    let Ok(serde_json::Value::Array(array)) = serde_json::from_slice::<serde_json::Value>(data)
    else {
        return Vec::new();
    };
    let count = array.len();
    let mut seen = HashSet::new();
    array
        .into_iter()
        .enumerate()
        .filter_map(|(offset, element)| {
            let mut note = if element.is_object() {
                let item = serde_json::to_vec(&element).ok()?;
                StoredNote::decode(&item)
                    .filter(|n| !n.text.is_empty())
                    .or_else(|| {
                        let text = element.get("text")?.as_str()?.to_string();
                        (!text.is_empty()).then(|| StoredNote {
                            text,
                            ..Default::default()
                        })
                    })
            } else {
                None
            }?;
            // A duplicate legacy id must not overwrite a different note.
            if !seen.insert(note.id.clone()) {
                note.id = new_id();
                seen.insert(note.id.clone());
            }
            note.sort_index = offset as f64;
            // Keep the old list's order for notes that never had a creation time.
            if note.created_at == refdate_moment() {
                note.created_at = now - time::Duration::seconds((count - offset) as i64);
            }
            Some(note)
        })
        .collect()
}
