//! `readT3`/`t3Sessions` ported — `~/.t3/userdata/statev2.sqlite`, in-process.
//! A thread counts while its latest run is unfinished, and for 15 minutes after.

use crate::model::{AgentSession, ReplayKind, ReplayStep, Tool};
use crate::text::{clean_prompt, clean_reply, command_words, redact, short_title, tool_words};
use serde_json::{Map, Value};
use std::path::{Path, PathBuf};

pub const FINISHED: &[&str] = &["completed", "cancelled", "failed", "interrupted"];
/// A Codex session has no process record, so one counts as around until its
/// log has been quiet this long. Shared horizon for "done for" too.
pub const QUIET_LIMIT: f64 = 15.0 * 60.0;

pub fn database(home: &Path) -> PathBuf {
    home.join(".t3/userdata/statev2.sqlite")
}

/// The 24-hour run feed. The `LIMIT 60` lives inside the `r` subquery so only
/// the rows actually shown pay for the per-row enrichment (pass 15).
/// Verbatim `t3Query` — when the live columns fail, the caller retries with
/// NULLs, the same fallback `readT3` uses.
pub fn query(since: f64, live_columns: &str) -> String {
    format!(
        "SELECT r.thread_id AS id, r.status AS status, r.provider AS provider, r.requested_at AS requested, \
        r.completed_at AS completed, t.title AS title, t.created_at AS created, p.title AS project, p.workspace_root AS root, \
        (SELECT json_extract(m.payload_json, '$.text') FROM orchestration_v2_projection_messages m \
         WHERE m.run_id = r.run_id AND m.role = 'user' ORDER BY m.created_at DESC LIMIT 1) AS prompt, \
        (SELECT json_extract(pt.payload_json, '$.nativeThreadRef.nativeId') FROM orchestration_v2_projection_provider_threads pt \
         WHERE pt.thread_id = r.thread_id AND pt.provider = r.provider ORDER BY pt.updated_at DESC LIMIT 1) AS nativeID, \
        {live_columns} \
        FROM (SELECT run_id, thread_id, status, provider, requested_at, completed_at \
          FROM orchestration_v2_projection_runs \
          WHERE requested_at >= '{since}' \
          ORDER BY requested_at DESC LIMIT 60) r \
        JOIN orchestration_v2_projection_threads t ON t.thread_id = r.thread_id AND t.deleted_at IS NULL \
        LEFT JOIN projection_projects p ON p.project_id = t.project_id \
        ORDER BY r.requested_at DESC;",
        since = iso_stamp(since),
        live_columns = live_columns
    )
}

/// T3 added the live tables later than the rest; without them the plain run
/// read still works — `readT3`'s documented fallback.
pub const NULL_LIVE_COLUMNS: &str =
    "NULL AS item, NULL AS waiting, NULL AS last, NULL AS reply, NULL AS steps";

