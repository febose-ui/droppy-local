//! Transcript-tail readers and the process scanner — the rest of the
//! Agents engine. `read_claude_tail`/`read_codex_tail` walk a JSONL tail
//! newest-first, gathering task/activity/reply/steps exactly as
//! `AgentMonitor`'s `Digest` does; `ProcessScanner` sees the observe-only
//! CLIs (Gemini, Cursor agent, Copilot) from the process table.

use crate::model::{ReplayKind, ReplayStep};
use crate::text::{clean_prompt, clean_reply, command_words, is_follow_up, iso_date, redact};
use serde_json::Value;
use std::collections::{HashMap, HashSet};

const TAIL_BYTES: u64 = 2_000_000;
const LONGEST_LINE: usize = 512_000;
const STEP_LIMIT: usize = 6;
/// Codex rollouts count while modified inside this window.
pub const CODEX_QUIET_LIMIT: f64 = 15.0 * 60.0;

#[derive(Clone, Debug, Default)]
pub struct Digest {
    pub task: Option<String>,
    pub activity: Option<String>,
    pub is_working: bool,
    pub status_since: Option<f64>,
    pub started_at: Option<f64>,
    pub project: Option<String>,
    pub cwd: Option<String>,
    pub recent_steps: Vec<ReplayStep>,
    pub last_reply: Option<String>,
}

/// The tail of a JSONL transcript: last 2 MB, with the first partial line
/// dropped (a mid-file seek starts mid-record).
pub fn tail_lines(data: &[u8], size: u64) -> Vec<&[u8]> {
    let offset = if size > TAIL_BYTES {
        (size - TAIL_BYTES) as usize
    } else {
        0
    };
    let mut lines: Vec<&[u8]> = data[offset.min(data.len())..]
        .split(|b| *b == b'\n')
        .filter(|l| !l.is_empty())
        .collect();
    if offset > 0 && !lines.is_empty() {
        lines.remove(0);
    }
    lines
}

fn json(line: &[u8]) -> Option<Value> {
    if line.len() > LONGEST_LINE {
        return None;
    }
    serde_json::from_slice::<Value>(line)
        .ok()
        .filter(|v| v.is_object())
}

fn timestamp(object: &Value) -> Option<f64> {
    object["timestamp"].as_str().and_then(iso_date)
}

/// `projectName`: the folder's last component — "scratch"'s child reads
/// "Scratch".
pub fn project_name(path: &str) -> String {
    let path = path.trim_end_matches('/');
    let name = path.rsplit('/').next().unwrap_or(path);
    let parent = path.rsplit('/').nth(1).unwrap_or("");
    if parent == "scratch" {
        "Scratch".to_string()
    } else {
        name.to_string()
    }
}

/// `ClaudeRoots`' folder mapping: letters/digits kept, everything else "-".
pub fn claude_folder_name(cwd: &str) -> String {
    cwd.chars()
        .map(|c| if c.is_alphanumeric() { c } else { '-' })
        .collect()
}

/// The last 36 chars of a rollout filename as a lowercase UUID, or none.
pub fn codex_native_id(filename_stem: &str) -> Option<String> {
    let tail: String = filename_stem
        .chars()
        .rev()
        .take(36)
        .collect::<String>()
        .chars()
        .rev()
        .collect();
    uuid::parse(&tail).ok().map(|u| u.to_lowercase())
}

mod uuid {
    /// A UUID-shaped check (8-4-4-4-12 hex) without pulling in a crate.
    pub fn parse(s: &str) -> Result<String, ()> {
        let parts: Vec<&str> = s.split('-').collect();
        let ok = parts.len() == 5
            && [8usize, 4, 4, 4, 12]
                .iter()
                .zip(&parts)
                .all(|(n, p)| p.len() == *n && p.chars().all(|c| c.is_ascii_hexdigit()));
        if ok {
            Ok(s.to_string())
        } else {
            Err(())
        }
    }
}

/// `~/.claude/sessions/<pid>.json` — a live process makes the record a
/// session. The transcript path is derived, never stored.
#[derive(Debug, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClaudeRecord {
    pub pid: i32,
    pub session_id: String,
    pub cwd: String,
    pub started_at: f64,
    pub status: Option<String>,
    pub status_updated_at: Option<f64>,
    pub name: Option<String>,
}

