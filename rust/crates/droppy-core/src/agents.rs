//! Phase-2 pure pieces of the Agents engine: `AgentVisibility` keys,
//! `AgentNames.short`, `AgentStatsSummary` (the AI Stats droplet's numbers),
//! `GrokAgentReader.decode` (one session per bot), and
//! `AgentLauncher.candidatePaths` / the ppid walk behind `activateOwner`.

use crate::model::{AgentSession, Tool};
use std::collections::HashSet;

// MARK: - AgentVisibility

/// `settings.agents.show.<tool>` — unset defaults to on.
pub fn visibility_key(tool: Tool) -> &'static str {
    match tool {
        Tool::Claude => "settings.agents.show.claude",
        Tool::Codex => "settings.agents.show.codex",
        Tool::T3 => "settings.agents.show.t3",
        Tool::Grok => "settings.agents.show.grok",
        Tool::Gemini => "settings.agents.show.gemini",
        Tool::Cursor => "settings.agents.show.cursor",
        Tool::Copilot => "settings.agents.show.copilot",
        Tool::Opencode => "settings.agents.show.opencode",
        Tool::Antigravity => "settings.agents.show.antigravity",
        Tool::Devin => "settings.agents.show.devin",
    }
}

/// `enabled(in:)`: every tool whose key is unset or true.
pub fn enabled_tools(get: impl Fn(&str) -> Option<bool>) -> HashSet<Tool> {
    Tool::ALL
        .iter()
        .copied()
        .filter(|t| get(visibility_key(*t)).unwrap_or(true))
        .collect()
}

// MARK: - AgentNames

/// "Claude", "Codex", "T3": the name the pill and announcements use.
pub fn short_name(tool: &str) -> &str {
    for suffix in [" Code", " CLI", " Agent", " Bot"] {
        if let Some(stripped) = tool.strip_suffix(suffix) {
            return stripped;
        }
    }
    tool
}

// MARK: - AgentStatsSummary

/// The fields of `Lap` the summary needs.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct StatsLap {
    pub agent_seconds: f64,
    pub hands_on_seconds: Option<f64>,
    pub step_ins: i64,
    pub commits: i64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct StatsSummary {
    pub agent_minutes: f64,
    /// None means the app never measured hands-on time for these laps.
    pub hands_on_minutes: Option<f64>,
    pub step_ins: i64,
    pub commits: i64,
    pub sessions: usize,
}

impl StatsSummary {
    /// Builds a summary from any lap rows. Hidden folders are filtered by
    /// the readers already.
    pub fn from(laps: &[StatsLap]) -> Self {
        if laps.is_empty() {
            return Self::default();
        }
        let measured: Vec<f64> = laps.iter().filter_map(|l| l.hands_on_seconds).collect();
        Self {
            agent_minutes: laps.iter().map(|l| l.agent_seconds).sum::<f64>() / 60.0,
            hands_on_minutes: (!measured.is_empty()).then(|| measured.iter().sum::<f64>() / 60.0),
            step_ins: laps.iter().map(|l| l.step_ins).sum(),
            commits: laps.iter().map(|l| l.commits).sum(),
            sessions: laps.len(),
        }
    }

    /// Agent ÷ hands-on; None when hands-on is unmeasured or zero — the UI
    /// never invents a leverage number.
    pub fn leverage(&self) -> Option<f64> {
        let hands = self.hands_on_minutes?;
        (hands > 0.0).then(|| self.agent_minutes / hands)
    }

    pub fn hands_on_text(&self) -> String {
        self.hands_on_minutes
            .map(|m| format!("{} min", m.round() as i64))
            .unwrap_or_else(|| "—".to_string())
    }
}

// MARK: - GrokAgentReader.decode

/// One row of the `grokbot` run feed.
#[derive(Debug, serde::Deserialize)]
struct GrokRun {
    #[allow(dead_code)]
    id: String,
    /// The bot's id; older rows (and tests) may only carry its name.
    bot: Option<String>,
    name: String,
    prompt: String,
    status: String,
    created: f64,
    updated: f64,
}