/// The live run's current step, open request, newest update, assistant reply
/// and recent turn items — verbatim `t3LiveColumns`.
pub const LIVE_COLUMNS: &str = "\
        CASE WHEN r.completed_at IS NULL THEN (SELECT json_object('type', i.type, 'status', i.status, \
          'title', substr(coalesce(json_extract(i.payload_json, '$.title'), ''), 1, 200), \
          'input', CASE WHEN json_type(i.payload_json, '$.input') = 'text' THEN substr(json_extract(i.payload_json, '$.input'), 1, 300) END, \
          'file', coalesce(json_extract(i.payload_json, '$.changes[0].path'), json_extract(i.payload_json, '$.fileName')), \
          'op', json_extract(i.payload_json, '$.changes[0].operation'), 'at', i.updated_at) \
          FROM orchestration_v2_projection_turn_items i WHERE i.run_id = r.run_id AND i.type NOT IN ('todo_list', 'checkpoint', 'notification', 'system_notice') \
          ORDER BY (i.status = 'running') DESC, i.ordinal DESC LIMIT 1) END AS item, \
        CASE WHEN r.completed_at IS NULL THEN (SELECT q.kind FROM orchestration_v2_projection_runtime_requests q \
          WHERE q.thread_id = r.thread_id AND q.status = 'open' \
          ORDER BY q.created_at DESC LIMIT 1) END AS waiting, \
        CASE WHEN r.completed_at IS NULL THEN (SELECT max(i.updated_at) FROM orchestration_v2_projection_turn_items i \
          WHERE i.run_id = r.run_id) END AS last, \
        (SELECT substr(coalesce(json_extract(m.payload_json, '$.text'), ''), 1, 400) FROM orchestration_v2_projection_messages m \
         WHERE m.run_id = r.run_id AND m.role = 'assistant' ORDER BY m.created_at DESC LIMIT 1) AS reply, \
        (SELECT json_group_array(s) FROM (SELECT json_object('type', i.type, 'status', i.status, \
          'title', substr(coalesce(json_extract(i.payload_json, '$.title'), ''), 1, 200), \
          'input', CASE WHEN json_type(i.payload_json, '$.input') = 'text' THEN substr(json_extract(i.payload_json, '$.input'), 1, 300) END, \
          'file', coalesce(json_extract(i.payload_json, '$.changes[0].path'), json_extract(i.payload_json, '$.fileName')), \
          'op', json_extract(i.payload_json, '$.changes[0].operation'), 'at', i.updated_at) AS s \
          FROM orchestration_v2_projection_turn_items i \
          WHERE i.run_id = r.run_id AND i.type NOT IN ('todo_list', 'checkpoint', 'notification', 'system_notice', 'assistant_message', 'reasoning') \
          ORDER BY i.ordinal DESC LIMIT 6)) AS steps";

fn iso_stamp(since: f64) -> String {
    // ISO8601 with fractional seconds, matching the Swift formatter exactly.
    let format = time::format_description::parse_borrowed::<2>(
        "[year]-[month]-[day]T[hour]:[minute]:[second].[subsecond digits:3]Z",
    )
    .unwrap();
    time::OffsetDateTime::from_unix_timestamp(since as i64)
        .map(|t| t.format(&format).unwrap())
        .unwrap_or_default()
}

/// `readT3`: live columns first, NULL columns when the live tables are absent.
pub fn read(database: &Path, since: f64) -> Vec<Map<String, Value>> {
    crate::sqlite::try_rows(database, &query(since, LIVE_COLUMNS))
        .or_else(|| crate::sqlite::try_rows(database, &query(since, NULL_LIVE_COLUMNS)))
        .unwrap_or_default()
}

struct Run {
    id: String,
    title: Option<String>,
    created: Option<String>,
    root: Option<String>,
    project: Option<String>,
    prompt: Option<String>,
    native_id: Option<String>,
    provider: Option<String>,
    status: Option<String>,
    requested: Option<String>,
    completed: Option<String>,
    item: Option<String>,
    waiting: Option<String>,
    last: Option<String>,
    reply: Option<String>,
    steps: Option<String>,
}

fn run(row: &Map<String, Value>) -> Option<Run> {
    let s = |k: &str| row.get(k).and_then(Value::as_str).map(str::to_string);
    Some(Run {
        id: s("id")?,
        title: s("title"),
        created: s("created"),
        root: s("root"),
        project: s("project"),
        prompt: s("prompt"),
        native_id: s("nativeID"),
        provider: s("provider"),
        status: s("status"),
        requested: s("requested"),
        completed: s("completed"),
        item: s("item"),
        waiting: s("waiting"),
        last: s("last"),
        reply: s("reply"),
        steps: s("steps"),
    })
}

