//! Phase-2 engine fixtures: visibility keys, short names, stats summary,
//! Grok decode (one row per bot), launcher paths and the ppid walk.

use droppy_core::agents::*;
use droppy_core::model::Tool;

#[test]
fn visibility_defaults_on_and_reads_per_tool() {
    assert_eq!(visibility_key(Tool::Devin), "settings.agents.show.devin");
    assert_eq!(visibility_key(Tool::T3), "settings.agents.show.t3");
    // Unset keys default to on — all ten tools enabled.
    let all = enabled_tools(|_| None);
    assert_eq!(all.len(), Tool::ALL.len());
    // One explicit false disables exactly it.
    let set = enabled_tools(|k| (k == "settings.agents.show.grok").then_some(false));
    assert!(!set.contains(&Tool::Grok) && set.contains(&Tool::Claude));
    // A stored true still enables.
    let set = enabled_tools(|k| (k == "settings.agents.show.devin").then_some(true));
    assert!(set.contains(&Tool::Devin));
}

#[test]
fn short_name_drops_only_known_suffixes() {
    for (full, short) in [
        ("Claude Code", "Claude"),
        ("Codex CLI", "Codex"),
        ("Cursor Agent", "Cursor"),
        ("Grok Bot", "Grok"),
        ("T3 Code", "T3"),
    ] {
        assert_eq!(short_name(full), short);
    }
    // A name that merely contains a word keeps it.
    assert_eq!(short_name("Codec Agent Smith"), "Codec Agent Smith");
    assert_eq!(short_name("Devin"), "Devin");
}

#[test]
fn stats_summary_never_invents_leverage() {
    let none = StatsSummary::from(&[]);
    assert_eq!(none.sessions, 0);
    assert_eq!(none.hands_on_text(), "—");
    assert_eq!(none.leverage(), None);

    let one = StatsSummary::from(&[
        StatsLap {
            agent_seconds: 600.0,
            hands_on_seconds: Some(120.0),
            step_ins: 2,
            commits: 1,
        },
        StatsLap {
            agent_seconds: 300.0,
            hands_on_seconds: None,
            step_ins: 1,
            commits: 0,
        },
    ]);
    assert_eq!(one.agent_minutes, 15.0);
    assert_eq!(
        one.hands_on_minutes,
        Some(2.0),
        "unmeasured laps don't count"
    );
    assert_eq!(one.leverage(), Some(7.5));
    assert_eq!(one.step_ins, 3);
    assert_eq!(one.hands_on_text(), "2 min");

    let unmeasured = StatsSummary::from(&[StatsLap {
        agent_seconds: 60.0,
        hands_on_seconds: None,
        step_ins: 0,
        commits: 0,
    }]);
    assert_eq!(unmeasured.leverage(), None);
    assert_eq!(unmeasured.hands_on_text(), "—");
}

#[test]
fn grok_decode_groups_runs_per_bot_and_leads_with_waiting() {
    let json = br#"[
        {"id":"r3","bot":"b1","name":"Shop","prompt":"fix  the   tests","status":"waiting_input","created":3.0,"updated":9.0},
        {"id":"r2","bot":"b1","name":"Shop","prompt":"older run","status":"running","created":2.0,"updated":8.0},
        {"id":"r1","bot":null,"name":"Solo","prompt":"hello","status":"completed","created":1.0,"updated":7.0},
        {"id":"r0","bot":"b2","name":"Odd","prompt":"x","status":"weird-status","created":0.0,"updated":1.0}
    ]"#;
    let sessions = grok_sessions(json);
    assert_eq!(
        sessions.len(),
        2,
        "unknown statuses and same-bot runs collapse"
    );
    let lead = &sessions[0];
    assert_eq!(lead.id, "grok-b1");
    assert!(!lead.is_working, "a waiting lead is not working");
    assert_eq!(
        lead.waiting_for.as_deref(),
        Some("waiting for your answer"),
        "lowered first letter like the Swift side"
    );
    assert_eq!(lead.task, "fix the tests", "whitespace folds");
    assert_eq!(lead.activity.as_deref(), Some("Waiting for your answer"));
    let solo = &sessions[1];
    assert_eq!(solo.id, "grok-Solo", "a name-only row keys on the name");
    assert!(!solo.is_working && solo.waiting_for.is_none());
}

#[test]
fn grok_decode_counts_parallel_runs() {
    let json = br#"[
        {"id":"a","bot":"b","name":"N","prompt":"t","status":"running","created":1.0,"updated":2.0},
        {"id":"c","bot":"b","name":"N","prompt":"t","status":"leased","created":1.0,"updated":1.5}
    ]"#;
    let sessions = grok_sessions(json);
    assert_eq!(sessions.len(), 1);
    assert_eq!(sessions[0].activity.as_deref(), Some("2 runs going"));
    assert!(sessions[0].is_working);
    assert!(grok_sessions(b"not json").is_empty());
    assert!(grok_sessions(b"[]").is_empty());
}

#[test]
fn launcher_paths_cover_apps_and_skip_terminal_tools() {
    let t3 = candidate_paths(Tool::T3, "/h");
    assert_eq!(t3.len(), 6, "three T3 names × two roots");
    assert_eq!(t3[0], "/Applications/T3 Code (Nightly).app");
    assert_eq!(t3[1], "/h/Applications/T3 Code (Nightly).app");
    for tool in [Tool::Gemini, Tool::Copilot, Tool::Devin] {
        assert!(
            candidate_paths(tool, "/h").is_empty(),
            "terminal CLIs find their terminal from the process"
        );
    }
    assert_eq!(
        candidate_paths(Tool::Codex, "/h"),
        ["/Applications/Codex.app", "/h/Applications/Codex.app"]
    );
}

#[test]
fn ancestor_chain_walks_ppids_to_init() {
    // pid 100 → 50 → 1: the chain stops at launchd.
    let chain = ancestor_chain(100, |p| match p {
        100 => Some(50),
        50 => Some(1),
        _ => None,
    });
    assert_eq!(chain, [100, 50]);
    // A cycle stops instead of looping.
    let chain = ancestor_chain(7, Some);
    assert_eq!(chain, [7]);
    // Unreadable parent info stops the walk.
    let chain = ancestor_chain(9, |p| (p != 9).then_some(1));
    assert_eq!(chain, [9]);
}