fn finalize_steps(newest_first: &[(ReplayKind, String, Option<f64>)]) -> Vec<ReplayStep> {
    newest_first
        .iter()
        .rev()
        .enumerate()
        .map(|(index, (kind, text, date))| ReplayStep {
            id: index as u32 + 1,
            kind: *kind,
            text: text.clone(),
            date: date.unwrap_or(0.0),
        })
        .collect()
}

// MARK: - Claude

/// `readClaudeTail` verbatim: newest first, 6 steps, task/activity/reply
/// each taken once, a short nudge kept only if no real request is found.
pub fn read_claude_tail(lines: &[&[u8]]) -> Digest {
    let mut digest = Digest::default();
    let mut follow_up: Option<String> = None;
    let mut collected: Vec<(ReplayKind, String, Option<f64>)> = Vec::new();
    for line in lines.iter().rev() {
        if digest.task.is_some()
            && digest.activity.is_some()
            && digest.last_reply.is_some()
            && collected.len() >= STEP_LIMIT
        {
            break;
        }
        let Some(object) = json(line) else { continue };
        let ts = timestamp(&object);
        match object["type"].as_str() {
            Some("last-prompt") if digest.task.is_none() => {
                if let Some(prompt) = object["lastPrompt"].as_str().and_then(clean_prompt) {
                    if is_follow_up(&prompt) {
                        if follow_up.is_none() {
                            follow_up = Some(prompt)
                        }
                    } else {
                        digest.task = Some(prompt);
                    }
                }
            }
            Some("user") => {
                if let Some(prompt) = claude_user_text(&object["message"])
                    .as_deref()
                    .and_then(clean_prompt)
                {
                    if digest.task.is_none() {
                        if is_follow_up(&prompt) {
                            if follow_up.is_none() {
                                follow_up = Some(prompt.clone())
                            }
                        } else {
                            digest.task = Some(prompt.clone());
                        }
                    }
                    if collected.len() < STEP_LIMIT {
                        let short: String = prompt.chars().take(120).collect();
                        collected.push((
                            ReplayKind::Prompt,
                            format!("You asked: {}", redact(&short)),
                            ts,
                        ));
                    }
                }
            }
            Some("assistant") => {
                let empty = Vec::new();
                let content = object["message"]["content"].as_array().unwrap_or(&empty);
                for block in content.iter().rev() {
                    match block["type"].as_str() {
                        Some("tool_use") => {
                            let Some(name) = block["name"].as_str() else {
                                continue;
                            };
                            let input = &block["input"];
                            if digest.activity.is_none() {
                                digest.activity = Some(describe(name, input));
                            }
                            if collected.len() < STEP_LIMIT {
                                if let Some((kind, text)) = claude_step(name, input) {
                                    collected.push((kind, text, ts));
                                }
                            }
                        }
                        Some("text") if digest.last_reply.is_none() => {
                            if let Some(reply) =
                                block["text"].as_str().and_then(|t| clean_reply(t, 180))
                            {
                                digest.last_reply = Some(reply);
                            }
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    }
    if digest.task.is_none() {
        digest.task = follow_up;
    }
    digest.recent_steps = finalize_steps(&collected);
    digest
}

fn claude_user_text(message: &Value) -> Option<String> {
    let content = &message["content"];
    if let Some(text) = content.as_str() {
        return Some(text.to_string());
    }
    content.as_array().map(|blocks| {
        blocks
            .iter()
            .filter(|b| b["type"].as_str() == Some("text"))
            .filter_map(|b| b["text"].as_str())
            .collect::<Vec<_>>()
            .join(" ")
    })
}

fn file_of(input: &Value) -> Option<String> {
    input["file_path"]
        .as_str()
        .map(|p| p.rsplit('/').next().unwrap_or(p).to_string())
}

fn claude_step(tool: &str, input: &Value) -> Option<(ReplayKind, String)> {
    let file = file_of(input);
    let pair = match tool {
        "Bash" => {
            if let Some(d) = input["description"]
                .as_str()
                .and_then(|d| clean_reply(d, 90))
            {
                (ReplayKind::Ran, d)
            } else if let Some(c) = input["command"].as_str().and_then(command_words) {
                (ReplayKind::Ran, format!("Ran {c}"))
            } else {
                (ReplayKind::Ran, "Ran a command".to_string())
            }
        }
        "Edit" | "Write" | "MultiEdit" | "NotebookEdit" => (
            ReplayKind::Edit,
            file.map(|f| format!("Edited {f}"))
                .unwrap_or_else(|| "Edited a file".into()),
        ),
        "Read" => (
            ReplayKind::Read,
            file.map(|f| format!("Read {f}"))
                .unwrap_or_else(|| "Read a file".into()),
        ),
        "Grep" | "Glob" => (ReplayKind::Read, "Searched the code".to_string()),
        "WebFetch" | "WebSearch" => (ReplayKind::Other, "Looked something up online".to_string()),
        "Agent" | "Task" => (ReplayKind::Other, "Ran a helper agent".to_string()),
        _ => {
            let short = tool.rsplit("__").next().unwrap_or(tool);
            (
                ReplayKind::Other,
                format!("Used {}", short.replace('_', " ")),
            )
        }
    };
    Some(pair)
}

fn describe(tool: &str, input: &Value) -> String {
    let file = file_of(input);
    match tool {
        "Bash" => input["description"]
            .as_str()
            .unwrap_or("Running a command")
            .to_string(),
        "Edit" | "Write" | "NotebookEdit" => file
            .map(|f| format!("Editing {f}"))
            .unwrap_or_else(|| "Editing a file".into()),
        "Read" => file
            .map(|f| format!("Reading {f}"))
            .unwrap_or_else(|| "Reading a file".into()),
        "Grep" | "Glob" => "Searching the code".to_string(),
        "WebFetch" | "WebSearch" => "Looking something up online".to_string(),
        "Agent" | "Task" => "Running a helper agent".to_string(),
        _ => {
            let short = tool.rsplit("__").next().unwrap_or(tool);
            format!("Using {}", short.replace('_', " "))
        }
    }
}

// MARK: - Codex

/// `readCodexTail` verbatim — rollouts wrap everything in `payload`.
pub fn read_codex_tail(lines: &[&[u8]]) -> Digest {
    let mut digest = Digest::default();
    let mut found_status = false;
    let mut collected: Vec<(ReplayKind, String, Option<f64>)> = Vec::new();
    for line in lines.iter().rev() {
        if found_status
            && digest.task.is_some()
            && digest.activity.is_some()
            && digest.last_reply.is_some()
            && collected.len() >= STEP_LIMIT
        {
            break;
        }
        let Some(object) = json(line) else { continue };
        let payload = &object["payload"];
        if !payload.is_object() {
            continue;
        }
        let ts = timestamp(&object);
        match (object["type"].as_str(), payload["type"].as_str()) {
            (Some("event_msg"), Some("task_started")) if !found_status => {
                found_status = true;
                digest.is_working = true;
                digest.status_since = ts;
            }
            (Some("event_msg"), Some("task_complete")) if !found_status => {
                found_status = true;
                digest.status_since = ts;
            }
            (Some("event_msg"), Some("turn_aborted")) if !found_status => {
                found_status = true;
                digest.status_since = ts;
            }
            (Some("event_msg"), Some("agent_message")) => {
                if digest.last_reply.is_none() {
                    if let Some(m) = payload["message"]
                        .as_str()
                        .and_then(|m| clean_reply(m, 180))
                    {
                        digest.last_reply = Some(m);
                    }
                }
            }
            (Some("response_item"), Some("message"))
                if payload["role"].as_str() == Some("user") =>
            {
                let empty = Vec::new();
                let content = payload["content"].as_array().unwrap_or(&empty);
                let prompt = content
                    .iter()
                    .filter_map(|c| c["text"].as_str())
                    .filter_map(clean_prompt)
                    .next_back();
                if let Some(prompt) = prompt {
                    if digest.task.is_none() {
                        digest.task = Some(prompt.clone())
                    }
                    if collected.len() < STEP_LIMIT {
                        let short: String = prompt.chars().take(120).collect();
                        collected.push((
                            ReplayKind::Prompt,
                            format!("You asked: {}", redact(&short)),
                            ts,
                        ));
                    }
                }
            }
            (Some("response_item"), Some("message"))
                if payload["role"].as_str() == Some("assistant") =>
            {
                if digest.last_reply.is_none() {
                    let empty = Vec::new();
                    let text = payload["content"]
                        .as_array()
                        .unwrap_or(&empty)
                        .iter()
                        .filter_map(|c| c["text"].as_str())
                        .collect::<Vec<_>>()
                        .join(" ");
                    digest.last_reply = clean_reply(&text, 180);
                }
            }
            (Some("response_item"), Some("custom_tool_call"))
            | (Some("response_item"), Some("function_call")) => {
                let name = payload["name"].as_str().unwrap_or("");
                let args = codex_arguments(payload);
                if digest.activity.is_none() {
                    digest.activity = Some(describe_codex(name, &args));
                }
                if collected.len() < STEP_LIMIT {
                    if let Some((kind, text)) = codex_step(name, &args) {
                        collected.push((kind, text, ts));
                    }
                }
            }
            _ => {}
        }
    }
    digest.recent_steps = finalize_steps(&collected);
    digest
}

fn codex_arguments(payload: &Value) -> Value {
    if payload["arguments"].is_object() {
        return payload["arguments"].clone();
    }
    for key in ["arguments", "input"] {
        if let Some(raw) = payload[key].as_str() {
            if let Ok(dict) = serde_json::from_str::<Value>(raw) {
                if dict.is_object() {
                    return dict;
                }
            }
        }
    }
    Value::Object(Default::default())
}

fn codex_step(tool: &str, args: &Value) -> Option<(ReplayKind, String)> {
    if tool.contains("patch") || tool.contains("edit") {
        return Some((ReplayKind::Edit, "Edited files".to_string()));
    }
    if tool.contains("exec") || tool.contains("shell") {
        let cmd = args["cmd"]
            .as_str()
            .or_else(|| args["command"].as_str())
            .and_then(command_words);
        return Some((
            ReplayKind::Ran,
            cmd.map(|c| format!("Ran {c}"))
                .unwrap_or_else(|| "Ran a command".into()),
        ));
    }
    if tool.is_empty() {
        return None;
    }
    Some((
        ReplayKind::Other,
        format!("Used {}", tool.replace('_', " ")),
    ))
}

fn describe_codex(tool: &str, args: &Value) -> String {
    if tool.contains("patch") || tool.contains("edit") {
        return "Editing files".to_string();
    }
    if tool.contains("exec") || tool.contains("shell") {
        let cmd = args["cmd"]
            .as_str()
            .or_else(|| args["command"].as_str())
            .and_then(command_words);
        return cmd
            .map(|c| format!("Running {c}"))
            .unwrap_or_else(|| "Running a command".into());
    }
    if tool.is_empty() {
        "Working".to_string()
    } else {
        format!("Using {}", tool.replace('_', " "))
    }
}

/// `fillCodexHeader`: the first line says where it runs and when it began.
pub fn codex_header(first_line: &[u8]) -> (Option<String>, Option<f64>) {
    let Ok(object) = serde_json::from_slice::<Value>(first_line) else {
        return (None, None);
    };
    let payload = &object["payload"];
    let cwd = payload["cwd"].as_str().map(str::to_string);
    let started = payload["timestamp"]
        .as_str()
        .and_then(iso_date)
        .or_else(|| object["timestamp"].as_str().and_then(iso_date));
    (cwd, started)
}

// MARK: - ProcessAgentScanner

/// One process as the scanner sees it.
#[derive(Clone, Debug, PartialEq)]
pub struct ProcessSnapshot {
    pub pid: i32,
    pub ppid: i32,
    /// `p_comm`, at most 16 characters.
    pub comm: String,
    pub argv: Vec<String>,
    pub cwd: Option<String>,
    /// User + system CPU seconds so far.
    pub cpu: f64,
    pub started: f64,
}

/// CPU share over the last interval above which an agent counts as working.
pub const BUSY_SHARE: f64 = 0.04;

/// Which observe-only tool `argv` runs, if any. Node CLIs show as
/// `node <package path>`, so the package path decides; editor language
/// servers (`@github/copilot-language-server`) don't match.
pub fn tool_of(comm: &str, argv: &[String]) -> Option<crate::model::Tool> {
    use crate::model::Tool;
    let mut names: Vec<String> = vec![comm.rsplit('/').next().unwrap_or(comm).to_lowercase()];
    names.extend(
        argv.iter()
            .take(3)
            .map(|a| a.rsplit('/').next().unwrap_or(a).to_lowercase()),
    );
    let paths: Vec<String> = argv.iter().take(3).map(|a| a.to_lowercase()).collect();
    if names.iter().any(|n| n == "gemini")
        || paths.iter().any(|p| p.contains("/@google/gemini-cli/"))
    {
        return Some(Tool::Gemini);
    }
    if names.iter().any(|n| n == "cursor-agent")
        || paths.iter().any(|p| p.contains("/cursor-agent/"))
    {
        return Some(Tool::Cursor);
    }
    if names.iter().any(|n| n == "copilot") || paths.iter().any(|p| p.contains("/@github/copilot/"))
    {
        return Some(Tool::Copilot);
    }
    None
}

/// CPU samples between calls — the "working" edge needs a previous look.
#[derive(Default)]
pub struct ProcessScanner {
    samples: HashMap<i32, (f64, f64, bool, f64)>,
}

impl ProcessScanner {
    /// Sessions for every matching process. A CLI that relaunches itself as
    /// its own child counts once, as the parent.
    pub fn sessions(
        &mut self,
        processes: &[ProcessSnapshot],
        now: f64,
        tools: &HashSet<crate::model::Tool>,
    ) -> Vec<crate::model::AgentSession> {
        let mut matched: HashMap<i32, crate::model::Tool> = HashMap::new();
        for p in processes {
            if let Some(tool) = tool_of(&p.comm, &p.argv) {
                if tools.contains(&tool) {
                    matched.insert(p.pid, tool);
                }
            }
        }
        let mut children: HashMap<i32, Vec<&ProcessSnapshot>> = HashMap::new();
        for p in processes {
            children.entry(p.ppid).or_default().push(p);
        }

        let mut result = Vec::new();
        let mut seen = HashSet::new();
        for process in processes {
            let Some(&tool) = matched.get(&process.pid) else {
                continue;
            };
            if matched.get(&process.ppid) == Some(&tool) {
                continue;
            }
            seen.insert(process.pid);
            // Its own relaunched copy isn't a tool run; anything else is.
            let running: Vec<&&ProcessSnapshot> = children
                .get(&process.pid)
                .map(|c| {
                    c.iter()
                        .filter(|ch| matched.get(&ch.pid) != Some(&tool))
                        .collect()
                })
                .unwrap_or_default();
            let previous = self.samples.get(&process.pid).copied();
            let mut busy = !running.is_empty();
            if let Some((cpu, at, _, _)) = previous {
                if now > at {
                    let share = (process.cpu - cpu) / (now - at);
                    busy = busy || share >= BUSY_SHARE;
                }
            }
            let since = previous
                .map(|(_, _, working, since)| if working == busy { since } else { now })
                .unwrap_or(process.started);
            self.samples
                .insert(process.pid, (process.cpu, now, busy, since));

            let project = process
                .cwd
                .as_deref()
                .map(|p| p.rsplit('/').next().unwrap_or(p).to_string())
                .unwrap_or_else(|| tool.name().to_string());
            result.push(crate::model::AgentSession {
                id: format!("proc-{}-{}", tool.id_prefix(), process.pid),
                tool,
                project: project.clone(),
                task: format!("Observing in {project}"),
                activity: busy.then(|| scan_activity(running.first().map(|c| c.comm.as_str()))),
                is_working: busy,
                started_at: process.started,
                status_since: since,
                process_id: Some(process.pid),
                repo_path: process.cwd.clone(),
                ..Default::default()
            });
        }
        self.samples.retain(|pid, _| seen.contains(pid));
        result
    }
}

fn scan_activity(child: Option<&str>) -> String {
    let Some(comm) = child else {
        return "Thinking".to_string();
    };
    let name = comm.rsplit('/').next().unwrap_or(comm).to_lowercase();
    if ["sh", "bash", "zsh", "fish", "dash"].contains(&name.as_str()) {
        return "Running a command".to_string();
    }
    format!("Running {}", comm.rsplit('/').next().unwrap_or(comm))
}
