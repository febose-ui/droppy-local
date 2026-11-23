//! Batch 12 — agentwire.rs (NotchAgent wire), agentgit.rs, handoffs.rs,
//! and the AgentTerminalLauncher helpers appended to agents.rs.

use droppy_core::agentgit as ag;
use droppy_core::agents as a;
use droppy_core::agentwire as aw;
use droppy_core::board::{AgentKind, AgentRowModel, AgentWireState};
use droppy_core::handoffs as h;
use droppy_core::model::{AgentSession, ReplayKind, ReplayStep, Tool};
use std::collections::HashSet;

// MARK: - Wire decode

#[test]
fn wire_rejects_bad_lines() {
    assert_eq!(aw::MAX_LINE_BYTES, 256 * 1024);
    assert!(aw::decode(b"").is_none());
    assert!(aw::decode(b"not json").is_none());
    assert!(aw::decode(br#"{"type":"mystery"}"#).is_none());
    assert!(aw::decode(br#"{"no_type":1}"#).is_none());
    assert!(aw::decode(&vec![b'{'; aw::MAX_LINE_BYTES + 1]).is_none());
}

#[test]
fn wire_decodes_each_type() {
    let reg = aw::decode(
        br#"{"type":"register","agent_id":"a1","agent_type":"claude","repo_path":"/r","pid":42}"#,
    )
    .unwrap();
    match reg {
        aw::AgentMessage::Register(r) => {
            assert_eq!(r.agent_id, "a1");
            assert_eq!(r.agent_type, AgentKind::Claude);
            assert_eq!(r.pid, Some(42));
        }
        _ => panic!("expected register"),
    }

    let tel = aw::decode(
        br#"{"type":"telemetry","agent_id":"a1","agent_type":"codex","repo_path":"/r","state":"waiting_approval","tool":"Bash","command":"ls","exit_code":0,"accepts_steer":false,"commit_hash":"abc123"}"#,
    )
    .unwrap();
    match tel {
        aw::AgentMessage::Telemetry(t) => {
            assert_eq!(t.state, AgentWireState::WaitingApproval);
            assert_eq!(t.command.as_deref(), Some("ls"));
            assert_eq!(t.accepts_steer, Some(false));
            assert_eq!(t.commit_hash.as_deref(), Some("abc123"));
        }
        _ => panic!("expected telemetry"),
    }

    let req = aw::decode(
        br#"{"type":"approval_request","request_id":"r1","agent_id":"a1","agent_type":"claude","repo_path":"/r","tool":"Bash","command":"rm x"}"#,
    )
    .unwrap();
    match req {
        aw::AgentMessage::ApprovalRequest(r) => {
            assert_eq!(r.request_id, "r1");
            // Missing state defaults to waiting_approval.
            assert_eq!(r.state, AgentWireState::WaitingApproval);
        }
        _ => panic!("expected approval_request"),
    }

    let dec = aw::decode(
        br#"{"type":"approval_decision","request_id":"r1","decision":"always_allow","message":"ok"}"#,
    )
    .unwrap();
    match dec {
        aw::AgentMessage::ApprovalDecision(d) => {
            assert_eq!(d.decision, aw::DecisionKind::AlwaysAllow);
            assert_eq!(d.message.as_deref(), Some("ok"));
        }
        _ => panic!("expected approval_decision"),
    }

    let steer = aw::decode(br#"{"type":"steer","id":"s1","agent_id":"a1","text":"stop"}"#).unwrap();
    match steer {
        aw::AgentMessage::Steer(s) => assert_eq!(s.text, "stop"),
        _ => panic!("expected steer"),
    }

    let ack =
        aw::decode(br#"{"type":"ack","steer":{"id":"s1","agent_id":"a1","text":"go"}}"#).unwrap();
    match ack {
        aw::AgentMessage::Ack(a) => {
            assert_eq!(a.steer.unwrap().id, "s1");
        }
        _ => panic!("expected ack"),
    }
}

#[test]
fn wire_encode_injects_type_and_newline() {
    let message = aw::AgentMessage::Telemetry(aw::AgentTelemetry {
        agent_id: "a1".into(),
        agent_type: AgentKind::Codex,
        repo_path: "/r".into(),
        state: AgentWireState::Running,
        event: None,
        tool: Some("Bash".into()),
        command: None,
        prompt: None,
        files: Some(vec!["/f".into()]),
        exit_code: None,
        failed: None,
        commit_hash: None,
        pid: None,
        accepts_steer: None,
    });
    let line = aw::encode(&message);
    assert!(line.ends_with(b"\n"));
    let text = String::from_utf8(line).unwrap();
    // Snake_case keys, the type key inside, absent options omitted.
    assert!(text.contains("\"type\":\"telemetry\""));
    assert!(text.contains("\"agent_id\":\"a1\""));
    assert!(text.contains("\"agent_type\":\"codex\""));
    assert!(text.contains("\"repo_path\":\"/r\""));
    assert!(text.contains("\"state\":\"running\""));
    assert!(!text.contains("accepts_steer"));
    // Round-trips.
    let back = aw::decode(text.as_bytes()).unwrap();
    assert_eq!(back, message);
}

#[test]
fn wire_round_trip_all_types() {
    let messages = vec![
        aw::AgentMessage::Register(aw::AgentRegistration {
            agent_id: "a".into(),
            agent_type: AgentKind::Gemini,
            repo_path: "/r".into(),
            pid: None,
            transcript_path: Some("/t".into()),
        }),
        aw::AgentMessage::ApprovalDecision(aw::ApprovalDecision {
            request_id: "r".into(),
            decision: aw::DecisionKind::Deny,
            message: Some("because".into()),
        }),
        aw::AgentMessage::Ack(aw::AgentAck { steer: None }),
    ];
    for message in messages {
        let line = aw::encode(&message);
        assert_eq!(aw::decode(&line), Some(message));
    }
    // repoPath accessor.
    let reg = aw::AgentMessage::Register(aw::AgentRegistration {
        agent_id: "a".into(),
        agent_type: AgentKind::Other,
        repo_path: "/repo".into(),
        pid: None,
        transcript_path: None,
    });
    assert_eq!(reg.repo_path(), Some("/repo"));
    assert_eq!(reg.type_name(), "register");
    let ack = aw::AgentMessage::Ack(aw::AgentAck { steer: None });
    assert_eq!(ack.repo_path(), None);
    assert_eq!(ack.type_name(), "ack");
}

// MARK: - AgentGit

#[test]
fn worktree_slug_and_stamp() {
    assert_eq!(
        ag::slug("Fix the double checkout!"),
        "fix-the-double-checkout"
    );
    assert_eq!(ag::slug("!!!"), "task");
    // At most 5 words, 40 chars.
    assert_eq!(
        ag::slug("one two three four five six seven"),
        "one-two-three-four-five"
    );
    assert!(ag::slug(&"a".repeat(60)).len() <= 40);
    // Stamp is base-36 of unix % 1_000_000.
    assert_eq!(ag::worktree_stamp(1_000_000.0), "0");
    assert_eq!(ag::worktree_stamp(35.0), "z");
    assert_eq!(ag::worktree_stamp(36.0), "10");
    assert_eq!(ag::worktree_name("task here", 36.0), "task-here-10");
    assert_eq!(
        ag::worktree_root("/home/u", "repo"),
        "/home/u/.notchagent/worktrees/repo"
    );
    // Subfolder preserved.
    assert_eq!(
        ag::worktree_result("/repo/sub/dir", "/repo", "/wt/target"),
        "/wt/target/sub/dir"
    );
    assert_eq!(
        ag::worktree_result("/repo", "/repo", "/wt/target"),
        "/wt/target"
    );
}

#[test]
fn git_argument_builders() {
    assert_eq!(ag::REF_PREFIX, "refs/droppy/checkpoints/");
    assert_eq!(ag::top_level_args(), vec!["rev-parse", "--show-toplevel"]);
    assert_eq!(
        ag::commit_tree_args("tree1", Some("head9"), "npm test"),
        vec![
            "commit-tree",
            "tree1",
            "-p",
            "head9",
            "-m",
            "Droppy checkpoint: npm test"
        ]
    );
    // No HEAD → no -p.
    assert_eq!(
        ag::commit_tree_args("tree1", None, "x"),
        vec!["commit-tree", "tree1", "-m", "Droppy checkpoint: x"]
    );
    assert_eq!(
        ag::update_ref_args("id1", "c0"),
        vec!["update-ref", "refs/droppy/checkpoints/id1", "c0"]
    );
    assert_eq!(
        ag::delete_ref_args("id1"),
        vec!["update-ref", "-d", "refs/droppy/checkpoints/id1"]
    );
    assert_eq!(ag::read_tree_args("c0"), vec!["read-tree", "c0^{tree}"]);
    assert_eq!(
        ag::ls_tree_args("c0"),
        vec!["ls-tree", "-r", "--name-only", "-z", "c0"]
    );
    assert_eq!(
        ag::status_args(),
        vec!["status", "--porcelain", "--untracked-files=all"]
    );
    assert_eq!(ag::checkpoint_id(1700.0, "ABCDEF"), "1700000-abcdef");
    let env = ag::checkpoint_identity_env();
    assert!(env.contains(&("GIT_AUTHOR_NAME", "Droppy")));
    assert!(env.contains(&("GIT_COMMITTER_EMAIL", "droppy@localhost")));
}

#[test]
fn changed_files_parses_and_relativizes() {
    // Porcelain: 3-char status prefix, " -> " renames take the right side.
    let out = " M src/a.rs\n?? new.txt\nR  old.rs -> renamed.rs\n";
    assert_eq!(
        ag::porcelain_files(out),
        vec!["src/a.rs", "new.txt", "renamed.rs"]
    );
    // ls-tree is NUL-separated.
    assert_eq!(ag::ls_tree_files("a\0b/c\0"), vec!["a", "b/c"]);
    // Edited set relativised to the top, sorted.
    let edited: HashSet<String> = [
        "/top/z.rs".to_string(),
        "/top/a.rs".to_string(),
        "/other/x.rs".to_string(),
    ]
    .into_iter()
    .collect();
    assert_eq!(
        ag::changed_files(Some("/top"), &edited, None),
        vec!["/other/x.rs", "a.rs", "z.rs"]
    );
    // Empty edited → porcelain.
    let edited = HashSet::new();
    assert_eq!(
        ag::changed_files(Some("/top"), &edited, Some(" M f.rs\n")),
        vec!["f.rs"]
    );
    // No repo → plain sorted edited.
    let edited: HashSet<String> = ["b".to_string(), "a".to_string()].into_iter().collect();
    assert_eq!(ag::changed_files(None, &edited, None), vec!["a", "b"]);
}

// MARK: - AgentTerminalLauncher

#[test]
fn cli_tables_and_arguments() {
    assert_eq!(
        a::TERMINAL_TOOLS,
        [Tool::Claude, Tool::Codex, Tool::Opencode]
    );
    assert_eq!(a::cli_binary(Tool::Claude), Some("claude"));
    assert_eq!(a::cli_binary(Tool::T3), None);
    let folders = a::cli_folders("/h");
    assert_eq!(folders[0], "/h/.local/bin");
    assert!(folders.contains(&"/opt/homebrew/bin".to_string()));
    assert_eq!(
        a::start_arguments(Tool::Claude, "do it", Some("s1")),
        vec!["--session-id", "s1", "do it"]
    );
    assert_eq!(
        a::start_arguments(Tool::Claude, "do it", None),
        vec!["do it"]
    );
    assert_eq!(
        a::start_arguments(Tool::Opencode, "do it", None),
        vec!["--prompt", "do it"]
    );
    assert_eq!(
        a::resume_arguments(Tool::Claude, "s1"),
        Some(vec!["--resume".to_string(), "s1".to_string()])
    );
    assert_eq!(
        a::resume_arguments(Tool::Codex, "s1"),
        Some(vec!["resume".to_string(), "s1".to_string()])
    );
    assert_eq!(
        a::resume_arguments(Tool::Opencode, "s1"),
        Some(vec!["--session".to_string(), "s1".to_string()])
    );
    assert_eq!(a::resume_arguments(Tool::T3, "s1"), None);
}

#[test]
fn shell_quote_and_launch_script() {
    assert_eq!(a::shell_quote("plain"), "'plain'");
    assert_eq!(a::shell_quote("it's"), "'it'\\''s'");
    let script = a::terminal_launch_script(
        "/h/.local/bin/claude",
        &[
            "--session-id".to_string(),
            "s1".to_string(),
            "do it".to_string(),
        ],
        "/repo/dir",
    );
    assert!(script.starts_with("#!/bin/zsh -l\nrm -f -- \"$0\"\n"));
    assert!(script
        .contains("cd -- '/repo/dir' || { echo 'Droppy: can'\\''t open /repo/dir'; exit 1; }"));
    assert!(script.contains("exec '/h/.local/bin/claude' '--session-id' 's1' 'do it'"));
    assert!(script.ends_with('\n'));
    assert_eq!(a::handoff_dir("/h"), "/h/.notchagent/handoff");
}

#[test]
fn terminal_device_and_can_resume() {
    // NODEV/0 → None (the dev_t trap fix).
    assert_eq!(a::terminal_device(u32::MAX), None);
    assert_eq!(a::terminal_device(0), None);
    assert_eq!(a::terminal_device(0x0102_0004), Some(0x0102_0004));
    let mut session = AgentSession {
        tool: Tool::Claude,
        native_session_id: Some("id".into()),
        repo_path: Some("/r".into()),
        is_working: false,
        ..AgentSession::default()
    };
    assert!(a::can_resume(&session, true));
    assert!(!a::can_resume(&session, false)); // no CLI
    session.is_working = true;
    assert!(!a::can_resume(&session, true));
    // T3 can't be resumed by id.
    session.is_working = false;
    session.tool = Tool::T3;
    assert!(!a::can_resume(&session, true));
    // Scripts carry the tty.
    assert!(a::terminal_script("/dev/ttys004").contains("\"/dev/ttys004\""));
    assert!(a::iterm_script("t").contains("tell application \"iTerm2\""));
}

// MARK: - Handoffs

fn session(
    id: &str,
    tool: Tool,
    native: Option<&str>,
    repo: Option<&str>,
    started: f64,
) -> AgentSession {
    AgentSession {
        id: id.to_string(),
        tool,
        native_session_id: native.map(str::to_string),
        repo_path: repo.map(str::to_string),
        started_at: started,
        ..AgentSession::default()
    }
}

#[test]
fn add_record_caps_at_200() {
    let launch = h::AgentLaunch {
        tool: "Codex".into(),
        folder: "/r".into(),
        launched_at: 0.0,
        session_id: None,
        worktree_of: None,
    };
    let mut records: Vec<h::AgentHandoff> = (0..200)
        .map(|i| h::AgentHandoff {
            id: format!("h{i}"),
            from_key: "k".into(),
            from_tool: "Codex".into(),
            launch: launch.clone(),
            task: "t".into(),
        })
        .collect();
    records = h::add_record(
        &records,
        h::AgentHandoff {
            id: "new".into(),
            from_key: "k".into(),
            from_tool: "Codex".into(),
            launch,
            task: "t".into(),
        },
    );
    assert_eq!(records.len(), 200);
    assert_eq!(records[0].id, "h1"); // h0 fell off
    assert_eq!(records[199].id, "new");
    assert_eq!(h::HANDOFFS_KEY, "agents.handoffs.v1");
}

#[test]
fn first_line_skips_blanks() {
    assert_eq!(h::first_line("\n\n  \nreal task\nmore"), "real task");
    assert_eq!(h::first_line("one"), "one");
    assert_eq!(h::first_line(""), "");
}

#[test]
fn session_for_launch_matching() {
    let sessions = vec![
        session("s1", Tool::Claude, Some("n1"), Some("/repo"), 500.0),
        session("s2", Tool::Codex, None, Some("/repo"), 500.0),
        session("s3", Tool::Codex, None, Some("/repo"), 620.0),
    ];
    // Claude by session id (case-insensitive).
    let launch = h::AgentLaunch {
        tool: "Claude Code".into(),
        folder: "/any".into(),
        launched_at: 0.0,
        session_id: Some("N1".into()),
        worktree_of: None,
    };
    assert_eq!(h::session_for_launch(&launch, &sessions).unwrap().id, "s1");
    // Codex by folder: s2 started >60s before launch → only s3 qualifies.
    let launch = h::AgentLaunch {
        tool: "Codex".into(),
        folder: "/repo".into(),
        launched_at: 600.0,
        session_id: None,
        worktree_of: None,
    };
    assert_eq!(h::session_for_launch(&launch, &sessions).unwrap().id, "s3");
    // Looser window lets both in — the earliest wins.
    let launch = h::AgentLaunch {
        tool: "Codex".into(),
        folder: "/repo".into(),
        launched_at: 550.0,
        session_id: None,
        worktree_of: None,
    };
    assert_eq!(h::session_for_launch(&launch, &sessions).unwrap().id, "s2");
    // Unknown tool raw → None.
    let launch = h::AgentLaunch {
        tool: "Nonsense".into(),
        folder: "/repo".into(),
        launched_at: 0.0,
        session_id: None,
        worktree_of: None,
    };
    assert!(h::session_for_launch(&launch, &sessions).is_none());
}

#[test]
fn handoff_task_text() {
    let steps = vec![
        ReplayStep {
            id: 1,
            kind: ReplayKind::Prompt,
            text: "fix it".into(),
            date: 0.0,
        },
        ReplayStep {
            id: 2,
            kind: ReplayKind::Allowed,
            text: "npm test".into(),
            date: 0.0,
        },
        ReplayStep {
            id: 3,
            kind: ReplayKind::Edit,
            text: "edited a.rs".into(),
            date: 0.0,
        },
        ReplayStep {
            id: 4,
            kind: ReplayKind::Other,
            text: "Checkpoint saved: c1".into(),
            date: 0.0,
        },
    ];
    let files = vec!["a.rs".to_string(), "b.rs".to_string()];
    let text = h::handoff_task("Codex", "shop", "fix the bug", &steps, &files, |s| {
        s.to_string()
    });
    assert!(text.starts_with("Picking up from Codex in shop.\n\nTask: fix the bug"));
    // allowed + checkpoint steps excluded.
    assert!(text.contains("What it did so far:\n- fix it\n- edited a.rs"));
    assert!(!text.contains("npm test"));
    assert!(!text.contains("Checkpoint saved"));
    assert!(text.contains("Files it changed:\n- a.rs\n- b.rs"));
    assert!(text.ends_with("Review what's there and carry on from where it stopped."));
    // Redact seam applies to the whole text.
    let text = h::handoff_task("Codex", "p", "t", &[], &[], |_| "REDACTED".into());
    assert_eq!(text, "REDACTED");
    // >20 files → "and N more".
    let files: Vec<String> = (0..25).map(|i| format!("f{i}")).collect();
    let text = h::handoff_task("C", "p", "t", &[], &files, |s| s.to_string());
    assert!(text.contains("- and 5 more"));
}

#[test]
fn links_to_and_from() {
    let claude = session("s1", Tool::Claude, Some("n1"), Some("/repo"), 0.0);
    let codex = session("s2", Tool::Codex, Some("n2"), Some("/repo"), 100.0);
    let sessions = vec![claude.clone(), codex.clone()];

    // A row for each session (monitor-linked).
    let row_claude = AgentRowModel {
        id: "row-c".into(),
        title: "c".into(),
        project: "p".into(),
        tool_name: "Claude Code".into(),
        state: droppy_core::board::AgentDisplayState::Running,
        detail: None,
        since: 0.0,
        hook_id: None,
        can_steer: true,
        monitor: Some(&claude),
        via_name: None,
        last_line: None,
        files_edited: 0,
    };
    let row_codex = AgentRowModel {
        id: "row-x".into(),
        title: "x".into(),
        project: "p".into(),
        tool_name: "Codex".into(),
        state: droppy_core::board::AgentDisplayState::Running,
        detail: None,
        since: 0.0,
        hook_id: Some("hook-x".into()),
        can_steer: true,
        monitor: Some(&codex),
        via_name: None,
        last_line: None,
        files_edited: 0,
    };
    let rows: Vec<&AgentRowModel> = vec![&row_claude, &row_codex];

    // Claude handed to Codex — codex's session started after launch.
    let record = h::AgentHandoff {
        id: "h1".into(),
        from_key: "n1".into(),
        from_tool: "Claude Code".into(),
        launch: h::AgentLaunch {
            tool: "Codex".into(),
            folder: "/repo".into(),
            launched_at: 50.0,
            session_id: None,
            worktree_of: None,
        },
        task: "carry on\nsecond line".into(),
    };
    // key_for_row uses native id (lowercased) — hook_id only as fallback.
    assert_eq!(h::key_for_row(&row_claude).as_deref(), Some("n1"));
    let no_monitor = AgentRowModel {
        monitor: None,
        ..row_claude.clone()
    };
    // monitor None → hook_id.
    let mut hooked = no_monitor;
    hooked.hook_id = Some("HookID".into());
    assert_eq!(h::key_for_row(&hooked).as_deref(), Some("hookid"));

    // From claude's view (key "n1"): a .to link pointing at codex's row.
    let links = h::links(std::slice::from_ref(&record), Some("n1"), &rows, &sessions);
    assert_eq!(links.len(), 1);
    assert_eq!(links[0].direction, h::LinkDirection::To);
    assert_eq!(links[0].tool, "Codex");
    assert_eq!(links[0].task, "carry on");
    assert_eq!(links[0].row_id.as_deref(), Some("row-x"));

    // From codex's view (key "n2"): a .from link back to claude's row.
    let links = h::links(&[record], Some("n2"), &rows, &sessions);
    assert_eq!(links.len(), 1);
    assert_eq!(links[0].direction, h::LinkDirection::From);
    assert_eq!(links[0].id, "h1-from");
    assert_eq!(links[0].tool, "Claude Code");
    assert_eq!(links[0].row_id.as_deref(), Some("row-c"));

    // No key → no links.
    assert!(h::links(&[], None, &rows, &sessions).is_empty());
}
