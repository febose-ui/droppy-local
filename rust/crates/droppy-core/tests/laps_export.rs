use droppy_core::board::{AgentKind, AgentWireState, HookSession};
use droppy_core::lapboard::{Lap, Step, LONGEST_WORKING_GAP};
use droppy_core::laps::*;
use droppy_core::model::{ReplayKind, ReplayStep};
use std::collections::{HashMap, HashSet};

fn redact(s: &str) -> String {
    s.replace("hunter2", "•••")
}

fn ev(kind: LogEventKind, date: f64) -> LogEvent {
    LogEvent { kind, date }
}

fn lap_fixture() -> Lap {
    Lap {
        id: "claude-abc".into(),
        agent: "Claude Code".into(),
        repo_path: "/Users/u/shop".into(),
        task: Some("Fix billing".into()),
        started_at: 100.0,
        ended_at: 700.0,
        agent_seconds: 300.0,
        hands_on_seconds: Some(60.0),
        step_ins: 2,
        commits: vec!["1a2b3c4".into()],
        files_modified: 3,
        steps: vec![
            Step {
                kind: ReplayKind::Prompt,
                text: "You asked: fix".into(),
                date: 100.0,
                exit_code: None,
            },
            Step {
                kind: ReplayKind::Committed,
                text: "Committed · 2 files".into(),
                date: 500.0,
                exit_code: None,
            },
            Step {
                kind: ReplayKind::Steered,
                text: "You: now this".into(),
                date: 600.0,
                exit_code: None,
            },
        ],
        edited_paths: HashMap::new(),
    }
}

fn session_fixture(repo: &str, steps: Vec<ReplayStep>) -> HookSession {
    HookSession {
        id: "s1".into(),
        kind: AgentKind::Claude,
        repo_path: repo.into(),
        state: AgentWireState::Running,
        started_at: 0.0,
        last_event_at: 0.0,
        task: None,
        activity: None,
        steps,
        edited_files: HashSet::new(),
    }
}

#[test]
fn is_commit_matches_boundaries() {
    assert!(is_commit("git commit -m x"));
    assert!(is_commit("cd x && git commit -m y"));
    assert!(is_commit("git -C /repo commit -m y"));
    assert!(is_commit("a | git commit"));
    assert!(!is_commit("gitcommit"));
    assert!(!is_commit("git commits"));
    assert!(is_commit("echo git commit")); // space boundary matches
}

#[test]
fn commit_hash_parses_output() {
    assert_eq!(
        commit_hash("[main 1a2b3c4] Fix checkout"),
        Some("1a2b3c4".to_string())
    );
    assert_eq!(
        commit_hash("[main (root-commit) 0badf00d] x"),
        Some("0badf00d".to_string())
    );
    assert_eq!(commit_hash("nothing here"), None);
}

#[test]
fn first_line_caps_at_160() {
    assert_eq!(first_line("a\nb\nc"), "a");
    let long = "x".repeat(200);
    let got = first_line(&long);
    assert!(got.ends_with('…') && got.chars().count() == 161);
}

#[test]
fn build_lap_counts_steps_commits_files() {
    let events = vec![
        ev(LogEventKind::Prompt("fix hunter2".into()), 0.0),
        ev(LogEventKind::Edit(vec!["/a/one.rs".into()]), 10.0),
        ev(LogEventKind::Edit(vec!["/a/two.rs".into()]), 20.0),
        ev(
            LogEventKind::Ran {
                command: "git commit -m done".into(),
                exit_code: Some(0),
                output: Some("[main abc1234] done".into()),
            },
            30.0,
        ),
        ev(LogEventKind::Prompt("more".into()), 40.0),
        ev(
            LogEventKind::Ran {
                command: "make".into(),
                exit_code: Some(2),
                output: None,
            },
            50.0,
        ),
    ];
    let lap = build_lap("l1", "claude", "/repo", Some("task"), &events, redact).unwrap();
    assert_eq!(lap.step_ins, 1);
    assert_eq!(lap.commits, vec!["abc1234".to_string()]);
    assert_eq!(lap.files_modified, 2);
    // Gaps: 10+10+10+10 = 40 — a prompt adds nothing and the next gap
    // measures from the prompt's own date.
    assert_eq!(lap.agent_seconds, 40.0);
    // Redaction applied to prompt and title.
    assert!(lap.steps.iter().any(|s| s.text == "You asked: fix •••"));
    assert_eq!(lap.task.as_deref(), Some("task"));
}

