//! `DevinAgentReader` ported. `~/.local/share/devin/cli/sessions.db` rows plus
//! `session_locks/<id>.lock` pids for liveness and `live_row_times` for
//! in-flight work — including the pass-14 recycled-pid guard.

use crate::model::{AgentSession, Tool};
use crate::sys;
use crate::text::clean_prompt;
use serde_json::{Map, Value};
use std::path::{Path, PathBuf};

pub fn database(home: &Path) -> PathBuf {
    home.join(".local/share/devin/cli/sessions.db")
}
pub fn locks_directory(home: &Path) -> PathBuf {
    home.join(".local/share/devin/cli/session_locks")
}

/// Sessions touched since `since`, plus any with a live row — a command can
/// run longer than the activity horizon without new rows.
pub fn query(since: f64) -> String {
    format!(
        "SELECT s.id AS id, s.title AS title, s.working_directory AS directory, s.model AS model, \
        s.created_at AS created, s.last_activity_at AS updated, \
        (SELECT l.row_key FROM live_row_times l WHERE l.session_id = s.id ORDER BY l.started_at DESC LIMIT 1) AS live, \
        (SELECT l2.started_at FROM live_row_times l2 WHERE l2.session_id = s.id ORDER BY l2.started_at DESC LIMIT 1) AS live_since \
        FROM sessions s \
        WHERE s.hidden = 0 AND (s.last_activity_at >= {} \
          OR EXISTS (SELECT 1 FROM live_row_times l3 WHERE l3.session_id = s.id)) \
        ORDER BY s.last_activity_at DESC LIMIT 20;",
        since as i64
    )
}

pub fn sessions(
    rows: &[Map<String, Value>],
    now: f64,
    done_for: f64,
    home: &Path,
) -> Vec<AgentSession> {
    rows.iter()
        .filter_map(|row| {
            let id = row.get("id")?.as_str()?;
            let updated = number(row.get("updated"))?;
            let lock = lock(id, home)?;
            if !sys::is_alive(lock.0) {
                return None;
            }
            // Locks outlive their processes, and macOS recycles pid numbers. A
            // process that started well after the lock was written is a different
            // program wearing the dead owner's number — not the session.
            if let Some(started) = sys::proc_started(lock.0) {
                if started - lock.1 > 60.0 {
                    return None;
                }
            }
            let live_key = row.get("live").and_then(Value::as_str);
            let is_working = live_key.is_some();
            if !is_working && now - updated >= done_for {
                return None;
            }
            let directory = row
                .get("directory")
                .and_then(Value::as_str)
                .filter(|d| !d.is_empty());
            let project = directory
                .and_then(|d| Path::new(d).file_name())
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_else(|| "Devin".to_string());
            let task = row
                .get("title")
                .and_then(Value::as_str)
                .and_then(clean_prompt)
                .unwrap_or_else(|| format!("Working in {project}"));
            let created = number(row.get("created")).unwrap_or(updated);
            let live_since = row
                .get("live_since")
                .and_then(Value::as_str)
                .and_then(iso_date);
            Some(AgentSession {
                id: format!("devin-{id}"),
                tool: Tool::Devin,
                project,
                task,
                activity: if is_working {
                    Some(activity(live_key))
                } else {
                    None
                },
                is_working,
                started_at: created,
                status_since: if is_working {
                    live_since.unwrap_or(updated)
                } else {
                    updated
                },
                native_session_id: Some(id.to_string()),
                process_id: Some(lock.0),
                repo_path: directory.map(str::to_string),
                last_activity_at: Some(updated),
                ..Default::default()
            })
        })
        .collect()
}

/// The lock's pid and last-write time. Session ids are CLI-assigned codenames;
/// stay on the filename so a hostile id can't escape the locks directory.
fn lock(id: &str, home: &Path) -> Option<(i32, f64)> {
    if id.is_empty() || id.contains('/') || id.contains("..") {
        return None;
    }
    let path = locks_directory(home).join(format!("{id}.lock"));
    let pid: i32 = std::fs::read_to_string(&path).ok()?.trim().parse().ok()?;
    if pid <= 0 {
        return None;
    }
    let modified = sys::modified(&path).unwrap_or(0.0);
    Some((pid, modified))
}

/// "tool:exec:0#b1f7b4" → "Running a command"; "text:…" → "Writing a reply".
fn activity(live_key: Option<&str>) -> String {
    let Some(key) = live_key else {
        return "Working".to_string();
    };
    let mut parts = key.split(':');
    match parts.next() {
        Some("tool") => match parts.next().unwrap_or("") {
            "exec" => "Running a command".to_string(),
            "edit" | "write" | "notebook_edit" => "Editing".to_string(),
            "read" => "Reading".to_string(),
            "grep" | "find_file_by_name" => "Searching".to_string(),
            "web_search" | "webfetch" => "Searching the web".to_string(),
            "run_subagent" | "read_subagent" => "Running a subagent".to_string(),
            "todo_write" | "todo_read" => "Planning".to_string(),
            "mcp_call_tool" => "Using a tool".to_string(),
            "" => "Using a tool".to_string(),
            name => format!("Using {}", name.replace('_', " ")),
        },
        Some("text") => "Writing a reply".to_string(),
        Some("thought") => "Thinking".to_string(),
        _ => "Working".to_string(),
    }
}

/// "2026-11-22T18:08:04.884834+00:00" — the format live_row_times stores.
fn iso_date(raw: &str) -> Option<f64> {
    let format = time::format_description::parse_borrowed::<2>(
        "[year]-[month]-[day]T[hour]:[minute]:[second][optional [.[subsecond digits:1+]]][offset_hour sign:mandatory]:[offset_minute]").ok()?;
    time::OffsetDateTime::parse(raw, &format)
        .ok()
        .map(|t| t.unix_timestamp() as f64)
}

fn number(value: Option<&Value>) -> Option<f64> {
    match value? {
        Value::Number(n) => n.as_f64(),
        Value::String(s) => s.parse().ok(),
        _ => None,
    }
}