pub fn sessions(rows: &[Map<String, Value>], now: f64) -> Vec<AgentSession> {
    let mut seen = std::collections::HashSet::new();
    rows.iter()
        .filter_map(run)
        .filter_map(|r| {
            // Newest first, so the first row for a thread is its latest run.
            if !seen.insert(r.id.clone()) {
                return None;
            }
            let finished_at = r.completed.as_deref().and_then(iso_date);
            let is_working =
                finished_at.is_none() && !FINISHED.contains(&r.status.as_deref().unwrap_or(""));
            if !is_working {
                match finished_at {
                    Some(f) if now - f < QUIET_LIMIT => {}
                    _ => return None,
                }
            }
            let requested = r.requested.as_deref().and_then(iso_date).unwrap_or(now);
            let project = r
                .project
                .clone()
                .or_else(|| r.root.as_deref().map(project_name))
                .unwrap_or_else(|| "T3 Code".to_string());
            let step = if is_working {
                r.item.as_deref().and_then(Step::parse)
            } else {
                None
            };
            let recent_steps = replay_steps(r.steps.as_deref(), requested);
            let last_reply = r.reply.as_deref().and_then(|r| clean_reply(r, 180));
            let running_command = step
                .as_ref()
                .map(|s| s.kind == "command_execution" && s.status == "running")
                .unwrap_or(false);
            Some(AgentSession {
                id: format!("t3-{}", r.id),
                tool: Tool::T3,
                project: project.clone(),
                // The thread's name says what the work is; the last message is
                // often just "continue".
                task: t3_title(r.title.as_deref(), r.prompt.as_deref())
                    .unwrap_or_else(|| format!("Working in {project}")),
                activity: if is_working {
                    Some(step.as_ref().map(|s| s.activity()).unwrap_or_else(|| {
                        r.provider
                            .as_deref()
                            .map(|p| format!("Via {}", provider_name(p)))
                            .unwrap_or_else(|| "Thinking".to_string())
                    }))
                } else {
                    None
                },
                is_working,
                started_at: r.created.as_deref().and_then(iso_date).unwrap_or(requested),
                status_since: if is_working {
                    requested
                } else {
                    finished_at.unwrap_or(requested)
                },
                native_session_id: r.native_id,
                failed: r.status.as_deref() == Some("failed"),
                stopped: matches!(r.status.as_deref(), Some("interrupted") | Some("cancelled")),
                repo_path: r.root,
                via: r.provider.as_deref().and_then(provider_tool),
                waiting_for: if is_working {
                    r.waiting.as_deref().map(waiting_text)
                } else {
                    None
                },
                // A long build or test run is busy, not stuck. Both clocks go
                // quiet while it runs, so carry the fact through to the board.
                last_activity_at: if running_command {
                    None
                } else {
                    r.last
                        .as_deref()
                        .and_then(iso_date)
                        .or_else(|| step.as_ref().and_then(|s| s.at))
                        .or(Some(requested))
                },
                is_running_command: running_command,
                recent_steps,
                last_reply,
                ..Default::default()
            })
        })
        .collect()
}

fn project_name(root: &str) -> String {
    Path::new(root)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| root.to_string())
}

/// "continue", "ok go", "do that then": a nudge, not a description of the work.
fn is_follow_up(prompt: &str) -> bool {
    prompt.split_whitespace().count() <= 4 && prompt.chars().count() < 28
}

fn t3_title(title: Option<&str>, prompt: Option<&str>) -> Option<String> {
    let placeholders = ["new thread", "untitled", "new chat"];
    if let Some(t) = title.and_then(clean_prompt) {
        if !placeholders.contains(&t.to_lowercase().as_str()) {
            return Some(t);
        }
    }
    prompt.and_then(clean_prompt).filter(|p| !is_follow_up(p))
}

/// "claudeAgent_cliproxy_exo" reads as "Claude"; "codex" as "Codex".
fn provider_name(raw: &str) -> String {
    let base = raw.split('_').next().unwrap_or(raw);
    let lower = base.to_lowercase();
    for (prefix, name) in [
        ("claude", "Claude"),
        ("codex", "Codex"),
        ("gemini", "Gemini"),
        ("cursor", "Cursor"),
        ("opencode", "OpenCode"),
        ("antigravity", "Antigravity"),
    ] {
        if lower.starts_with(prefix) {
            return name.to_string();
        }
    }
    let mut chars = base.chars();
    chars
        .next()
        .map(|c| c.to_uppercase().collect::<String>() + chars.as_str())
        .unwrap_or_default()
}

