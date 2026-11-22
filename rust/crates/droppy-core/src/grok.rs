//! `GrokAgentReader.decode` — one session per bot (not per run), the bot's
//! row following its most pressing run: waiting on you, else working, else
//! the latest. The psql call stays the seam; this is the pure decode.

use crate::model::{AgentSession, Tool};
use serde::Deserialize;

#[derive(Deserialize)]
struct Run {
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

/// `decode(_:)` — rows arrive newest first; the first bot seen is the most
/// recent. Unknown statuses are skipped entirely.
pub fn decode(data: &[u8]) -> Vec<AgentSession> {
    let Ok(runs) = serde_json::from_slice::<Vec<Run>>(data) else {
        return Vec::new();
    };
    let working = ["queued", "leased", "running"];
    let waiting = ["waiting_input", "waiting_takeover"];
    let known = [
        "queued",
        "leased",
        "running",
        "waiting_input",
        "waiting_takeover",
        "completed",
        "failed",
        "cancelled",
    ];

    let mut order: Vec<String> = Vec::new();
    let mut by_bot: std::collections::HashMap<String, Vec<&Run>> = Default::default();
    for run in runs.iter().filter(|r| known.contains(&r.status.as_str())) {
        let key = run.bot.clone().unwrap_or_else(|| run.name.clone());
        if !by_bot.contains_key(&key) {
            order.push(key.clone());
        }
        by_bot.entry(key).or_default().push(run);
    }

    order
        .into_iter()
        .filter_map(|key| {
            let runs = by_bot.get(&key)?;
            let lead = runs
                .iter()
                .find(|r| waiting.contains(&r.status.as_str()))
                .or_else(|| runs.iter().find(|r| working.contains(&r.status.as_str())))
                .or_else(|| {
                    runs.iter().max_by(|a, b| {
                        a.updated
                            .partial_cmp(&b.updated)
                            .unwrap_or(std::cmp::Ordering::Equal)
                    })
                })?;
            let task = lead.prompt.split_whitespace().collect::<Vec<_>>().join(" ");
            let going = runs
                .iter()
                .filter(|r| working.contains(&r.status.as_str()))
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
                is_working: working.contains(&lead.status.as_str()),
                started_at: lead.created,
                status_since: lead.updated,
                ..Default::default()
            };
            // A run waiting on you reads as Waiting, not Done.
            session.waiting_for = waiting_for.map(lowercase_first);
            Some(session)
        })
        .collect()
}

fn lowercase_first(text: &str) -> String {
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => first.to_lowercase().collect::<String>() + chars.as_str(),
        None => text.to_string(),
    }
}