/// One session per bot, not per run: the bot's row follows its most
/// pressing run — waiting on you, else working, else the latest.
pub fn grok_sessions(data: &[u8]) -> Vec<AgentSession> {
    let Ok(runs) = serde_json::from_slice::<Vec<GrokRun>>(data) else {
        return Vec::new();
    };
    let working: HashSet<&str> = ["queued", "leased", "running"].into_iter().collect();
    let waiting: HashSet<&str> = ["waiting_input", "waiting_takeover"].into_iter().collect();
    let known: HashSet<&str> = working
        .union(&waiting)
        .chain(["completed", "failed", "cancelled"].iter())
        .copied()
        .collect();

    // Rows arrive newest first; the first bot seen is the most recent.
    let mut order: Vec<String> = Vec::new();
    let mut by_bot: std::collections::HashMap<String, Vec<&GrokRun>> = Default::default();
    for run in runs.iter().filter(|r| known.contains(r.status.as_str())) {
        let key = run.bot.clone().unwrap_or_else(|| run.name.clone());
        if !by_bot.contains_key(&key) {
            order.push(key.clone());
        }
        by_bot.entry(key).or_default().push(run);
    }

    order
        .iter()
        .filter_map(|key| {
            let runs = &by_bot[key];
            let lead = runs
                .iter()
                .find(|r| waiting.contains(r.status.as_str()))
                .or_else(|| runs.iter().find(|r| working.contains(r.status.as_str())))
                .or_else(|| {
                    runs.iter().max_by(|a, b| {
                        a.updated
                            .partial_cmp(&b.updated)
                            .unwrap_or(std::cmp::Ordering::Equal)
                    })
                })?;
            let task: String = lead.prompt.split_whitespace().collect::<Vec<_>>().join(" ");
            let going = runs
                .iter()
                .filter(|r| working.contains(r.status.as_str()))
                .count();
            let waiting_for = match lead.status.as_str() {
                "waiting_input" => Some("Waiting for your answer"),
                "waiting_takeover" => Some("Waiting for computer takeover"),
                _ => None,
            };
            let mut session = AgentSession {
                id: format!("grok-{key}"),
                tool: Tool::Grok,
                project: lead.name.clone(),
                task: if task.is_empty() {
                    "Grok Bot task".to_string()
                } else {
                    task
                },
                activity: waiting_for
                    .map(str::to_string)
                    .or_else(|| (going > 1).then(|| format!("{going} runs going"))),
                is_working: working.contains(lead.status.as_str()),
                started_at: lead.created,
                status_since: lead.updated,
                ..Default::default()
            };
            // A run waiting on you reads as Waiting, not Done.
            session.waiting_for = waiting_for.map(lower_first);
            Some(session)
        })
        .collect()
}

fn lower_first(text: &str) -> String {
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => first.to_lowercase().collect::<String>() + chars.as_str(),
        None => String::new(),
    }
}

// MARK: - AgentLauncher

/// The owner-app candidates per tool, `/Applications` first then
/// `~/Applications`. Terminal CLIs return none — their terminal is found
/// from the process instead.
pub fn candidate_paths(tool: Tool, home: &str) -> Vec<String> {
    let names: &[&str] = match tool {
        Tool::Claude => &["Claude Code.app"],
        Tool::Codex => &["Codex.app"],
        Tool::T3 => &["T3 Code (Nightly).app", "T3 Code (Beta).app", "T3 Code.app"],
        Tool::Grok => &["Grok Bot Local.app"],
        Tool::Cursor => &["Cursor.app"],
        Tool::Opencode => &["OpenCode.app"],
        Tool::Antigravity => &["Antigravity.app"],
        Tool::Gemini | Tool::Copilot | Tool::Devin => &[],
    };
    names
        .iter()
        .flat_map(|n| {
            [
                format!("/Applications/{n}"),
                format!("{home}/Applications/{n}"),
            ]
        })
        .collect()
}

/// `activateOwner`'s ppid walk: yield each ancestor pid up to 16 hops —
/// the caller activates the first `NSRunningApplication` it finds. Stops
/// when the chain ends or a parent equals its child.
pub fn ancestor_chain(start: i32, ppid_of: impl Fn(i32) -> Option<i32>) -> Vec<i32> {
    let mut out = Vec::new();
    let mut pid = start;
    for _ in 0..16 {
        if pid <= 1 {
            break;
        }
        out.push(pid);
        let Some(parent) = ppid_of(pid) else { break };
        if parent == pid {
            break;
        }
        pid = parent;
    }
    out
}