/// The agent behind a T3 provider id, or None for one we don't know.
fn provider_tool(raw: &str) -> Option<Tool> {
    let lower = raw.to_lowercase();
    if lower.starts_with("claude") {
        Some(Tool::Claude)
    } else if lower.starts_with("codex") {
        Some(Tool::Codex)
    } else if lower.starts_with("opencode") {
        Some(Tool::Opencode)
    } else if lower.starts_with("antigravity") {
        Some(Tool::Antigravity)
    } else if lower.starts_with("devin") {
        Some(Tool::Devin)
    } else if lower.starts_with("gemini") {
        Some(Tool::Gemini)
    } else if lower.starts_with("cursor") {
        Some(Tool::Cursor)
    } else {
        None
    }
}

fn waiting_text(kind: &str) -> String {
    if kind == "command" {
        "needs your approval".to_string()
    } else {
        "has a question for you".to_string()
    }
}

fn iso_date(raw: &str) -> Option<f64> {
    let format = time::format_description::parse_borrowed::<2>(
        "[year]-[month]-[day]T[hour]:[minute]:[second][optional [.[subsecond digits:1+]]][offset_hour sign:mandatory][optional [:][offset_minute]]").ok()?;
    time::OffsetDateTime::parse(raw, &format)
        .ok()
        .map(|t| t.unix_timestamp() as f64)
}

/// A T3 turn item: what a run is doing right now, normalised across providers.
struct Step {
    kind: String,
    status: String,
    title: String,
    input: Option<String>,
    file: Option<String>,
    operation: Option<String>,
    at: Option<f64>,
}

impl Step {
    fn parse(json: &str) -> Option<Step> {
        let object: Map<String, Value> = serde_json::from_str(json).ok()?;
        let s = |k: &str| object.get(k).and_then(Value::as_str).map(str::to_string);
        Some(Step {
            kind: s("type")?,
            status: s("status").unwrap_or_default(),
            title: s("title").unwrap_or_default(),
            input: s("input"),
            file: s("file"),
            operation: s("op"),
            at: s("at").as_deref().and_then(iso_date),
        })
    }

    /// "Running swift test", "Editing NotesView.swift", "Thinking".
    fn activity(&self) -> String {
        let running = self.status == "running";
        match (self.kind.as_str(), running) {
            ("command_execution", true) => self
                .input
                .as_deref()
                .and_then(command_words)
                .map(|c| format!("Running {c}"))
                .unwrap_or_else(|| "Running a command".to_string()),
            ("file_change", true) => {
                let name = self.file.as_deref().map(project_name);
                let verb = if self.operation.as_deref() == Some("add") {
                    "Creating"
                } else if self.operation.as_deref() == Some("delete") {
                    "Deleting"
                } else {
                    "Editing"
                };
                name.map(|n| format!("{verb} {n}"))
                    .unwrap_or_else(|| "Editing files".to_string())
            }
            ("dynamic_tool", true) => {
                tool_words(&self.title).unwrap_or_else(|| "Using a tool".to_string())
            }
            ("file_search", true) => "Searching".to_string(),
            ("web_search", true) => "Searching the web".to_string(),
            ("subagent", true) => {
                if self.title.is_empty() {
                    "Running a subagent".to_string()
                } else {
                    format!("Subagent: {}", short_title(&self.title))
                }
            }
            ("assistant_message", true) => "Writing a reply".to_string(),
            ("compaction", true) => "Compacting its context".to_string(),
            _ => "Thinking".to_string(),
        }
    }

