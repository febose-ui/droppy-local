//! The generic store providers — OpenCode and Antigravity — ported from
//! `AgentStoreReaders.swift`. New providers join by copying this shape.

use crate::model::{AgentSession, Tool};
use crate::text::{clean_prompt, clean_reply};
use serde_json::{Map, Value};
use std::path::{Path, PathBuf};

fn number(value: Option<&Value>) -> Option<f64> {
    match value? {
        Value::Number(n) => n.as_f64(),
        Value::String(s) => s.parse().ok(),
        _ => None,
    }
}
fn truthy(value: Option<&Value>) -> bool {
    match value {
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_f64() != Some(0.0),
        Some(Value::String(s)) => s == "1" || s.eq_ignore_ascii_case("true"),
        _ => false,
    }
}

pub mod opencode {
    use super::*;

    pub fn database(home: &Path) -> PathBuf {
        home.join(".local/share/opencode/opencode.db")
    }
    /// A turn left open longer than this is a crashed run, not a working one.
    pub const STALE_AFTER: f64 = 10.0 * 60.0;

    pub fn query(since: f64) -> String {
        let ms = (since * 1000.0) as i64;
        format!(
            "SELECT s.id AS id, s.title AS title, s.directory AS directory, s.time_created AS created, s.time_updated AS updated, \
            (SELECT json_extract(m.data, '$.role') = 'assistant' AND json_extract(m.data, '$.time.completed') IS NULL \
             FROM message m WHERE m.session_id = s.id ORDER BY m.time_created DESC LIMIT 1) AS open, \
            (SELECT json_extract(m.data, '$.error') IS NOT NULL \
             FROM message m WHERE m.session_id = s.id AND json_extract(m.data, '$.role') = 'assistant' ORDER BY m.time_created DESC LIMIT 1) AS failed, \
            (SELECT json_extract(p.data, '$.tool') FROM part p WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'tool' \
             ORDER BY p.time_created DESC LIMIT 1) AS tool, \
            (SELECT json_extract(p.data, '$.state.status') FROM part p WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'tool' \
             ORDER BY p.time_created DESC LIMIT 1) AS toolStatus, \
            (SELECT coalesce(json_extract(p.data, '$.state.input.filePath'), json_extract(p.data, '$.state.input.path')) FROM part p \
             WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'tool' ORDER BY p.time_created DESC LIMIT 1) AS file, \
            (SELECT substr(json_extract(p.data, '$.text'), 1, 400) FROM part p JOIN message m ON m.id = p.message_id \
             WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'text' AND json_extract(m.data, '$.role') = 'assistant' \
             ORDER BY p.time_created DESC LIMIT 1) AS reply \
            FROM session s WHERE s.parent_id IS NULL AND s.time_archived IS NULL AND s.time_updated >= {ms} \
            ORDER BY s.time_updated DESC LIMIT 20;"
        )
    }

    pub fn sessions(rows: &[Map<String, Value>], now: f64, done_for: f64) -> Vec<AgentSession> {
        rows.iter()
            .filter_map(|row| {
                let id = row.get("id")?.as_str()?;
                let updated = number(row.get("updated"))? / 1000.0;
                let created = number(row.get("created"))
                    .map(|c| c / 1000.0)
                    .unwrap_or(updated);
                let is_working =
                    number(row.get("open")) == Some(1.0) && now - updated < STALE_AFTER;
                if !is_working && now - updated >= done_for {
                    return None;
                }
                let directory = row.get("directory").and_then(Value::as_str);
                let project = directory
                    .and_then(|d| Path::new(d).file_name())
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_else(|| "OpenCode".to_string());
                let title = row
                    .get("title")
                    .and_then(Value::as_str)
                    .and_then(clean_prompt);
                let reply = row
                    .get("reply")
                    .and_then(Value::as_str)
                    .and_then(|r| clean_reply(r, 180));
                Some(AgentSession {
                    id: format!("opencode-{id}"),
                    tool: Tool::Opencode,
                    project: project.clone(),
                    task: title
                        .filter(|t| !is_placeholder(t))
                        .unwrap_or_else(|| format!("Working in {project}")),
                    activity: if is_working {
                        Some(activity(
                            row.get("tool").and_then(Value::as_str),
                            row.get("toolStatus").and_then(Value::as_str),
                            row.get("file").and_then(Value::as_str),
                        ))
                    } else {
                        None
                    },
                    is_working,
                    started_at: created,
                    status_since: updated,
                    native_session_id: Some(id.to_string()),
                    failed: !is_working && number(row.get("failed")) == Some(1.0),
                    repo_path: directory.map(str::to_string),
                    last_reply: reply,
                    ..Default::default()
                })
            })
            .collect()
    }

    /// "Running a command", "Editing checkout.ts", "Reading api.ts", "Searching".
    fn activity(tool: Option<&str>, status: Option<&str>, file: Option<&str>) -> String {
        let (Some(status), Some(tool)) = (status, tool.map(str::to_lowercase)) else {
            return "Thinking".to_string();
        };
        if status != "running" && status != "pending" {
            return "Thinking".to_string();
        }
        let name = file
            .and_then(|f| Path::new(f).file_name())
            .map(|n| n.to_string_lossy().into_owned());
        match tool.as_str() {
            "bash" => "Running a command".to_string(),
            "edit" | "write" | "patch" | "multiedit" => name
                .map(|n| format!("Editing {n}"))
                .unwrap_or_else(|| "Editing".to_string()),
            "read" => name
                .map(|n| format!("Reading {n}"))
                .unwrap_or_else(|| "Reading".to_string()),
            "grep" | "glob" | "list" | "codesearch" => "Searching".to_string(),
            "webfetch" | "websearch" => "Reading the web".to_string(),
            "todowrite" | "todoread" => "Planning".to_string(),
            "task" => "Running a subagent".to_string(),
            other => format!("Using {other}"),
        }
    }

