//! `AgentProtocol`/`AgentWire` — the NotchAgent wire format: one JSON
//! object per line over `/tmp/notchagent.sock`, snake_case keys so
//! `bin/agent-hook` (Python stdlib) writes them without a schema. Enums
//! live in `board.rs`; this is the line codec.

use crate::board::{AgentKind, AgentWireState};
use serde::{Deserialize, Serialize};

/// `AgentWire.maxLineBytes` — longer lines are refused, not buffered.
pub const MAX_LINE_BYTES: usize = 256 * 1024;

/// `AgentRegistration` — a session saying hello.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AgentRegistration {
    pub agent_id: String,
    pub agent_type: AgentKind,
    pub repo_path: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pid: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub transcript_path: Option<String>,
}

/// `AgentTelemetry` — a non-blocking report.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AgentTelemetry {
    pub agent_id: String,
    pub agent_type: AgentKind,
    pub repo_path: String,
    pub state: AgentWireState,
    /// The hook event that produced it, e.g. "PostToolUse".
    #[serde(skip_serializing_if = "Option::is_none")]
    pub event: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool: Option<String>,
    /// A shell command, or a one-line description of the tool call.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    /// The prompt, on UserPromptSubmit.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub prompt: Option<String>,
    /// Absolute paths the tool call read or wrote.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub files: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub exit_code: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub failed: Option<bool>,
    /// Short hash from `git commit` output, when the hook saw one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub commit_hash: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pid: Option<i32>,
    /// False when this event can't carry an instruction back (a repeated
    /// Stop, SessionEnd), so a queued steer waits for the next one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub accepts_steer: Option<bool>,
}

/// `ApprovalRequest` — a tool call that needs a person.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ApprovalRequest {
    pub request_id: String,
    pub agent_id: String,
    pub agent_type: AgentKind,
    pub repo_path: String,
    pub tool: String,
    pub command: String,
    #[serde(default = "default_waiting")]
    pub state: AgentWireState,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub event: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pid: Option<i32>,
}

fn default_waiting() -> AgentWireState {
    AgentWireState::WaitingApproval
}

/// `ApprovalDecision.Kind`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DecisionKind {
    Allow,
    AlwaysAllow,
    Deny,
    /// Leave it to the agent's own prompt in the terminal.
    Ask,
}

/// `ApprovalDecision`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ApprovalDecision {
    pub request_id: String,
    pub decision: DecisionKind,
    /// On deny, the steer text — the agent reads it as the reason.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
}

/// `SteerCommand` — an instruction for a running agent, delivered at its
/// next hook event.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SteerCommand {
    pub id: String,
    pub agent_id: String,
    pub text: String,
}

/// `AgentAck` — the reply to a registration or telemetry line; carries a
/// queued steer.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AgentAck {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub steer: Option<SteerCommand>,
}

/// `AgentMessage`.
#[derive(Clone, Debug, PartialEq)]
pub enum AgentMessage {
    Register(AgentRegistration),
    Telemetry(AgentTelemetry),
    ApprovalRequest(ApprovalRequest),
    ApprovalDecision(ApprovalDecision),
    Steer(SteerCommand),
    Ack(AgentAck),
}

impl AgentMessage {
    /// `repoPath` — the repository a message is about, when it names one.
    pub fn repo_path(&self) -> Option<&str> {
        match self {
            Self::Register(v) => Some(&v.repo_path),
            Self::Telemetry(v) => Some(&v.repo_path),
            Self::ApprovalRequest(v) => Some(&v.repo_path),
            _ => None,
        }
    }

    /// `typeName`.
    pub fn type_name(&self) -> &'static str {
        match self {
            Self::Register(_) => "register",
            Self::Telemetry(_) => "telemetry",
            Self::ApprovalRequest(_) => "approval_request",
            Self::ApprovalDecision(_) => "approval_decision",
            Self::Steer(_) => "steer",
            Self::Ack(_) => "ack",
        }
    }
}

/// `AgentWire.decode` — envelope `{type}` first, then the payload.
/// Empty, oversized, or unknown-type lines decode to None.
pub fn decode(line: &[u8]) -> Option<AgentMessage> {
    if line.is_empty() || line.len() > MAX_LINE_BYTES {
        return None;
    }
    let value: serde_json::Value = serde_json::from_slice(line).ok()?;
    let type_name = value.get("type")?.as_str()?;
    match type_name {
        "register" => serde_json::from_value(value)
            .ok()
            .map(AgentMessage::Register),
        "telemetry" => serde_json::from_value(value)
            .ok()
            .map(AgentMessage::Telemetry),
        "approval_request" => serde_json::from_value(value)
            .ok()
            .map(AgentMessage::ApprovalRequest),
        "approval_decision" => serde_json::from_value(value)
            .ok()
            .map(AgentMessage::ApprovalDecision),
        "steer" => serde_json::from_value(value).ok().map(AgentMessage::Steer),
        "ack" => serde_json::from_value(value).ok().map(AgentMessage::Ack),
        _ => None,
    }
}

/// `AgentWire.encode` — one line, newline included. The `type` key sits
/// beside the payload's own keys, sorted.
pub fn encode(message: &AgentMessage) -> Vec<u8> {
    let mut object = match message {
        AgentMessage::Register(v) => serde_json::to_value(v),
        AgentMessage::Telemetry(v) => serde_json::to_value(v),
        AgentMessage::ApprovalRequest(v) => serde_json::to_value(v),
        AgentMessage::ApprovalDecision(v) => serde_json::to_value(v),
        AgentMessage::Steer(v) => serde_json::to_value(v),
        AgentMessage::Ack(v) => serde_json::to_value(v),
    }
    .unwrap_or_else(|_| serde_json::json!({}));
    if let serde_json::Value::Object(ref mut map) = object {
        map.insert(
            "type".to_string(),
            serde_json::Value::String(message.type_name().to_string()),
        );
    }
    // serde_json::Map keeps keys sorted without preserve_order — same
    // output as .sortedKeys.
    let mut line = serde_json::to_vec(&object).unwrap_or_else(|_| b"{}".to_vec());
    line.push(b'\n');
    line
}
