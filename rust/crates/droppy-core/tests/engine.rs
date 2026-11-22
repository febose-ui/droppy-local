//! Fixture tests mirroring `AgentStoreReaderTests`: temp-home sqlite stores,
//! never the real `~/.local/share/devin` or `~/.t3`.

use droppy_core::{devin, sessions, sqlite, t3, Tool};
use rusqlite::Connection;
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use tempfile::TempDir;

fn sqlite(path: &Path, script: &str) {
    let conn = Connection::open(path).unwrap();
    conn.execute_batch(script).unwrap();
}

fn devin_fixture(home: &Path, rows: &str) {
    let db = devin::database(home);
    std::fs::create_dir_all(db.parent().unwrap()).unwrap();
    std::fs::create_dir_all(devin::locks_directory(home)).unwrap();
    sqlite(&db, &format!(
        "CREATE TABLE sessions (id TEXT PRIMARY KEY, working_directory TEXT NOT NULL, backend_type TEXT NOT NULL,
          model TEXT NOT NULL, agent_mode TEXT NOT NULL, created_at INTEGER NOT NULL, last_activity_at INTEGER NOT NULL,
          title TEXT, main_chain_id INTEGER, shell_last_seen_index INTEGER DEFAULT 0, cogs_json TEXT,
          workspace_dirs TEXT, hidden INTEGER NOT NULL DEFAULT 0, metadata TEXT);
        CREATE TABLE live_row_times (session_id TEXT NOT NULL, row_key TEXT NOT NULL, started_at TEXT NOT NULL,
          PRIMARY KEY (session_id, row_key));
        {rows}"));
}

fn lock(home: &Path, id: &str, pid: i32) {
    std::fs::write(
        devin::locks_directory(home).join(format!("{id}.lock")),
        pid.to_string(),
    )
    .unwrap();
}

fn t3_fixture(home: &Path, rows: &str) {
    let dir = home.join(".t3/userdata");
    std::fs::create_dir_all(&dir).unwrap();
    sqlite(&dir.join("statev2.sqlite"), &format!(
        "CREATE TABLE orchestration_v2_projection_messages (run_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, status TEXT, provider TEXT, requested_at TEXT, completed_at TEXT);
        CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, run_id TEXT, ordinal INTEGER, type TEXT, status TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, kind TEXT, status TEXT, created_at TEXT);
        {rows}"));
}

fn all_tools() -> HashSet<Tool> {
    Tool::ALL.into_iter().collect()
}
fn now() -> f64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs_f64()
}
fn iso_now() -> String {
    let f = time::format_description::parse_borrowed::<2>(
        "[year]-[month]-[day]T[hour]:[minute]:[second].[subsecond digits:3]Z",
    )
    .unwrap();
    time::OffsetDateTime::now_utc().format(&f).unwrap()
}

/// A live Devin session and a running T3 thread in one home must both survive
/// the parallel merge — the Rust port of `testStoreAndT3ReadsMergeFromOneHome`.
#[test]
fn store_and_t3_reads_merge_from_one_home() {
    let home = TempDir::new().unwrap();
    devin_fixture(home.path(), "
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden)
          VALUES ('a1b2c3', '/tmp/proj', 'cli', 'swe', 'auto', 1, 9999999999, 'Fix login', 0);");
    lock(home.path(), "a1b2c3", std::process::id() as i32);
    let stamp = iso_now();
    t3_fixture(home.path(), &format!(
        "INSERT INTO orchestration_v2_projection_threads VALUES ('t9', NULL, 'Ship it', '{stamp}', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r9', 't9', 'running', 'codex', '{stamp}', NULL);"));
    let ids: Vec<String> = sessions(home.path(), &all_tools(), now(), &[])
        .into_iter()
        .map(|s| s.id)
        .collect();
    assert!(
        ids.contains(&"devin-a1b2c3".to_string()),
        "Devin survives the merge: {ids:?}"
    );
    assert!(
        ids.contains(&"t3-t9".to_string()),
        "T3 survives the merge: {ids:?}"
    );
}

/// A lock whose pid started well after the lock was written is a recycled
/// pid, not the session — the pass-14 guard.
#[test]
fn recycled_pid_is_not_the_session() {
    let home = TempDir::new().unwrap();
    devin_fixture(home.path(), "
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden)
          VALUES ('dead9', '/tmp/proj', 'cli', 'swe', 'auto', 1, 9999999999, 'Old work', 0);");
    let lock_path = devin::locks_directory(home.path()).join("dead9.lock");
    // Write the lock, then backdate its mtime so our own (recently started)
    // process looks like a recycled pid wearing the dead owner's number.
    std::fs::write(&lock_path, std::process::id().to_string()).unwrap();
    let old = filetime::FileTime::from_unix_time(1_700_000_000, 0);
    filetime::set_file_mtime(&lock_path, old).unwrap();
    let rows = sqlite::rows(&devin::database(home.path()), &devin::query(0.0));
    assert!(
        devin::sessions(&rows, now(), t3::QUIET_LIMIT, home.path()).is_empty(),
        "a recycled pid must not resurrect a dead session"
    );
}

/// Without live rows a locked-but-quiet session shows idle, not working.
#[test]
fn idle_when_no_live_rows() {
    let home = TempDir::new().unwrap();
    devin_fixture(home.path(), &format!("
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden)
          VALUES ('zz99', '/tmp/proj', 'cli', 'swe', 'auto', 1, {}, 'Quiet work', 0);", now() as i64));
    lock(home.path(), "zz99", std::process::id() as i32);
    let rows = sqlite::rows(&devin::database(home.path()), &devin::query(0.0));
    let found = devin::sessions(&rows, now(), t3::QUIET_LIMIT, home.path());
    assert_eq!(found.len(), 1);
    assert!(!found[0].is_working);
    assert_eq!(found[0].id, "devin-zz99");
}

/// The T3 thread wrapping a native session replaces it — one row, T3 wins.
#[test]
fn t3_thread_replaces_native_session() {
    let home = TempDir::new().unwrap();
    let stamp = iso_now();
    devin_fixture(home.path(), "
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden)
          VALUES ('wrap1', '/tmp/proj', 'cli', 'swe', 'auto', 1, 9999999999, 'Wrapped', 0);");
    lock(home.path(), "wrap1", std::process::id() as i32);
    t3_fixture(home.path(), &format!(
        "INSERT INTO orchestration_v2_projection_threads VALUES ('t5', NULL, 'Host', '{stamp}', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r5', 't5', 'running', 'devin', '{stamp}', NULL);
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('t5', 'devin', '{stamp}', '{{\"nativeThreadRef\":{{\"nativeId\":\"wrap1\"}}}}');"));
    let list = sessions(home.path(), &all_tools(), now(), &[]);
    assert_eq!(list.len(), 1, "wrapped session lists once: {list:?}");
    assert_eq!(list[0].tool, Tool::T3);
    assert_eq!(list[0].via, Some(Tool::Devin));
}

fn _unused(_p: PathBuf) {}
