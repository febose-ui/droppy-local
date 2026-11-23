//! `AgentSession` + `Tool`, ported from AgentMonitor.swift. Dates are epoch
//! seconds (Swift `Date.timeIntervalSince1970`); `None` means "not known".

use serde::Serialize;
use std::fmt;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Tool {
    #[default]
    Claude,
    Codex,
    T3,
    Grok,
    Gemini,
    Cursor,
    Copilot,
    Opencode,
    Antigravity,
    Devin,
}

impl Tool {
    pub const ALL: [Tool; 10] = [
        Tool::Claude,
        Tool::Codex,
        Tool::T3,
        Tool::Grok,
        Tool::Gemini,
        Tool::Cursor,
        Tool::Copilot,
        Tool::Opencode,
        Tool::Antigravity,
        Tool::Devin,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Tool::Claude => "Claude Code",
            Tool::Codex => "Codex",
            Tool::T3 => "T3 Code",
            Tool::Grok => "Grok Bot",
            Tool::Gemini => "Gemini CLI",
            Tool::Cursor => "Cursor Agent",
            Tool::Copilot => "Copilot CLI",
            Tool::Opencode => "OpenCode",
            Tool::Antigravity => "Antigravity",
            Tool::Devin => "Devin",
        }
    }

    /// Seen from outside only: no hook, so no approve or steer.
    pub fn is_observe_only(self) -> bool {
        matches!(
            self,
            Tool::Gemini
                | Tool::Cursor
                | Tool::Copilot
                | Tool::Opencode
                | Tool::Antigravity
                | Tool::Devin
        )
    }

    /// `Tool(rawValue:)` — the raw value is the display name
    /// ("Claude Code", "Cursor Agent"), which `name()` returns.
    pub fn from_raw(raw: &str) -> Option<Tool> {
        Self::ALL.iter().copied().find(|t| t.name() == raw)
    }

    pub fn id_prefix(self) -> &'static str {
        match self {
            Tool::Claude => "claude",
            Tool::Codex => "codex",
            Tool::T3 => "t3",
            Tool::Grok => "grok",
            Tool::Gemini => "gemini",
            Tool::Cursor => "cursor",
            Tool::Copilot => "copilot",
            Tool::Opencode => "opencode",
            Tool::Antigravity => "antigravity",
            Tool::Devin => "devin",
        }
    }
}

impl fmt::Display for Tool {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.name())
    }
}

#[derive(Clone, Debug, Default, Serialize)]
pub struct AgentSession {
    pub id: String,
    #[serde(serialize_with = "ser_tool")]
    pub tool: Tool,
    pub project: String,
    /// The latest thing it was asked to do.
    pub task: String,
    /// What it's doing this moment. Only known while working.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub activity: Option<String>,
    pub is_working: bool,
    pub started_at: f64,
    /// When it last started working, or last went idle.
    pub status_since: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub native_session_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub process_id: Option<i32>,
    /// Its last run ended in failure (T3 Code records this).
    pub failed: bool,
    /// Its last run was interrupted or cancelled rather than finished.
    pub stopped: bool,
    /// The folder it works in, when its record says.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub repo_path: Option<String>,
    /// The agent doing the work when another app hosts it.
    #[serde(
        skip_serializing_if = "Option::is_none",
        serialize_with = "ser_tool_opt"
    )]
    pub via: Option<Tool>,
    /// Its host is waiting on you: "needs your approval", "has a question".
    #[serde(skip_serializing_if = "Option::is_none")]
    pub waiting_for: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_activity_at: Option<f64>,
    pub is_running_command: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_reply: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub recent_steps: Vec<ReplayStep>,
}

#[derive(Clone, Debug, Serialize)]
pub struct ReplayStep {
    pub id: u32,
    pub kind: ReplayKind,
    pub text: String,
    pub date: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum ReplayKind {
    Prompt,
    Read,
    Edit,
    Ran,
    Failed,
    AskedToRun,
    Allowed,
    AlwaysAllowed,
    AutoAllowed,
    Denied,
    Steered,
    Committed,
    Other,
}

impl ReplayKind {
    /// Steps where a person stepped in.
    pub fn is_step_in(self) -> bool {
        matches!(
            self,
            ReplayKind::Allowed
                | ReplayKind::AlwaysAllowed
                | ReplayKind::Denied
                | ReplayKind::Steered
        )
    }
}

fn ser_tool<S: serde::Serializer>(t: &Tool, s: S) -> Result<S::Ok, S::Error> {
    s.serialize_str(t.name())
}
fn ser_tool_opt<S: serde::Serializer>(t: &Option<Tool>, s: S) -> Result<S::Ok, S::Error> {
    match t {
        Some(t) => s.serialize_str(t.name()),
        None => s.serialize_none(),
    }
}