    /// OpenCode names a fresh session "New session - 2026-11-11T…" until the model titles it.
    fn is_placeholder(title: &str) -> bool {
        let lower = title.to_lowercase();
        lower.starts_with("new session") || lower.starts_with("child session")
    }
}

pub mod antigravity {
    use super::*;

    pub fn database(home: &Path) -> PathBuf {
        home.join(".gemini/antigravity/conversation_summaries.db")
    }
    /// A conversation stuck "running" this long after its last change has stopped.
    pub const STALE_AFTER: f64 = 15.0 * 60.0;

    pub fn query(since: f64) -> String {
        format!(
            "SELECT conversation_id AS id, title, preview, status, not_fully_idle AS busy, killed, \
            last_modified_time AS modified, last_user_input_time AS asked, workspace_uris AS workspaces \
            FROM conversation_summaries WHERE parent_conversation_id = '' AND last_modified_time >= '{}' \
            ORDER BY last_modified_time DESC LIMIT 20;",
            stamp(since)
        )
    }

    pub fn sessions(rows: &[Map<String, Value>], now: f64, done_for: f64) -> Vec<AgentSession> {
        rows.iter()
            .filter_map(|row| {
                let id = row.get("id")?.as_str()?;
                let modified = date(row.get("modified"))?;
                let status = row
                    .get("status")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_uppercase();
                let killed = truthy(row.get("killed"));
                let busy = truthy(row.get("busy"))
                    || (!status.is_empty()
                        && !status.ends_with("IDLE")
                        && !status.contains("DONE")
                        && !status.contains("ERROR"));
                let is_working = busy && !killed && now - modified < STALE_AFTER;
                if !is_working && now - modified >= done_for {
                    return None;
                }
                let path = workspace(row.get("workspaces").and_then(Value::as_str));
                // Throwaway workspaces (tests, one-off CLI runs) aren't anyone's work.
                if let Some(p) = &path {
                    if p.starts_with("/private/var/folders/")
                        || p.starts_with("/var/folders/")
                        || p.starts_with("/tmp/")
                    {
                        return None;
                    }
                }
                let project = path
                    .as_deref()
                    .and_then(|p| Path::new(p).file_name())
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_else(|| "Antigravity".to_string());
                let title = row
                    .get("title")
                    .and_then(Value::as_str)
                    .and_then(clean_prompt)
                    .or_else(|| {
                        row.get("preview")
                            .and_then(Value::as_str)
                            .and_then(clean_prompt)
                    });
                let asked = date(row.get("asked"));
                Some(AgentSession {
                    id: format!("antigravity-{id}"),
                    tool: Tool::Antigravity,
                    project: project.clone(),
                    task: title.unwrap_or_else(|| format!("Working in {project}")),
                    activity: if is_working {
                        Some("Working".to_string())
                    } else {
                        None
                    },
                    is_working,
                    started_at: asked.unwrap_or(modified),
                    status_since: if is_working {
                        asked.unwrap_or(modified)
                    } else {
                        modified
                    },
                    native_session_id: Some(id.to_string()),
                    failed: !is_working && status.contains("ERROR"),
                    stopped: killed,
                    repo_path: path,
                    ..Default::default()
                })
            })
            .collect()
    }

    /// The first `file://` workspace in its JSON list, as a path.
    fn workspace(raw: Option<&str>) -> Option<String> {
        let list: Vec<String> = serde_json::from_str(raw?).ok()?;
        let first = list.first()?;
        let path = first.strip_prefix("file://")?;
        let path = percent_decode(path);
        Some(if path.len() > 1 && path.ends_with('/') {
            path[..path.len() - 1].to_string()
        } else {
            path
        })
    }

    fn percent_decode(raw: &str) -> String {
        let mut out = String::with_capacity(raw.len());
        let bytes = raw.as_bytes();
        let mut i = 0;
        while i < bytes.len() {
            if bytes[i] == b'%' && i + 2 < bytes.len() {
                if let Ok(v) = u8::from_str_radix(&raw[i + 1..i + 3], 16) {
                    out.push(v as char);
                    i += 3;
                    continue;
                }
            }
            out.push(bytes[i] as char);
            i += 1;
        }
        out
    }

    /// "2026-11-10 12:19:26.450792+00:00", the format it stores.
    fn date(value: Option<&Value>) -> Option<f64> {
        let text = value?.as_str()?;
        if text.len() < 19 {
            return None;
        }
        let format = time::format_description::parse_borrowed::<2>(
            "[year]-[month]-[day] [hour]:[minute]:[second]",
        )
        .ok()?;
        let base = time::PrimitiveDateTime::parse(&text[..19], &format)
            .ok()?
            .assume_utc();
        let mut offset_secs = 0.0;
        if text.len() >= 25 {
            let tail = &text[text.len() - 6..];
            if let Some(sign) = tail.strip_prefix(['+', '-']) {
                if let Some((h, m)) = sign.split_once(':') {
                    let sign = if tail.starts_with('-') { -1.0 } else { 1.0 };
                    offset_secs = -sign
                        * (h.parse::<f64>().unwrap_or(0.0) * 3600.0
                            + m.parse::<f64>().unwrap_or(0.0) * 60.0);
                }
            }
        }
        Some(base.unix_timestamp() as f64 + offset_secs)
    }

    fn stamp(date: f64) -> String {
        let format = time::format_description::parse_borrowed::<2>(
            "[year]-[month]-[day] [hour]:[minute]:[second]",
        )
        .unwrap();
        time::OffsetDateTime::from_unix_timestamp(date as i64)
            .map(|t| t.format(&format).unwrap())
            .unwrap_or_default()
    }
}