#[test]
fn build_lap_caps_working_gap() {
    let events = vec![
        ev(LogEventKind::Agent, 0.0),
        ev(
            LogEventKind::Ran {
                command: "x".into(),
                exit_code: Some(0),
                output: None,
            },
            10_000.0,
        ),
    ];
    let lap = build_lap("l", "a", "/r", None, &events, redact).unwrap();
    assert_eq!(lap.agent_seconds, LONGEST_WORKING_GAP);
}

#[test]
fn build_lap_failed_commit_is_not_committed() {
    let events = vec![
        ev(LogEventKind::Edit(vec!["/x".into()]), 0.0),
        ev(
            LogEventKind::Ran {
                command: "git commit -m x".into(),
                exit_code: Some(1),
                output: None,
            },
            5.0,
        ),
    ];
    let lap = build_lap("l", "a", "/r", None, &events, redact).unwrap();
    assert!(lap.commits.is_empty());
    assert_eq!(lap.steps.last().unwrap().kind, ReplayKind::Failed);
    assert_eq!(lap.steps.last().unwrap().text, "Failed: git commit -m x");
}

#[test]
fn user_text_filters_injected() {
    let clean = |s: &str| Some(s.to_string());
    assert_eq!(user_text("  hello  ", clean), Some("hello".to_string()));
    assert!(user_text("# AGENTS.md instructions\nx", clean).is_none());
    assert!(user_text("<environment_context>x", clean).is_none());
    assert!(user_text("Caveat: x", clean).is_none());
    assert_eq!(
        user_text(&"y".repeat(500), clean).unwrap().chars().count(),
        400
    );
}

#[test]
fn lap_title_strips_prefixes() {
    assert_eq!(lap_title("# Task: Fix checkout"), "Fix checkout");
    assert_eq!(lap_title("## Fix checkout\nrest"), "Fix checkout");
    assert_eq!(lap_title("plain"), "plain");
}

#[test]
fn is_hidden_covers_subpaths() {
    let hidden = vec!["~/secret".to_string(), "/work".to_string()];
    // standardize_path expands ~ under the user's home — test the non-tilde case.
    assert!(is_hidden("/work", &hidden));
    assert!(is_hidden("/work/inner/deep", &hidden));
    assert!(!is_hidden("/workshop", &hidden));
    assert!(!is_hidden("/other", &hidden));
}

#[test]
fn away_summary_headline_and_sentences() {
    let summary = AwaySummary {
        since: 0.0,
        until: 100.0,
        lines: vec![
            AwayLine {
                agent: "Codex".into(),
                project: "shop".into(),
                steps: 9,
                commits: 1,
                failures: 0,
                task: Some("Fix billing".into()),
            },
            AwayLine {
                agent: "Claude".into(),
                project: "site".into(),
                steps: 3,
                commits: 0,
                failures: 2,
                task: None,
            },
        ],
        waiting: 1,
        waiting_agents: vec!["Claude Code".into()],
    };
    assert_eq!(summary.commits(), 1);
    assert_eq!(
        summary.headline(),
        "2 agents ran · 1 commit · 1 waiting for you"
    );
    assert_eq!(
        summary.sentences(),
        "Codex shipped 1 commit in shop: Fix billing. Claude hit 2 failures in site. Claude Code needs your approval."
    );
}

#[test]
fn lines_from_laps_excludes_prompt_and_steered() {
    let lap = lap_fixture();
    // Window covers everything.
    let lines = lines_from_laps(std::slice::from_ref(&lap), 0.0, 1000.0, |l| l.agent.clone());
    assert_eq!(lines.len(), 1);
    assert_eq!(lines[0].steps, 1); // only the committed step counts
    assert_eq!(lines[0].commits, 1);
    // Narrow window with no qualifying steps → nil line.
    let none = lines_from_laps(&[lap], 50.0, 90.0, |l| l.agent.clone());
    assert!(none.is_empty());
}

