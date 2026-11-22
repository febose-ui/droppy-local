//! `GrokAgentReader.decode` — one row per bot, most pressing run wins.

use droppy_core::grok::decode;
use droppy_core::model::Tool;

fn run(
    id: &str,
    bot: &str,
    name: &str,
    prompt: &str,
    status: &str,
    created: f64,
    updated: f64,
) -> String {
    format!(
        r#"{{"id":"{id}","bot":"{bot}","name":"{name}","prompt":"{prompt}","status":"{status}","created":{created},"updated":{updated}}}"#
    )
}

#[test]
fn one_row_per_bot_most_pressing() {
    // Two runs on "worker": an old completed one and a waiting one — the
    // waiting lead wins and the row reads Waiting, not Done.
    let data = format!(
        "[{},{}]",
        run(
            "r1",
            "worker",
            "Shop",
            "first prompt",
            "completed",
            1.0,
            2.0
        ),
        run(
            "r2",
            "worker",
            "Shop",
            "take  over   now",
            "waiting_input",
            3.0,
            4.0
        )
    );
    let sessions = decode(data.as_bytes());
    assert_eq!(sessions.len(), 1);
    let s = &sessions[0];
    assert_eq!(s.id, "grok-worker");
    assert_eq!(s.tool, Tool::Grok);
    assert_eq!(s.project, "Shop");
    assert_eq!(s.task, "take over now"); // whitespace collapsed
    assert_eq!(s.waiting_for.as_deref(), Some("waiting for your answer"));
    assert!(!s.is_working);
    assert_eq!(s.status_since, 4.0);
}

#[test]
fn working_and_activity_counts() {
    // "2 runs going" when several active runs share a bot; a working lead
    // (running) beats a merely-recent completed one.
    let data = format!(
        "[{},{},{}]",
        run("r1", "b1", "Bot", "task", "completed", 1.0, 9.0),
        run("r2", "b1", "Bot", "newer   task", "running", 2.0, 8.0),
        run("r3", "b1", "Bot", "other", "queued", 3.0, 7.0)
    );
    let s = &decode(data.as_bytes())[0];
    assert!(s.is_working);
    assert_eq!(s.task, "newer task");
    assert_eq!(s.activity.as_deref(), Some("2 runs going"));
    assert!(s.waiting_for.is_none());
}

#[test]
fn unknown_statuses_dropped_and_name_fallback() {
    // Unknown status ignored; a run with no bot id keys on `name`.
    let data = format!(
        "[{},{},{}]",
        run("r1", "", "NamedBot", "t", "mystery_status", 1.0, 2.0)
            .replace(r#""bot":"""#, r#""bot":null"#),
        run("r2", "", "NamedBot", "the prompt", "failed", 3.0, 4.0)
            .replace(r#""bot":"""#, r#""bot":null"#),
        run("r3", "x", "Other", "hi", "cancelled", 5.0, 6.0)
    );
    let sessions = decode(data.as_bytes());
    assert_eq!(sessions.len(), 2);
    assert_eq!(sessions[0].id, "grok-NamedBot");
    assert_eq!(sessions[0].task, "the prompt");
    assert_eq!(sessions[1].id, "grok-x");
    assert!(!sessions[0].is_working);
    // Garbage in → [] out.
    assert!(decode(b"not json").is_empty());
    assert!(decode(b"[]").is_empty());
}
