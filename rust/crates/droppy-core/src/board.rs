//! `AgentBoard` — joins `AgentMonitor` sessions to hook sessions by native
//! session id and maps them to rows, most urgent first, plus `AgentKind`,
//! `AgentWireState`, `AgentNames`, durations, and row text.

use crate::model::AgentSession;
use std::collections::{HashMap, HashSet};

// MARK: - AgentKind / AgentWireState / HookSession / PendingApproval

/// `AgentKind` — which tool a hook session is.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum AgentKind {
    Claude,
    Codex,
    Gemini,
    Cursor,
    Copilot,
    #[default]
    Other,
}

impl AgentKind {
    /// `init(lenient:)` — unknown strings land on `.other`.
    pub fn lenient(raw: Option<&str>) -> Self {
        match raw.map(|r| r.to_lowercase()).as_deref() {
            Some("claude") => Self::Claude,
            Some("codex") => Self::Codex,
            Some("gemini") => Self::Gemini,
            Some("cursor") => Self::Cursor,
            Some("copilot") => Self::Copilot,
            _ => Self::Other,
        }
    }

    pub fn can_steer(self) -> bool {
        matches!(self, Self::Claude | Self::Codex)
    }

    pub fn display_name(self) -> &'static str {
        match self {
            Self::Claude => "Claude Code",
            Self::Codex => "Codex",
            Self::Gemini => "Gemini CLI",
            Self::Cursor => "Cursor",
            Self::Copilot => "Copilot",
            Self::Other => "Agent",
        }
    }

    /// `shortName` — inside sentences ("Codex wants to run…").
    pub fn short_name(self) -> &'static str {
        match self {
            Self::Claude => "Claude",
            _ => self.display_name(),
        }
    }

    /// `sessionTool` — the monitor's tool for this hook kind; display
    /// names do not all equal the tool's raw value.
    pub fn session_tool(self) -> Option<crate::model::Tool> {
        use crate::model::Tool;
        match self {
            Self::Claude => Some(Tool::Claude),
            Self::Codex => Some(Tool::Codex),
            Self::Gemini => Some(Tool::Gemini),
            Self::Cursor => Some(Tool::Cursor),
            Self::Copilot => Some(Tool::Copilot),
            Self::Other => None,
        }
    }
}

/// `AgentWireState` — what a hook reports.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentWireState {
    Running,
    #[default]
    Idle,
    WaitingApproval,
    Done,
    Errored,
}

/// `HookSession` — the fields `AgentBoard` joins on (hub bookkeeping such as
/// checkpoints/seconds stays in the hub, not the row join).
#[derive(Clone, Debug, Default)]
pub struct HookSession {
    pub id: String,
    pub kind: AgentKind,
    pub repo_path: String,
    pub state: AgentWireState,
    pub started_at: f64,
    pub last_event_at: f64,
    pub task: Option<String>,
    pub activity: Option<String>,
    pub steps: Vec<crate::model::ReplayStep>,
    pub edited_files: HashSet<String>,
}

/// `PendingApproval` — only what `rows` needs: which agent and when it came.
#[derive(Clone, Debug)]
pub struct PendingApproval {
    pub agent_id: String,
    pub received_at: f64,
}

// MARK: - AgentDisplayState

/// Row states, most urgent first — the `Int` ordering.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum AgentDisplayState {
    Waiting,
    Errored,
    Stuck,
    Running,
    Done,
    Observing,
}

impl AgentDisplayState {
    pub fn label(self) -> &'static str {
        match self {
            Self::Waiting => "Waiting",
            Self::Errored => "Errored",
            Self::Stuck => "Stuck",
            Self::Running => "Running",
            Self::Done => "Done",
            Self::Observing => "Observing",
        }
    }
    /// Whether its orb breathes.
    pub fn is_live(self) -> bool {
        matches!(self, Self::Waiting | Self::Running)
    }
}

// MARK: - AgentRowModel

