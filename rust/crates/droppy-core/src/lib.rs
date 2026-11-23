//! `droppy-core`: the agent-monitor engine ported from `AgentMonitor.swift`
//! and `Services/Agents/*` — the piece pass 13–17 built and optimised.
//!
//! What changes vs the Swift original: `sqlite3` subprocesses are gone. Each
//! provider opens its database in-process (`rusqlite`, read-only), so a poll
//! no longer pays a spawn + JSON parse per store. The parallel shape from
//! pass 17 stays — reads run on a thread scope; mapping order is unchanged.

pub mod agenda;
pub mod agentgit;
pub mod agents;
pub mod agentwire;
pub mod appruntime;
pub mod audio;
pub mod awake;
pub mod basket;
pub mod board;
pub mod calls;
pub mod capture;
pub mod clips;
pub mod clipsync;
pub mod command_center;
pub mod devin;
pub mod droplets;
pub mod emoji_data;
pub mod encryption;
pub mod fileactions;
pub mod grok;
pub mod handoffs;
pub mod home_layout;
pub mod homework;
pub mod importers;
pub mod l10n;
pub mod lapboard;
pub mod laps;
pub mod launch_at_login;
pub mod launcher;
pub mod liveact;
pub mod lyrics;
pub mod markets;
pub mod mcp;
pub mod mediascript;
pub mod meetings;
pub mod model;
pub mod napgate;
pub mod notch;
pub mod notecapture;
pub mod notedates;
pub mod notesdb;
pub mod nowplaying;
pub mod overlap;
pub mod richtext;
pub mod rules;
pub mod runloop;
pub mod school;
pub mod secrets;
pub mod settings;
pub mod share;
pub mod shortcuts;
pub mod sqlite;
pub mod stats;
pub mod stores;
pub mod sys;
pub mod t3;
pub mod tails;
pub mod text;
pub mod textcapture;
pub mod tracked;
pub mod transform;
pub mod tray;
pub mod url_router;
pub mod windowlist;

pub use model::{AgentSession, ReplayKind, ReplayStep, Tool};

use std::collections::HashSet;
use std::path::Path;

/// One `sessions()` call: every enabled store provider plus T3, read in
/// parallel and merged exactly as the Swift monitor merges them.
pub fn sessions(
    home: &Path,
    tools: &HashSet<Tool>,
    now: f64,
    hidden: &[String],
) -> Vec<AgentSession> {
    let want_t3 = tools.contains(&Tool::T3);
    let horizon = t3::QUIET_LIMIT.max(stores::antigravity::STALE_AFTER);
    let since = now - horizon;

    let mut opencode = Vec::new();
    let mut antigravity = Vec::new();
    let mut devin = Vec::new();
    let mut t3_rows = Vec::new();

    std::thread::scope(|scope| {
        let mut jobs = Vec::new();
        if tools.contains(&Tool::Opencode) {
            jobs.push(scope.spawn(|| {
                sqlite::rows(
                    &stores::opencode::database(home),
                    &stores::opencode::query(since),
                )
            }));
        }
        if tools.contains(&Tool::Antigravity) {
            jobs.push(scope.spawn(|| {
                sqlite::rows(
                    &stores::antigravity::database(home),
                    &stores::antigravity::query(since),
                )
            }));
        }
        if tools.contains(&Tool::Devin) {
            jobs.push(scope.spawn(|| sqlite::rows(&devin::database(home), &devin::query(since))));
        }
        if want_t3 {
            jobs.push(scope.spawn(|| t3::read(&t3::database(home), now - 86400.0)));
        }
        let mut results = jobs.into_iter().map(|j| j.join().unwrap_or_default());
        if tools.contains(&Tool::Opencode) {
            opencode = results.next().unwrap_or_default();
        }
        if tools.contains(&Tool::Antigravity) {
            antigravity = results.next().unwrap_or_default();
        }
        if tools.contains(&Tool::Devin) {
            devin = results.next().unwrap_or_default();
        }
        if want_t3 {
            t3_rows = results.next().unwrap_or_default();
        }
    });

    let stores: Vec<AgentSession> = [
        stores::opencode::sessions(&opencode, now, t3::QUIET_LIMIT),
        stores::antigravity::sessions(&antigravity, now, t3::QUIET_LIMIT),
        devin::sessions(&devin, now, t3::QUIET_LIMIT, home),
    ]
    .concat();
    let t3 = t3::sessions(&t3_rows, now);

    // Merge order preserved: stores then T3 — dedup picks the same winners.
    let mut out = unique_sessions([stores, t3].concat());
    out.retain(|s| {
        s.repo_path
            .as_deref()
            .map(|p| !is_hidden(p, hidden))
            .unwrap_or(true)
    });
    out.sort_by(|a, b| {
        b.is_working
            .cmp(&a.is_working)
            .then_with(|| {
                b.status_since
                    .partial_cmp(&a.status_since)
                    .unwrap_or(std::cmp::Ordering::Equal)
            })
            .then_with(|| a.id.cmp(&b.id))
    });
    out
}

/// A T3 thread wrapping a provider's native session replaces it — one row.
pub fn unique_sessions(sessions: Vec<AgentSession>) -> Vec<AgentSession> {
    let managed: HashSet<String> = sessions
        .iter()
        .filter(|s| s.tool == Tool::T3)
        .filter_map(|s| s.native_session_id.clone())
        .collect();
    sessions
        .into_iter()
        .filter(|s| {
            s.tool == Tool::T3
                || s.native_session_id
                    .as_ref()
                    .map(|id| !managed.contains(id))
                    .unwrap_or(true)
        })
        .collect()
}

/// `LapPrivacy.isHidden`: a session in a hidden folder never shows.
pub fn is_hidden(path: &str, hidden: &[String]) -> bool {
    let standard = standardize(path);
    hidden.iter().any(|folder| {
        let base = standardize(folder);
        standard == base || standard.starts_with(&format!("{base}/"))
    })
}

/// NSString.standardizingPath's useful part here: `~` expansion and a
/// trailing-slash tidy. Symlink resolution is out of scope for the port.
fn standardize(path: &str) -> String {
    let expanded = if let Some(rest) = path.strip_prefix("~/") {
        std::env::var("HOME")
            .map(|h| format!("{h}/{rest}"))
            .unwrap_or_else(|_| path.to_string())
    } else {
        path.to_string()
    };
    expanded.trim_end_matches('/').to_string()
}
