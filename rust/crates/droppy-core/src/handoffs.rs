//! `AgentHandoffs` + `AgentLaunch` — the "Hand to…" links between
//! sessions: the 200-record store, link direction, session matching,
//! and the next agent's task text. `SecretRedactor` is a caller seam.

use crate::board::AgentRowModel;
use crate::model::{AgentSession, ReplayKind, ReplayStep, Tool};
use serde::{Deserialize, Serialize};

/// `AgentHandoffs.key` — kept on this Mac.
pub const HANDOFFS_KEY: &str = "agents.handoffs.v1";
/// Records are trimmed to the newest 200.
pub const RECORD_LIMIT: usize = 200;

/// `AgentLaunch` — a session Droppy started in Terminal.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AgentLaunch {
    /// The tool's raw value ("Claude Code", "Codex", "OpenCode").
    pub tool: String,
    pub folder: String,
    /// Apple reference-date seconds, matching `JSONEncoder`'s Date.
    pub launched_at: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
    /// The repo it was started from when it runs in its own worktree.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub worktree_of: Option<String>,
}

/// `AgentHandoff` — one session handed to another agent.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AgentHandoff {
    pub id: String,
    /// The source session: its native id, else the hook's id, lowercased.
    pub from_key: String,
    pub from_tool: String,
    pub launch: AgentLaunch,
    pub task: String,
}

/// `AgentSessionLink.Direction`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinkDirection {
    To,
    From,
}

/// `AgentSessionLink` — a hand-off between two sessions.
#[derive(Clone, Debug, PartialEq)]
pub struct AgentSessionLink {
    pub id: String,
    pub direction: LinkDirection,
    pub tool: String,
    pub task: String,
    /// The other session's row, when it's on the list.
    pub row_id: Option<String>,
}

/// `add` — append, then keep only the newest 200.
pub fn add_record(records: &[AgentHandoff], handoff: AgentHandoff) -> Vec<AgentHandoff> {
    let mut out = records.to_vec();
    out.push(handoff);
    if out.len() > RECORD_LIMIT {
        out.drain(..out.len() - RECORD_LIMIT);
    }
    out
}

/// `key(for:)` — the row's link key: native session id else hook id,
/// lowercased.
pub fn key_for_row(row: &AgentRowModel<'_>) -> Option<String> {
    row.monitor
        .and_then(|m| m.native_session_id.as_deref())
        .or(row.hook_id.as_deref())
        .map(str::to_lowercase)
}

/// `firstLine` — the first non-blank line, or the raw text.
pub fn first_line(text: &str) -> String {
    text.lines()
        .find(|line| !line.trim().is_empty())
        .unwrap_or(text)
        .to_string()
}

/// `session(for:in:)` — the session a launch became: Claude by its
/// session id, others by folder, the first there that started after the
/// launch (within a 60 s early-start allowance).
pub fn session_for_launch<'a>(
    launch: &AgentLaunch,
    sessions: &'a [AgentSession],
) -> Option<&'a AgentSession> {
    let tool = Tool::from_raw(&launch.tool)?;
    if let Some(id) = launch.session_id.as_deref().map(str::to_lowercase) {
        return sessions.iter().find(|s| {
            s.tool == tool
                && s.native_session_id
                    .as_deref()
                    .map(str::to_lowercase)
                    .as_deref()
                    == Some(id.as_str())
        });
    }
    let folder = crate::transform::standardize_path(&launch.folder);
    sessions
        .iter()
        .filter(|s| {
            s.tool == tool
                && s.repo_path
                    .as_deref()
                    .map(crate::transform::standardize_path)
                    .as_deref()
                    == Some(folder.as_str())
                && s.started_at >= launch.launched_at - 60.0
        })
        .min_by(|a, b| {
            a.started_at
                .partial_cmp(&b.started_at)
                .unwrap_or(std::cmp::Ordering::Equal)
        })
}

/// `links(for:rows:sessions:)` — hand-offs this session made (.to) and
/// the one that started it (.from).
pub fn links(
    records: &[AgentHandoff],
    key: Option<&str>,
    rows: &[&AgentRowModel<'_>],
    sessions: &[AgentSession],
) -> Vec<AgentSessionLink> {
    let Some(key) = key else {
        return Vec::new();
    };
    let mut out: Vec<AgentSessionLink> = records
        .iter()
        .filter(|r| r.from_key == key)
        .map(|record| {
            let target = session_for_launch(&record.launch, sessions);
            AgentSessionLink {
                id: record.id.clone(),
                direction: LinkDirection::To,
                tool: record.launch.tool.clone(),
                task: first_line(&record.task),
                row_id: target.and_then(|session| {
                    rows.iter()
                        .find(|row| row.monitor.map(|m| m.id.as_str()) == Some(session.id.as_str()))
                        .map(|row| row.id.clone())
                }),
            }
        })
        .collect();
    let mine = rows
        .iter()
        .find(|row| key_for_row(row).as_deref() == Some(key))
        .and_then(|row| row.monitor);
    if let Some(mine) = mine {
        for record in records {
            let single = [mine.clone()];
            if session_for_launch(&record.launch, &single).is_some() {
                out.push(AgentSessionLink {
                    id: format!("{}-from", record.id),
                    direction: LinkDirection::From,
                    tool: record.from_tool.clone(),
                    task: first_line(&record.task),
                    row_id: rows
                        .iter()
                        .find(|row| key_for_row(row).as_deref() == Some(record.from_key.as_str()))
                        .map(|row| row.id.clone()),
                });
            }
        }
    }
    out
}

/// `task(fromTool:project:task:steps:changedFiles:)` — the editable
/// hand-off text, redacted by the caller seam.
pub fn handoff_task(
    from_tool: &str,
    project: &str,
    task: &str,
    steps: &[ReplayStep],
    changed_files: &[String],
    redact: impl Fn(&str) -> String,
) -> String {
    let mut parts = vec![
        format!("Picking up from {from_tool} in {project}."),
        format!("Task: {task}"),
    ];
    let done: Vec<String> = steps
        .iter()
        .filter(|step| {
            !matches!(
                step.kind,
                ReplayKind::Allowed | ReplayKind::AlwaysAllowed | ReplayKind::AutoAllowed
            ) && !step.text.starts_with("Checkpoint saved")
        })
        .rev()
        .take(8)
        .map(|step| format!("- {}", step.text))
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect();
    if !done.is_empty() {
        parts.push(format!("What it did so far:\n{}", done.join("\n")));
    }
    if !changed_files.is_empty() {
        let mut block: Vec<String> = changed_files
            .iter()
            .take(20)
            .map(|f| format!("- {f}"))
            .collect();
        if changed_files.len() > 20 {
            block.push(format!("- and {} more", changed_files.len() - 20));
        }
        parts.push(format!("Files it changed:\n{}", block.join("\n")));
    }
    parts.push("Review what's there and carry on from where it stopped.".to_string());
    redact(&parts.join("\n\n"))
}