#[derive(Clone, Debug)]
pub struct AgentRowModel<'a> {
    pub id: String,
    pub title: String,
    pub project: String,
    pub tool_name: String,
    pub state: AgentDisplayState,
    /// "editing checkout.ts", or nil.
    pub detail: Option<String>,
    /// When the current state began.
    pub since: f64,
    /// The hook's session id, when the hook has spoken for it.
    pub hook_id: Option<String>,
    pub can_steer: bool,
    pub monitor: Option<&'a AgentSession>,
    /// The agent behind a host app (T3 running Claude): its icon leads.
    pub via_name: Option<String>,
    /// The newest thing the hook saw it do ("Ran npm test"), when hooked.
    pub last_line: Option<String>,
    pub files_edited: usize,
}

impl AgentRowModel<'_> {
    /// T3's scratch threads file under "~/.t3/scratch" as "No project".
    pub fn has_real_project(&self) -> bool {
        let scratch = self
            .monitor
            .and_then(|m| m.repo_path.as_deref())
            .map(|p| p.ends_with("/.t3/scratch"))
            .unwrap_or(false);
        !scratch && self.project != "No project" && !self.project.is_empty()
    }

    /// A stand-in task a reader writes when it only knows the folder.
    pub fn has_real_title(&self) -> bool {
        let text = self.title.trim();
        !text.is_empty()
            && text != format!("Working in {}", self.project)
            && text != format!("Observing in {}", self.project)
    }

    /// The row's first line: the project, or the work itself.
    pub fn headline(&self) -> &str {
        if self.has_real_project() || !self.has_real_title() {
            &self.project
        } else {
            &self.title
        }
    }

    /// The third line: newest step, else task, else tool-and-age.
    pub fn caption(&self, now: f64) -> String {
        if let Some(last) = self.last_line.as_ref().filter(|l| !l.is_empty()) {
            return last.clone();
        }
        if self.has_real_title() && self.headline() != self.title {
            return self.title.clone();
        }
        match self.monitor {
            Some(m) => format!(
                "{} · open {}",
                self.tool_name,
                agent_duration(now - m.started_at, false)
            ),
            None => self.tool_name.clone(),
        }
    }

    /// "RUNNING · EDITING CHECKOUT.TS" — second line.
    pub fn status_line(&self) -> String {
        match &self.detail {
            Some(d) => format!("{} · {}", self.state.label(), d),
            None => self.state.label().to_string(),
        }
    }

    pub fn state_line(&self) -> String {
        let mut parts = vec![self.state.label().to_string()];
        if let Some(d) = &self.detail {
            parts.push(d.clone());
        }
        parts.push(self.tool_name.clone());
        parts.push(self.project.clone());
        parts.join(" · ")
    }
}

// MARK: - AgentBoard.rows

/// A finished session reads Done this long, then Observing.
pub const DONE_WINDOW: f64 = 15.0 * 60.0;
/// A hook-only session quiet this long is no longer running.
pub const HOOK_QUIET: f64 = 120.0;
/// Still marked working, but its hook said nothing this long.
pub const STUCK_AFTER: f64 = 10.0 * 60.0;

fn lowercased_first(text: &str) -> String {
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => first.to_lowercase().collect::<String>() + chars.as_str(),
        None => text.to_string(),
    }
}

fn detail(
    state: AgentDisplayState,
    hooked: Option<&HookSession>,
    session: &AgentSession,
    now: f64,
) -> Option<String> {
    match state {
        AgentDisplayState::Waiting => {
            // A hook's pending approval is ours; otherwise the host's words.
            Some(if hooked.is_none() {
                session
                    .waiting_for
                    .clone()
                    .unwrap_or_else(|| "needs approval".to_string())
            } else {
                "needs approval".to_string()
            })
        }
        AgentDisplayState::Running => hooked
            .and_then(|h| h.activity.clone())
            .or_else(|| session.activity.as_deref().map(lowercased_first)),
        AgentDisplayState::Stuck => {
            // Quote the heartbeat that's actually old, not the other one —
            // a T3 run that went quiet while its hook still pings must not
            // read "quiet for 1m" against a live hook.
            let quiet = [
                hooked.map(|h| now - h.last_event_at),
                session.last_activity_at.map(|last| now - last),
            ]
            .into_iter()
            .flatten()
            .fold(0.0_f64, f64::max);
            Some(format!(
                "quiet for {}",
                crate::agenda::island_time_left(quiet)
            ))
        }
        AgentDisplayState::Done if session.stopped => Some("stopped".to_string()),
        _ => None,
    }
}

