//! `AgentBoard` join + `AgentDisplayState` + names/durations — mirrors the
//! Agents-page row contracts.

use droppy_core::board::*;
use droppy_core::model::{AgentSession, ReplayKind, ReplayStep, Tool};

fn session(id: &str) -> AgentSession {
    AgentSession {
        id: id.into(),
        tool: Tool::Codex,
        project: "shop".into(),
        task: "fix the bug".into(),
        status_since: 1_000.0,
        is_working: true,
        ..Default::default()
    }
}

fn hook(id: &str) -> HookSession {
    HookSession {
        id: id.into(),
        kind: AgentKind::Claude,
        repo_path: "/work/shop".into(),
        state: AgentWireState::Running,
        started_at: 900.0,
        last_event_at: 990.0,
        ..Default::default()
    }
}

#[test]
fn row_states_most_urgent_first() {
    let now = 1_000.0;
    let mut obs = session("obs");
    obs.is_working = false;
    obs.status_since = now - 20.0 * 60.0;
    let mut done = session("done");
    done.is_working = false;
    done.status_since = now - 5.0 * 60.0;
    let run = session("run");
    let mut failed = session("err");
    failed.failed = true;
    let mut wait = session("wait");
    wait.waiting_for = Some("needs your approval".into());

    let sessions = [obs, done, run, failed, wait];
    let rows = rows(&sessions, &[], &[], now);
    let states: Vec<_> = rows.iter().map(|r| r.state).collect();
    assert_eq!(
        states,
        [
            AgentDisplayState::Waiting,
            AgentDisplayState::Errored,
            AgentDisplayState::Running,
            AgentDisplayState::Done,
            AgentDisplayState::Observing
        ]
    );
    assert_eq!(mood(&rows), AgentDisplayState::Waiting);
}

#[test]
fn stuck_quotes_the_quiet_heartbeat() {
    let now = 1_000.0;
    let mut s = session("s1");
    s.native_session_id = Some("abc".into());
    s.is_running_command = false;
    s.last_activity_at = Some(now - 11.0 * 60.0); // monitor quiet 11m
    let mut h = hook("ABC"); // joins case-insensitively
    h.last_event_at = now - 30.0; // hook still pinging
    let sessions = [s];
    let hooks = [h];
    let rows = rows(&sessions, &hooks, &[], now);
    assert_eq!(rows[0].state, AgentDisplayState::Stuck);
    assert_eq!(rows[0].detail.as_deref(), Some("quiet for 11m"));
}

#[test]
fn pending_approval_joins_and_wins() {
    let now = 1_000.0;
    let mut s = session("s1");
    s.native_session_id = Some("ZZZ".into());
    s.status_since = now - 300.0;
    let pending = vec![PendingApproval {
        agent_id: "zzz".into(),
        received_at: now - 10.0,
    }];
    let sessions = [s];
    let rows = rows(&sessions, &[], &pending, now);
    assert_eq!(rows[0].state, AgentDisplayState::Waiting);
    assert_eq!(rows[0].since, now - 10.0); // waits since approval, not status
}

#[test]
fn hook_only_sessions_and_quiet_window() {
    let now = 1_000.0;
    let mut running = hook("h1");
    running.last_event_at = now - 60.0; // quiet < 120s → Running
    let mut silent = hook("h2");
    silent.state = AgentWireState::Idle;
    silent.last_event_at = now - 5.0 * 60.0; // quiet < 15m → Done row
    let mut ancient = hook("h3");
    ancient.last_event_at = now - 20.0 * 60.0; // quiet ≥ 15m → dropped
    let pending = vec![PendingApproval {
        agent_id: "H4".into(),
        received_at: now - 5.0,
    }];
    let mut waiting = hook("H4");
    waiting.last_event_at = now - 60.0 * 60.0; // ancient, but pending keeps it

    let hooks = [running, silent, ancient, waiting];
    let rows = rows(&[], &hooks, &pending, now);
    let states: Vec<_> = rows.iter().map(|r| (r.id.clone(), r.state)).collect();
    assert_eq!(states.len(), 3);
    assert_eq!(states[0], ("hook-H4".into(), AgentDisplayState::Waiting));
    assert!(states
        .iter()
        .any(|(id, st)| id == "hook-h1" && *st == AgentDisplayState::Running));
    assert!(states
        .iter()
        .any(|(id, st)| id == "hook-h2" && *st == AgentDisplayState::Done));
    assert_eq!(rows[0].detail.as_deref(), Some("needs approval"));
}

#[test]
fn row_text_helpers() {
    let mut s = session("s1");
    s.repo_path = Some("/home/x/.t3/scratch".into());
    s.project = "No project".into();
    s.task = "Optimise battery".into();
    s.started_at = 900.0;
    let row = AgentRowModel {
        id: s.id.clone(),
        title: s.task.clone(),
        project: s.project.clone(),
        tool_name: s.tool.name().to_string(),
        state: AgentDisplayState::Running,
        detail: Some("editing checkout.ts".into()),
        since: 950.0,
        hook_id: None,
        can_steer: false,
        monitor: Some(&s),
        via_name: Some("T3".into()),
        last_line: None,
        files_edited: 0,
    };
    assert!(!row.has_real_project());
    assert!(row.has_real_title());
    assert_eq!(row.headline(), "Optimise battery");
    assert_eq!(row.status_line(), "Running · editing checkout.ts");
    assert_eq!(
        row.state_line(),
        "Running · editing checkout.ts · Codex · No project"
    );
    // No last line: caption falls to the real title, then "Codex · open 1m".
    let row2 = AgentRowModel {
        last_line: None,
        title: "Working in shop".into(),
        ..row
    };
    assert_eq!(row2.caption(1_000.0), "Codex · open 1m");

    assert_eq!(agent_names_short("Claude Code"), "Claude");
    assert_eq!(agent_names_short("Gemini CLI"), "Gemini");
    assert_eq!(agent_names_short("Cursor Agent"), "Cursor");
    assert_eq!(agent_names_short("Codex"), "Codex");
    assert_eq!(agent_duration(42.0, true), "42s");
    assert_eq!(agent_duration(243.0, true), "4m 3s");
    assert_eq!(agent_duration(243.0, false), "4m");
    assert_eq!(agent_duration(3900.0, true), "1h 5m");
    assert_eq!(agent_duration(180_000.0, true), "2d 2h");
    assert_eq!(agent_short_elapsed(30.0, false), "<1m");
    assert_eq!(agent_short_elapsed(30.0, true), "just now");
    assert_eq!(agent_short_elapsed(240.0, true), "4m ago");
}

#[test]
fn hook_join_supplies_task_and_last_line() {
    let now = 1_000.0;
    let mut s = session("s1");
    s.native_session_id = Some("abc".into());
    s.task = "monitor task".into();
    let mut h = hook("abc");
    h.task = Some("hook task".into());
    h.steps = vec![ReplayStep {
        id: 1,
        kind: ReplayKind::Ran,
        text: "Ran npm test".into(),
        date: 0.0,
    }];
    let sessions = [s];
    let hooks = [h];
    let rows = rows(&sessions, &hooks, &[], now);
    assert_eq!(rows[0].title, "hook task");
    assert_eq!(rows[0].last_line.as_deref(), Some("Ran npm test"));
    assert!(rows[0].can_steer); // Claude hooks steer
}