    fn replay_entry(&self) -> Option<(ReplayKind, String)> {
        let running = self.status == "running";
        let failed = self.status == "failed" || self.status == "error";
        match self.kind.as_str() {
            "command_execution" => {
                let cmd = self.input.as_deref().and_then(command_words);
                if running {
                    Some((
                        ReplayKind::Ran,
                        cmd.map(|c| format!("Running {c}"))
                            .unwrap_or_else(|| "Running a command".to_string()),
                    ))
                } else if failed {
                    Some((
                        ReplayKind::Failed,
                        cmd.map(|c| format!("Failed: {c}"))
                            .unwrap_or_else(|| "Command failed".to_string()),
                    ))
                } else {
                    Some((
                        ReplayKind::Ran,
                        cmd.map(|c| format!("Ran {c}"))
                            .unwrap_or_else(|| "Ran a command".to_string()),
                    ))
                }
            }
            "file_change" => {
                let name = self.file.as_deref().map(project_name);
                let verb = if self.operation.as_deref() == Some("add") {
                    "Created"
                } else if self.operation.as_deref() == Some("delete") {
                    "Deleted"
                } else {
                    "Edited"
                };
                Some((
                    ReplayKind::Edit,
                    name.map(|n| format!("{verb} {n}"))
                        .unwrap_or_else(|| "Edited files".to_string()),
                ))
            }
            "dynamic_tool" => {
                let trimmed = self.title.trim();
                if trimmed.is_empty() {
                    return Some((ReplayKind::Other, "Used a tool".to_string()));
                }
                let mut parts = trimmed.splitn(2, ' ');
                let verb = parts.next().unwrap_or("");
                let name = parts
                    .next()
                    .map(|r| r.rsplit('/').next().unwrap_or(r).to_string());
                let entry = match verb {
                    "Read" => (
                        ReplayKind::Read,
                        name.map(|n| format!("Read {n}"))
                            .unwrap_or_else(|| "Read a file".to_string()),
                    ),
                    "Edit" | "Write" | "MultiEdit" => (
                        ReplayKind::Edit,
                        name.map(|n| format!("Edited {n}"))
                            .unwrap_or_else(|| "Edited a file".to_string()),
                    ),
                    "Grep" | "Glob" => (ReplayKind::Read, "Searched the code".to_string()),
                    "WebFetch" | "WebSearch" => (ReplayKind::Other, "Searched the web".to_string()),
                    "Task" | "Agent" => (ReplayKind::Other, "Ran a subagent".to_string()),
                    _ => (ReplayKind::Other, short_title(trimmed)),
                };
                Some(entry)
            }
            "file_search" => Some((ReplayKind::Read, "Searched files".to_string())),
            "web_search" => Some((ReplayKind::Other, "Searched the web".to_string())),
            "subagent" => Some((
                ReplayKind::Other,
                if self.title.is_empty() {
                    "Ran a subagent".to_string()
                } else {
                    format!("Subagent: {}", short_title(&self.title))
                },
            )),
            "compaction" => Some((ReplayKind::Other, "Compacted context".to_string())),
            _ => None,
        }
    }
}

/// Turn items JSON (newest-first objects or JSON strings) → chronological steps.
fn replay_steps(json_array: Option<&str>, fallback: f64) -> Vec<ReplayStep> {
    let Some(raw) = json_array else {
        return Vec::new();
    };
    let Ok(list) = serde_json::from_str::<Vec<Value>>(raw) else {
        return Vec::new();
    };
    let parsed: Vec<Step> = list
        .iter()
        .filter_map(|entry| match entry {
            Value::Object(o) => Step::parse(&serde_json::to_string(o).ok()?),
            Value::String(t) => Step::parse(t),
            _ => None,
        })
        .collect();
    // Query orders newest-first; reverse so steps are oldest → newest.
    let mut result = Vec::new();
    for (index, step) in parsed.iter().rev().enumerate() {
        if let Some((kind, text)) = step.replay_entry() {
            result.push(ReplayStep {
                id: index as u32 + 1,
                kind,
                text: redact(&text),
                date: step.at.unwrap_or(fallback),
            });
        }
    }
    result
}