/// `AgentBoard.rows` — monitor sessions joined with hooks by lowercased
/// native id, then hook-only sessions, then the most-urgent-first sort.
pub fn rows<'a>(
    sessions: &'a [AgentSession],
    hooks: &[HookSession],
    pending: &[PendingApproval],
    now: f64,
) -> Vec<AgentRowModel<'a>> {
    let hook_by_key: HashMap<String, &HookSession> =
        hooks.iter().map(|h| (h.id.to_lowercase(), h)).collect();
    // Earliest pending approval per agent wins.
    let mut waiting_since: HashMap<String, f64> = HashMap::new();
    for p in pending {
        let key = p.agent_id.to_lowercase();
        waiting_since
            .entry(key)
            .and_modify(|v| *v = v.min(p.received_at))
            .or_insert(p.received_at);
    }
    let mut used: HashSet<String> = HashSet::new();
    let mut rows: Vec<AgentRowModel<'a>> = Vec::new();

    for session in sessions {
        let key = session.native_session_id.as_deref().map(str::to_lowercase);
        let hooked = key.as_ref().and_then(|k| hook_by_key.get(k).copied());
        if let (Some(k), Some(_)) = (&key, hooked) {
            used.insert(k.clone());
        }
        let waiting = key.as_ref().and_then(|k| waiting_since.get(k)).copied();
        let state = if waiting.is_some() || session.waiting_for.is_some() {
            AgentDisplayState::Waiting
        } else if session.failed || hooked.map(|h| h.state) == Some(AgentWireState::Errored) {
            AgentDisplayState::Errored
        } else if session.is_working
            && !session.is_running_command
            && (hooked
                .map(|h| now - h.last_event_at >= STUCK_AFTER)
                .unwrap_or(false)
                || session
                    .last_activity_at
                    .map(|last| now - last >= STUCK_AFTER)
                    .unwrap_or(false))
        {
            AgentDisplayState::Stuck
        } else if session.is_working {
            AgentDisplayState::Running
        } else if now - session.status_since < DONE_WINDOW {
            AgentDisplayState::Done
        } else {
            AgentDisplayState::Observing
        };
        let monitor_line = if state == AgentDisplayState::Running {
            session
                .recent_steps
                .last()
                .map(|s| s.text.clone())
                .or_else(|| session.last_reply.clone())
        } else {
            session
                .last_reply
                .clone()
                .or_else(|| session.recent_steps.last().map(|s| s.text.clone()))
        };
        rows.push(AgentRowModel {
            id: session.id.clone(),
            title: hooked
                .and_then(|h| h.task.clone())
                .unwrap_or_else(|| session.task.clone()),
            project: session.project.clone(),
            tool_name: session.tool.name().to_string(),
            state,
            detail: detail(state, hooked, session, now),
            since: waiting.unwrap_or(session.status_since),
            hook_id: hooked.map(|h| h.id.clone()),
            can_steer: hooked.map(|h| h.kind.can_steer()).unwrap_or(false),
            monitor: Some(session),
            via_name: session.via.map(|t| t.name().to_string()),
            last_line: hooked
                .and_then(|h| h.steps.last().map(|s| s.text.clone()))
                .or(monitor_line),
            files_edited: hooked.map(|h| h.edited_files.len()).unwrap_or(0),
        });
    }

    for session in hooks
        .iter()
        .filter(|h| !used.contains(&h.id.to_lowercase()))
    {
        let waiting = waiting_since.get(&session.id.to_lowercase()).copied();
        let quiet = now - session.last_event_at;
        if waiting.is_none() && quiet >= DONE_WINDOW {
            continue;
        }
        let state = if waiting.is_some() {
            AgentDisplayState::Waiting
        } else if session.state == AgentWireState::Errored {
            AgentDisplayState::Errored
        } else if session.state == AgentWireState::Running && quiet < HOOK_QUIET {
            AgentDisplayState::Running
        } else {
            AgentDisplayState::Done
        };
        rows.push(AgentRowModel {
            id: format!("hook-{}", session.id),
            title: session
                .task
                .clone()
                .unwrap_or_else(|| format!("Working in {}", session.project())),
            project: session.project(),
            tool_name: session.kind.short_name().to_string(),
            state,
            detail: if state == AgentDisplayState::Waiting {
                Some("needs approval".to_string())
            } else if state == AgentDisplayState::Running {
                session.activity.clone()
            } else {
                None
            },
            since: waiting.unwrap_or(if state == AgentDisplayState::Running {
                session.started_at
            } else {
                session.last_event_at
            }),
            hook_id: Some(session.id.clone()),
            can_steer: session.kind.can_steer(),
            monitor: None,
            via_name: None,
            last_line: session.steps.last().map(|s| s.text.clone()),
            files_edited: session.edited_files.len(),
        });
    }

    rows.sort_by(|a, b| {
        a.state
            .cmp(&b.state)
            .then_with(|| {
                b.since
                    .partial_cmp(&a.since)
                    .unwrap_or(std::cmp::Ordering::Equal)
            })
            .then_with(|| a.id.cmp(&b.id))
    });
    rows
}