#[test]
fn away_make_sorted_most_shipped_first() {
    let mk = |kind, date| ReplayStep {
        id: 0,
        kind,
        text: "x".into(),
        date,
    };
    let a = session_fixture("/r/alpha", vec![mk(ReplayKind::Ran, 5.0)]);
    let b = session_fixture(
        "/r/beta",
        vec![mk(ReplayKind::Committed, 5.0), mk(ReplayKind::Ran, 6.0)],
    );
    let s = away_make(&[a.clone(), b], 1, 0.0, 10.0, &["Codex".to_string()]).unwrap();
    assert_eq!(s.lines[0].project, "beta");
    assert_eq!(s.waiting, 1);
    // Nothing in window + no pending → None.
    assert!(away_make(std::slice::from_ref(&a), 0, 50.0, 60.0, &[]).is_none());
    // Empty lines but pending → Some.
    assert!(away_make(&[a], 2, 50.0, 60.0, &[]).is_some());
}

#[test]
fn mask_rules_cover_paths_hosts_ips() {
    let got = mask("/Users/arush/acme repo by me@mac.local at 10.0.0.1", redact);
    // user@host.tld is replaced wholesale by the second rule.
    assert_eq!(got, "~/acme repo by •••@••• at •••");
    let segs = mask_segments("edit /Users/arush/acme", redact);
    assert_eq!(
        segs,
        vec![
            MaskSegment {
                text: "edit ".into(),
                masked: false
            },
            MaskSegment {
                text: "~".into(),
                masked: true
            },
            MaskSegment {
                text: "/acme".into(),
                masked: false
            },
        ]
    );
}

#[test]
fn preview_lines_dedupes_and_limits() {
    let mut lap = lap_fixture();
    lap.steps.push(Step {
        kind: ReplayKind::Ran,
        text: "cd /Users/arush/x && ls".into(),
        date: 650.0,
        exit_code: None,
    });
    lap.steps.push(Step {
        kind: ReplayKind::Ran,
        text: "cd /Users/arush/x && ls".into(),
        date: 660.0,
        exit_code: None,
    });
    let lines = preview_lines(&[lap], 3, redact);
    assert_eq!(lines.len(), 1); // deduped
    assert!(lines[0].iter().any(|s| s.masked));
}

#[test]
fn export_totals_and_leverage() {
    let mut unmeasured = lap_fixture();
    unmeasured.hands_on_seconds = None;
    let t = export_totals(std::slice::from_ref(&unmeasured));
    assert_eq!(t.agent_minutes, 5);
    assert_eq!(t.hands_on_minutes, None);
    assert_eq!(t.hands_on_text(), "—");
    assert_eq!(t.leverage_text(), "—");
    let measured = export_totals(&[lap_fixture()]);
    assert_eq!(measured.hands_on_minutes, Some(1));
    assert_eq!(measured.leverage_text(), "5.0×");
}

#[test]
fn export_markdown_levels() {
    let lap = lap_fixture();
    let fmt = |t: f64| format!("t{t}");
    let clean = |s: &str| s.to_string();
    let stats = export_markdown(std::slice::from_ref(&lap), ExportLevel::Stats, fmt, clean);
    assert!(stats.contains("# Agent laps"));
    assert!(!stats.contains("> Fix billing"));
    assert!(!stats.contains("Shipped:"));
    let summary = export_markdown(std::slice::from_ref(&lap), ExportLevel::Summary, fmt, clean);
    assert!(summary.contains("> Fix billing"));
    assert!(summary.contains("Shipped: Committed · 2 files"));
    assert!(!summary.contains("1. You asked"));
    let replay = export_markdown(std::slice::from_ref(&lap), ExportLevel::Replay, fmt, clean);
    assert!(replay.contains("1. You asked: fix"));
}

#[test]
fn export_json_shape() {
    let lap = lap_fixture();
    let clean = |s: &str| s.to_string();
    let v = export_json(
        std::slice::from_ref(&lap),
        ExportLevel::Replay,
        |t| format!("iso{t}"),
        clean,
    );
    assert_eq!(v["level"], "replay");
    assert_eq!(v["totals"]["laps"], 1);
    assert_eq!(
        v["laps"][0]["commit_hashes"],
        serde_json::json!(["1a2b3c4"])
    );
    assert_eq!(
        v["laps"][0]["steps"][0]["kind"],
        serde_json::json!("prompt")
    );
    let stats = export_json(
        std::slice::from_ref(&lap),
        ExportLevel::Stats,
        |t| format!("iso{t}"),
        clean,
    );
    assert!(stats["laps"][0].get("commit_hashes").is_none());
}
