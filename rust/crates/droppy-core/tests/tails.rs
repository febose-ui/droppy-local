//! Transcript-tail + process-scanner fixtures — the digest semantics the
//! Agents page depends on: newest-first walks, follow-up nudges, folded
//! replies, six-step caps, tool-name fallback, CPU-share working state.

use droppy_core::model::{ReplayKind, Tool};
use droppy_core::tails::*;
use std::collections::HashSet;

fn lines(jsonl: &str) -> Vec<&[u8]> {
    jsonl
        .lines()
        .filter(|l| !l.is_empty())
        .map(str::as_bytes)
        .collect()
}

#[test]
fn claude_tail_picks_task_activity_reply_and_steps() {
    let jsonl = r#"{"type":"user","timestamp":"2026-11-22T01:00:00Z","message":{"content":"refactor the tray store please"}}
{"type":"assistant","timestamp":"2026-11-22T01:01:00Z","message":{"content":[{"type":"text","text":"On it."},{"type":"tool_use","name":"Edit","input":{"file_path":"/r/tray.rs"}}]}}
{"type":"assistant","timestamp":"2026-11-22T01:02:00Z","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"cargo test --workspace --quiet"}}]}}
{"type":"assistant","timestamp":"2026-11-22T01:03:00Z","message":{"content":[{"type":"text","text":"All green — 41 tests pass."}]}}"#;
    let d = read_claude_tail(&lines(jsonl));
    assert_eq!(d.task.as_deref(), Some("refactor the tray store please"));
    assert_eq!(
        d.activity.as_deref(),
        Some("Running a command"),
        "the newest tool_use is the activity"
    );
    assert_eq!(d.last_reply.as_deref(), Some("All green — 41 tests pass."));
    // Six-step cap, oldest first after finalize.
    assert_eq!(d.recent_steps[0].kind, ReplayKind::Prompt);
    assert!(d
        .recent_steps
        .iter()
        .any(|s| s.kind == ReplayKind::Edit && s.text == "Edited tray.rs"));
}

#[test]
fn claude_tail_keeps_a_nudge_only_without_a_real_prompt() {
    let nudge_only = r#"{"type":"user","message":{"content":"ok go"}}"#;
    assert_eq!(
        read_claude_tail(&lines(nudge_only)).task.as_deref(),
        Some("ok go")
    );

    let real_and_nudge = r#"{"type":"user","message":{"content":"please implement the whole feature set"}}
{"type":"user","message":{"content":"continue"}}"#;
    // Newest first: "continue" is seen first, but it's a nudge — the real
    // prompt behind it still wins.
    assert_eq!(
        read_claude_tail(&lines(real_and_nudge)).task.as_deref(),
        Some("please implement the whole feature set")
    );
}

#[test]
fn claude_tail_steps_cap_at_six_and_mcp_names_read_plain() {
    let tool_lines: String = (0..8).map(|i| format!(
        r#"{{"type":"assistant","message":{{"content":[{{"type":"tool_use","name":"mcp__t3_code__tool_{i}","input":{{}}}}]}}}}"#
    )).collect::<Vec<_>>().join("\n");
    let d = read_claude_tail(&lines(&tool_lines));
    assert_eq!(d.recent_steps.len(), 6, "the cap is six newest");
    assert_eq!(
        d.recent_steps.last().unwrap().text,
        "Used tool 7",
        "an mcp__x__y name drops to its last segment with spaces"
    );
}

#[test]
fn codex_tail_reads_status_prompt_reply_and_tools() {
    let jsonl = r#"{"type":"response_item","timestamp":"2026-11-22T02:00:00Z","payload":{"type":"message","role":"user","content":[{"text":"ship the feature"}]}}
{"type":"response_item","timestamp":"2026-11-22T02:01:00Z","payload":{"type":"function_call","name":"shell","arguments":"{\"command\":\"ls -la\"}"}}
{"type":"response_item","timestamp":"2026-11-22T02:02:00Z","payload":{"type":"message","role":"assistant","content":[{"text":"Done"},{"text":"next"}]}}
{"type":"event_msg","timestamp":"2026-11-22T02:03:00Z","payload":{"type":"task_started"}}
{"type":"event_msg","timestamp":"2026-11-22T02:04:00Z","payload":{"type":"task_complete"}}"#;
    let d = read_codex_tail(&lines(jsonl));
    assert!(!d.is_working, "the newest status event is task_complete");
    assert_eq!(d.task.as_deref(), Some("ship the feature"));
    assert_eq!(
        d.activity.as_deref(),
        Some("Running ls"),
        "command_words shortens to the head word"
    );
    assert_eq!(d.last_reply.as_deref(), Some("Done next"));
    assert_eq!(
        d.status_since,
        Some(droppy_core::text::iso_date("2026-11-22T02:04:00Z").unwrap())
    );
}

#[test]
fn codex_tail_a_running_run_is_working() {
    let jsonl = r#"{"type":"event_msg","timestamp":"2026-11-22T02:00:00Z","payload":{"type":"task_started"}}
{"type":"response_item","timestamp":"2026-11-22T02:01:00Z","payload":{"type":"custom_tool_call","name":"apply_patch","input":"{}"}}"#;
    let d = read_codex_tail(&lines(jsonl));
    assert!(d.is_working);
    assert_eq!(d.activity.as_deref(), Some("Editing files"));
    assert_eq!(d.recent_steps.last().unwrap().kind, ReplayKind::Edit);
}

#[test]
fn tail_lines_drops_the_partial_first_line() {
    // >2 MB input → tail seek, first line fragment dropped.
    let big = format!(
        "{}{}",
        "x".repeat(2_100_000),
        "\n{\"type\":\"user\"}\n{\"type\":\"user\"}"
    );
    let got = tail_lines(big.as_bytes(), big.len() as u64);
    assert_eq!(got.len(), 2);
    // Small input keeps every line.
    let small = "a\nb\nc";
    assert_eq!(tail_lines(small.as_bytes(), small.len() as u64).len(), 3);
}

#[test]
fn names_and_ids_match_the_swift_shapes() {
    assert_eq!(project_name("/work/scratch/thing"), "Scratch");
    assert_eq!(project_name("/work/repo"), "repo");
    assert_eq!(
        claude_folder_name("/Users/x/Code Repo"),
        "-Users-x-Code-Repo"
    );
    assert_eq!(
        codex_native_id("rollout-550e8400-e29b-41d4-a716-446655440000"),
        Some("550e8400-e29b-41d4-a716-446655440000".to_string())
    );
    assert_eq!(codex_native_id("short"), None);
    assert_eq!(
        codex_header(br#"{"payload":{"cwd":"/r/proj","timestamp":"2026-11-22T03:00:00Z"}}"#).0,
        Some("/r/proj".to_string())
    );
}

// MARK: - ProcessAgentScanner

fn proc(
    pid: i32,
    ppid: i32,
    comm: &str,
    argv: &[&str],
    cwd: Option<&str>,
    cpu: f64,
    started: f64,
) -> ProcessSnapshot {
    ProcessSnapshot {
        pid,
        ppid,
        comm: comm.to_string(),
        argv: argv.iter().map(|s| s.to_string()).collect(),
        cwd: cwd.map(str::to_string),
        cpu,
        started,
    }
}

#[test]
fn tool_of_matches_cli_names_and_package_paths_not_language_servers() {
    assert_eq!(tool_of("gemini", &[]), Some(Tool::Gemini));
    assert_eq!(
        tool_of(
            "node",
            &["/usr/local/lib/node_modules/@google/gemini-cli/dist/index.js".to_string()]
        ),
        Some(Tool::Gemini)
    );
    assert_eq!(tool_of("cursor-agent", &[]), Some(Tool::Cursor));
    assert_eq!(
        tool_of("node", &["/opt/copilot-language-server".to_string()]),
        None,
        "a language server path never matches the CLI"
    );
    assert_eq!(
        tool_of("node", &["/x/@github/copilot/bin/copilot".to_string()]),
        Some(Tool::Copilot)
    );
    assert_eq!(
        tool_of("node", &["/usr/bin/something-else".to_string()]),
        None
    );
}

#[test]
fn scanner_sessions_cpu_share_and_child_activity() {
    let mut scanner = ProcessScanner::default();
    let tools: HashSet<Tool> = [Tool::Gemini].into_iter().collect();
    let ps = vec![
        proc(10, 1, "gemini", &[], Some("/work/shop"), 10.0, 0.0),
        proc(11, 10, "sh", &[], None, 0.0, 0.0),
    ];
    let first = scanner.sessions(&ps, 100.0, &tools);
    assert_eq!(first.len(), 1);
    let s = &first[0];
    assert_eq!(s.id, "proc-gemini-10");
    assert_eq!(s.project, "shop");
    assert!(s.is_working, "a non-tool child means busy");
    assert_eq!(s.activity.as_deref(), Some("Running a command"));
    assert_eq!(s.repo_path.as_deref(), Some("/work/shop"));

    // Next look: child gone, no CPU delta → idle.
    let quiet = vec![proc(10, 1, "gemini", &[], Some("/work/shop"), 10.0, 0.0)];
    let second = scanner.sessions(&quiet, 110.0, &tools);
    assert!(!second[0].is_working);
    assert_eq!(second[0].activity, None);

    // A 5% CPU share over the interval counts as working.
    let busy = vec![proc(10, 1, "gemini", &[], Some("/work/shop"), 10.5, 0.0)];
    let third = scanner.sessions(&busy, 120.0, &tools);
    assert!(third[0].is_working, "0.5 cpu / 10 s ≥ 4% share");
    assert_eq!(third[0].activity.as_deref(), Some("Thinking"));
    // status_since kept the earlier idle→busy edge, not the process start.
    assert_eq!(third[0].status_since, 120.0);
}

#[test]
fn scanner_a_self_child_dedupes_to_the_parent() {
    let mut scanner = ProcessScanner::default();
    let tools: HashSet<Tool> = [Tool::Copilot].into_iter().collect();
    let ps = vec![
        proc(20, 1, "copilot", &[], Some("/r/x"), 1.0, 0.0),
        proc(21, 20, "copilot", &[], None, 0.5, 0.0), // own relaunch
    ];
    let out = scanner.sessions(&ps, 50.0, &tools);
    assert_eq!(out.len(), 1);
    assert_eq!(
        out[0].process_id,
        Some(20),
        "the parent counts, not the relaunch"
    );
}