impl HookSession {
    pub fn project(&self) -> String {
        // `project` on the Swift row is the repo folder's last component.
        self.repo_path
            .rsplit('/')
            .next()
            .unwrap_or(&self.repo_path)
            .to_string()
    }
}

/// `mood` — the header's orb follows the most urgent row.
pub fn mood(rows: &[AgentRowModel]) -> AgentDisplayState {
    rows.iter()
        .map(|r| r.state)
        .min()
        .unwrap_or(AgentDisplayState::Observing)
}

// MARK: - Names and durations

/// `AgentNames.short` — "Claude Code" → "Claude".
pub fn agent_names_short(tool: &str) -> &str {
    for suffix in [" Code", " CLI", " Agent", " Bot"] {
        if let Some(stripped) = tool.strip_suffix(suffix) {
            return stripped;
        }
    }
    tool
}

/// `agentDuration` — "42s", "4m 3s" ("4m" without seconds), "1h 5m", "2d 1h".
pub fn agent_duration(interval: f64, shows_seconds: bool) -> String {
    let total = interval.max(0.0) as i64;
    if total < 60 {
        return format!("{total}s");
    }
    if total < 3600 {
        return if shows_seconds {
            format!("{}m {}s", total / 60, total % 60)
        } else {
            format!("{}m", total / 60)
        };
    }
    if total < 86400 {
        return format!("{}h {}m", total / 3600, (total % 3600) / 60);
    }
    format!("{}d {}h", total / 86400, (total % 86400) / 3600)
}

/// `agentShortElapsed` — "<1m", "4m", "1h 5m", "2d"; "just now"/"N ago"
/// once finished.
pub fn agent_short_elapsed(interval: f64, finished: bool) -> String {
    let total = interval.max(0.0) as i64;
    if total < 60 {
        return if finished {
            "just now".to_string()
        } else {
            "<1m".to_string()
        };
    }
    let text = if total < 3600 {
        format!("{}m", total / 60)
    } else if total < 86400 {
        format!("{}h {}m", total / 3600, (total % 3600) / 60)
    } else {
        format!("{}d", total / 86400)
    };
    if finished {
        format!("{text} ago")
    } else {
        text
    }
}
