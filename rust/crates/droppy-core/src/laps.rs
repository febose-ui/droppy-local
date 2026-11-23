//! `SessionLapReader` + `LapExport` — lap building from parsed log
//! events, the away summary, share masking, and folder privacy. File
//! walking, JSONL reads and `SecretRedactor` are caller seams.

use crate::board::HookSession;
use crate::lapboard::{Lap, Step, LONGEST_WORKING_GAP};
use crate::model::ReplayKind;
use std::collections::{HashMap, HashSet};

/// `HookSession.maxSteps` — a lap keeps the tail of its steps.
pub const MAX_STEPS: usize = 40;

// MARK: - LogEvent + LapBuilder

/// `LogEvent` — one thing that happened in a session, read from its log.
#[derive(Clone, Debug, PartialEq)]
pub struct LogEvent {
    pub kind: LogEventKind,
    pub date: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub enum LogEventKind {
    /// Something you typed. The first one starts the lap; later ones are
    /// step-ins.
    Prompt(String),
    Ran {
        command: String,
        exit_code: Option<i64>,
        output: Option<String>,
    },
    Edit(Vec<String>),
    Read(String),
    /// The agent was busy (a message, a search, any other tool).
    Agent,
}

impl LogEvent {
    fn is_prompt(&self) -> bool {
        matches!(self.kind, LogEventKind::Prompt(_))
    }
}

/// `LapBuilder.isCommit` — `git [-C dir] commit` anywhere a shell command
/// boundary allows it.
pub fn is_commit(command: &str) -> bool {
    static RE: std::sync::LazyLock<regex::Regex> = std::sync::LazyLock::new(|| {
        regex::Regex::new(r"(^|[;&|\s])git(\s+-C\s+\S+)?\s+commit\b").unwrap()
    });
    RE.is_match(command)
}

/// `LapBuilder.commitHash` — "[main 1a2b3c4] Fix" → "1a2b3c4".
pub fn commit_hash(output: &str) -> Option<String> {
    static RE: std::sync::LazyLock<regex::Regex> = std::sync::LazyLock::new(|| {
        regex::Regex::new(r"\[[^\]\s]+(?: \([^)]*\))? ([0-9a-f]{7,40})\]").unwrap()
    });
    let m = RE.find(output)?;
    m.as_str()
        .split(' ')
        .next_back()
        .map(|s| s.trim_end_matches(']').to_string())
}

/// `LapBuilder.firstLine` — first non-empty line, capped at 160 + "…".
pub fn first_line(text: &str) -> String {
    let line = text.lines().find(|l| !l.is_empty()).unwrap_or(text);
    if line.chars().count() > 160 {
        format!("{}\u{2026}", line.chars().take(160).collect::<String>())
    } else {
        line.to_string()
    }
}

fn last_component(path: &str) -> String {
    path.trim_end_matches('/')
        .rsplit('/')
        .next()
        .unwrap_or(path)
        .to_string()
}

/// `LapBuilder.lap` — events → a lap. `redact` is the SecretRedactor
/// seam; `steps_cap` mirrors `HookSession.maxSteps`.
pub fn build_lap(
    id: &str,
    agent_name: &str,
    repo: &str,
    title: Option<&str>,
    events: &[LogEvent],
    redact: impl Fn(&str) -> String,
) -> Option<Lap> {
    let mut events = events.to_vec();
    events.sort_by(|a, b| {
        a.date
            .partial_cmp(&b.date)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    let first = events.first()?;
    let last = events.last()?;
    let mut agent_seconds = 0.0;
    let mut step_ins = 0i64;
    let mut prompts = 0;
    let mut files: HashSet<String> = HashSet::new();
    let mut since_commit: HashSet<String> = HashSet::new();
    let mut commits: Vec<String> = Vec::new();
    let mut steps: Vec<Step> = Vec::new();
    let mut edited: HashMap<String, f64> = HashMap::new();

    for (index, event) in events.iter().enumerate() {
        if index > 0 && !event.is_prompt() {
            agent_seconds += (event.date - events[index - 1].date).min(LONGEST_WORKING_GAP);
        }
        match &event.kind {
            LogEventKind::Prompt(text) => {
                prompts += 1;
                let clean = redact(text);
                if prompts > 1 {
                    step_ins += 1;
                    steps.push(Step {
                        kind: ReplayKind::Steered,
                        text: format!("You: {clean}"),
                        date: event.date,
                        exit_code: None,
                    });
                } else {
                    steps.push(Step {
                        kind: ReplayKind::Prompt,
                        text: format!("You asked: {clean}"),
                        date: event.date,
                        exit_code: None,
                    });
                }
            }
            LogEventKind::Ran {
                command,
                exit_code,
                output,
            } => {
                let shown = redact(&first_line(command));
                let failed = exit_code.unwrap_or(0) != 0;
                if !failed && is_commit(command) {
                    commits.push(output.as_deref().and_then(commit_hash).unwrap_or_default());
                    let count = since_commit.len();
                    steps.push(Step {
                        kind: ReplayKind::Committed,
                        text: if count > 0 {
                            format!(
                                "Committed \u{00B7} {count} file{}",
                                if count == 1 { "" } else { "s" }
                            )
                        } else {
                            "Committed".to_string()
                        },
                        date: event.date,
                        exit_code: None,
                    });
                    since_commit.clear();
                } else {
                    steps.push(Step {
                        kind: if failed {
                            ReplayKind::Failed
                        } else {
                            ReplayKind::Ran
                        },
                        text: if failed {
                            format!("Failed: {shown}")
                        } else {
                            format!("Ran {shown}")
                        },
                        date: event.date,
                        exit_code: exit_code.map(|c| c as i32),
                    });
                }
            }
            LogEventKind::Edit(paths) => {
                for path in paths {
                    edited.insert(path.clone(), event.date);
                }
                files.extend(paths.iter().cloned());
                since_commit.extend(paths.iter().cloned());
                let names: Vec<String> = paths.iter().map(|p| last_component(p)).collect();
                steps.push(Step {
                    kind: ReplayKind::Edit,
                    text: if names.is_empty() {
                        "Edited files".to_string()
                    } else {
                        format!(
                            "Edited {}",
                            names.iter().take(3).cloned().collect::<Vec<_>>().join(", ")
                        )
                    },
                    date: event.date,
                    exit_code: None,
                });
            }
            LogEventKind::Read(path) => {
                steps.push(Step {
                    kind: ReplayKind::Read,
                    text: format!("Read {}", last_component(path)),
                    date: event.date,
                    exit_code: None,
                });
            }
            LogEventKind::Agent => {}
        }
    }

    Some(Lap {
        id: id.to_string(),
        agent: agent_name.to_string(),
        repo_path: repo.to_string(),
        task: title.map(&redact),
        started_at: first.date,
        ended_at: last.date,
        agent_seconds,
        // Logs don't say how long you spent reading or deciding.
        hands_on_seconds: None,
        step_ins,
        commits,
        files_modified: files.len() as i64,
        steps: steps
            .split_at(steps.len().saturating_sub(MAX_STEPS))
            .1
            .to_vec(),
        edited_paths: edited,
    })
}

// MARK: - SessionLapReader helpers

/// `userText` — a prompt worth showing: not a tool echo, an injected
/// instruction file or empty. `clean_prompt` is AgentActivityReader's seam.
pub fn user_text(raw: &str, clean_prompt: impl Fn(&str) -> Option<String>) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.starts_with("# AGENTS.md instructions")
        || trimmed.starts_with("<environment_context")
        || trimmed.starts_with("Caveat:")
    {
        return None;
    }
    clean_prompt(trimmed).map(|p| p.chars().take(400).collect())
}

/// `title(_:)` — "# Task: Fix checkout" → "Fix checkout", capped 90.
pub fn lap_title(raw: &str) -> String {
    let mut text = raw.lines().next().unwrap_or(raw).to_string();
    while text.starts_with('#') {
        text.remove(0);
    }
    let mut text = text.trim().to_string();
    if text.to_lowercase().starts_with("task:") {
        text = text[5..].trim().to_string();
    }
    text.chars().take(90).collect()
}

/// `date(_:)` — ISO8601 with or without fractional seconds.
pub fn iso_date(text: &str) -> Option<f64> {
    crate::text::iso_date(text)
}

/// `codexLap`'s command pick — `["zsh","-lc","<cmd>"]` → "<cmd>".
pub fn codex_command(parts: &[String]) -> String {
    if parts.len() >= 3 && parts[1] == "-lc" {
        parts[2].clone()
    } else {
        parts.join(" ")
    }
}

/// `codexLap`'s repo fix — strip a "file://" prefix from cwd.
pub fn codex_repo(cwd: &str) -> String {
    cwd.replace("file://", "")
}

/// The window guard both parsers share: the window must contain at
/// least one non-agent event.
pub fn window_has_real_event(events: &[LogEvent]) -> bool {
    events
        .iter()
        .any(|e| !matches!(e.kind, LogEventKind::Agent))
}

/// `lines`'s guard — lines ≥ 2 MB are skipped.
pub const MAX_LINE_BYTES_LAP: usize = 2_000_000;

// MARK: - LapPrivacy

/// `LapPrivacy.key`.
pub const HIDDEN_FOLDERS_KEY: &str = "privacy.hiddenFolders.v1";

/// `isHidden(_:hidden:)` — a hidden folder covers itself and everything
/// beneath it, standardized both sides.
pub fn is_hidden(path: &str, hidden: &[String]) -> bool {
    let standard = crate::transform::standardize_path(path);
    hidden.iter().any(|folder| {
        let base = crate::transform::standardize_path(folder);
        standard == base
            || standard.starts_with(&format!(
                "{}{}",
                base,
                if base.ends_with('/') { "" } else { "/" }
            ))
    })
}

/// `setHiddenFolders`'s write shape — deduped, sorted.
pub fn normalized_hidden(folders: &[String]) -> Vec<String> {
    let mut set: Vec<String> = folders
        .iter()
        .cloned()
        .collect::<HashSet<_>>()
        .into_iter()
        .collect();
    set.sort();
    set
}

// MARK: - AwaySummary

/// `AwaySummary.threshold` — idle this long counts as being away.
pub const AWAY_THRESHOLD: f64 = 10.0 * 60.0;

/// `AwaySummary.Line`.
#[derive(Clone, Debug, PartialEq)]
pub struct AwayLine {
    pub agent: String,
    pub project: String,
    pub steps: usize,
    pub commits: usize,
    pub failures: usize,
    /// What the work was, when known.
    pub task: Option<String>,
}

/// `AwaySummary`.
#[derive(Clone, Debug, PartialEq)]
pub struct AwaySummary {
    pub since: f64,
    pub until: f64,
    pub lines: Vec<AwayLine>,
    pub waiting: usize,
    /// Who is waiting on an approval, by display name.
    pub waiting_agents: Vec<String>,
}

impl AwaySummary {
    /// `commits`.
    pub fn commits(&self) -> usize {
        self.lines.iter().map(|l| l.commits).sum()
    }

    /// `headline` — "3 agents ran · 2 commits · 1 waiting for you".
    pub fn headline(&self) -> String {
        let mut parts = vec![format!(
            "{} agent{} ran",
            self.lines.len(),
            if self.lines.len() == 1 { "" } else { "s" }
        )];
        let commits = self.commits();
        if commits > 0 {
            parts.push(format!(
                "{commits} commit{}",
                if commits == 1 { "" } else { "s" }
            ));
        }
        if self.waiting > 0 {
            parts.push(format!("{} waiting for you", self.waiting));
        }
        parts.join(" \u{00B7} ")
    }

    /// `sentences` — "Codex shipped 1 commit in shop. Claude Code needs
    /// your approval."
    pub fn sentences(&self) -> String {
        let mut out: Vec<String> = self
            .lines
            .iter()
            .take(3)
            .map(|line| {
                if line.commits > 0 {
                    let what = line
                        .task
                        .as_ref()
                        .map(|t| format!(": {}", t.chars().take(60).collect::<String>()))
                        .unwrap_or_default();
                    format!(
                        "{} shipped {} commit{} in {}{}.",
                        line.agent,
                        line.commits,
                        if line.commits == 1 { "" } else { "s" },
                        line.project,
                        what
                    )
                } else if line.failures > 0 {
                    format!(
                        "{} hit {} failure{} in {}.",
                        line.agent,
                        line.failures,
                        if line.failures == 1 { "" } else { "s" },
                        line.project
                    )
                } else {
                    format!(
                        "{} worked in {} ({} step{}).",
                        line.agent,
                        line.project,
                        line.steps,
                        if line.steps == 1 { "" } else { "s" }
                    )
                }
            })
            .collect();
        if self.lines.len() > 3 {
            out.push(format!("{} more ran.", self.lines.len() - 3));
        }
        let mut names: Vec<String> = self
            .waiting_agents
            .iter()
            .cloned()
            .collect::<HashSet<_>>()
            .into_iter()
            .collect();
        names.sort();
        if self.waiting == 1 {
            if let Some(name) = names.first() {
                out.push(format!("{name} needs your approval."));
            }
        } else if self.waiting > 0 {
            if names.len() == 1 {
                out.push(format!(
                    "{} has {} approvals waiting.",
                    names[0], self.waiting
                ));
            } else {
                out.push(format!("{} approvals are waiting.", self.waiting));
            }
        }
        out.join(" ")
    }
}

/// `lines(fromLaps:since:now:)` — prompt/steered steps don't count as work.
pub fn lines_from_laps(
    laps: &[Lap],
    since: f64,
    now: f64,
    agent_name: impl Fn(&Lap) -> String,
) -> Vec<AwayLine> {
    laps.iter()
        .filter_map(|lap| {
            let steps: Vec<&Step> = lap
                .steps
                .iter()
                .filter(|s| {
                    s.date >= since
                        && s.date <= now
                        && s.kind != ReplayKind::Prompt
                        && s.kind != ReplayKind::Steered
                })
                .collect();
            if steps.is_empty() {
                return None;
            }
            Some(AwayLine {
                agent: agent_name(lap),
                project: lap.repo_path.clone(),
                steps: steps.len(),
                commits: steps
                    .iter()
                    .filter(|s| s.kind == ReplayKind::Committed)
                    .count(),
                failures: steps
                    .iter()
                    .filter(|s| s.kind == ReplayKind::Failed)
                    .count(),
                task: lap.task.clone(),
            })
        })
        .collect()
}

/// `make(sessions:pending:since:now:)` — the live-session variant; nil
/// when nothing happened and nothing waits.
pub fn away_make(
    sessions: &[HookSession],
    pending: usize,
    since: f64,
    now: f64,
    waiting_agents: &[String],
) -> Option<AwaySummary> {
    let mut lines: Vec<AwayLine> = sessions
        .iter()
        .filter_map(|session| {
            let steps: Vec<&crate::model::ReplayStep> = session
                .steps
                .iter()
                .filter(|s| s.date >= since && s.date <= now)
                .collect();
            if steps.is_empty() {
                return None;
            }
            Some(AwayLine {
                agent: session.kind.short_name().to_string(),
                project: last_component(&session.repo_path),
                steps: steps.len(),
                commits: steps
                    .iter()
                    .filter(|s| s.kind == ReplayKind::Committed)
                    .count(),
                failures: steps
                    .iter()
                    .filter(|s| s.kind == ReplayKind::Failed)
                    .count(),
                task: session.task.clone(),
            })
        })
        .collect();
    lines.sort_by(|a, b| {
        (b.commits, b.steps, b.project.clone()).cmp(&(a.commits, a.steps, a.project.clone()))
    });
    if lines.is_empty() && pending == 0 {
        return None;
    }
    Some(AwaySummary {
        since,
        until: now,
        lines,
        waiting: pending,
        waiting_agents: waiting_agents.to_vec(),
    })
}

/// `merged(_:extra:pending:since:now:)` — extra lines in, most shipped
/// first; nil only when truly nothing.
pub fn away_merged(
    summary: Option<AwaySummary>,
    extra: Vec<AwayLine>,
    pending: usize,
    since: f64,
    now: f64,
    waiting_agents: &[String],
) -> Option<AwaySummary> {
    let mut lines = summary.map(|s| s.lines).unwrap_or_default();
    lines.extend(extra);
    lines.sort_by(|a, b| {
        (b.commits, b.steps, b.project.clone()).cmp(&(a.commits, a.steps, a.project.clone()))
    });
    if lines.is_empty() && pending == 0 {
        return None;
    }
    Some(AwaySummary {
        since,
        until: now,
        lines,
        waiting: pending,
        waiting_agents: waiting_agents.to_vec(),
    })
}

// MARK: - ShareMask

/// `ShareMask` rules — home paths, user@host, host names, IPs.
/// Each is (pattern, template).
pub fn share_mask_rules() -> Vec<(regex::Regex, &'static str)> {
    [
        (r"/(?:Users|home)/[^/\s]+", "~"),
        (
            r"\b[A-Za-z0-9._-]+@[A-Za-z0-9.-]+\.(?:local|lan|internal|corp|home)\b",
            "\u{2022}\u{2022}\u{2022}@\u{2022}\u{2022}\u{2022}",
        ),
        (
            r"\b[a-z][a-z0-9_-]{0,31}@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\b",
            "\u{2022}\u{2022}\u{2022}@\u{2022}\u{2022}\u{2022}",
        ),
        (
            r"\b[A-Za-z0-9-]+\.(?:local|lan|internal|corp)\b",
            "\u{2022}\u{2022}\u{2022}",
        ),
        (r"\b(?:\d{1,3}\.){3}\d{1,3}\b", "\u{2022}\u{2022}\u{2022}"),
    ]
    .iter()
    .map(|(p, t)| (regex::Regex::new(p).unwrap(), *t))
    .collect()
}

/// `ShareMask.mask` — redact first, then every rule in order.
pub fn mask(text: &str, redact: impl Fn(&str) -> String) -> String {
    let mut result = redact(text);
    for (pattern, template) in share_mask_rules() {
        result = pattern.replace_all(&result, template).into_owned();
    }
    result
}

/// `ShareMask.Segment` — a piece of masked text and whether masking put
/// it there.
#[derive(Clone, Debug, PartialEq)]
pub struct MaskSegment {
    pub text: String,
    pub masked: bool,
}

const SEG_OPEN: char = '\u{E000}';
const SEG_CLOSE: char = '\u{E001}';

/// `ShareMask.segments` — `mask` split so a preview can show what was
/// hidden. Never contains the original, only what replaced it.
pub fn mask_segments(text: &str, redact: impl Fn(&str) -> String) -> Vec<MaskSegment> {
    let mut result = redact(text);
    for (pattern, template) in share_mask_rules() {
        let wrapped = format!("{SEG_OPEN}{template}{SEG_CLOSE}");
        result = pattern.replace_all(&result, wrapped.as_str()).into_owned();
    }
    let mut segments: Vec<MaskSegment> = Vec::new();
    let mut current = String::new();
    let mut current_masked = false;
    let mut inside = false;
    for character in result.chars() {
        if character == SEG_OPEN {
            inside = true;
            continue;
        }
        if character == SEG_CLOSE {
            inside = false;
            continue;
        }
        // Bullets come from the redactor or a rule above.
        let masked = inside || character == '\u{2022}';
        if masked != current_masked && !current.is_empty() {
            segments.push(MaskSegment {
                text: std::mem::take(&mut current),
                masked: current_masked,
            });
        }
        current_masked = masked;
        current.push(character);
    }
    if !current.is_empty() {
        segments.push(MaskSegment {
            text: current,
            masked: current_masked,
        });
    }
    segments
}

/// `previewLines(_:limit:)` — up to `limit` deduped lines that masking
/// changed.
pub fn preview_lines(
    laps: &[Lap],
    limit: usize,
    redact: impl Fn(&str) -> String,
) -> Vec<Vec<MaskSegment>> {
    let mut seen = HashSet::new();
    let mut lines: Vec<Vec<MaskSegment>> = Vec::new();
    let texts: Vec<String> = laps
        .iter()
        .filter_map(|l| l.task.clone())
        .chain(
            laps.iter()
                .flat_map(|l| l.steps.iter().map(|s| s.text.clone())),
        )
        .collect();
    for text in texts.iter().filter(|t| !t.is_empty()) {
        let line = mask_segments(text, &redact);
        if !line.iter().any(|s| s.masked) {
            continue;
        }
        let key: String = line.iter().map(|s| s.text.clone()).collect();
        if !seen.insert(key) {
            continue;
        }
        lines.push(line);
        if lines.len() == limit {
            break;
        }
    }
    lines
}

// MARK: - LapExport

/// `LapExport.Level`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExportLevel {
    Stats,
    Summary,
    Replay,
}

impl ExportLevel {
    /// `title`.
    pub fn title(&self) -> &'static str {
        match self {
            Self::Stats => "Stats only",
            Self::Summary => "Summary",
            Self::Replay => "Replay",
        }
    }

    /// `rawValue`.
    pub fn raw_value(&self) -> &'static str {
        match self {
            Self::Stats => "stats",
            Self::Summary => "summary",
            Self::Replay => "replay",
        }
    }
}

/// `LapExport.Format`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExportFormat {
    Markdown,
    Json,
}

/// `LapExport.Totals`.
#[derive(Clone, Debug, PartialEq)]
pub struct ExportTotals {
    pub laps: usize,
    pub agent_minutes: i64,
    /// Nil when no lap measured it.
    pub hands_on_minutes: Option<i64>,
    pub step_ins: i64,
    pub commits: usize,
}

impl ExportTotals {
    /// `leverage` — agent min ÷ hands-on min; nil when no hands-on.
    pub fn leverage(&self) -> Option<f64> {
        self.hands_on_minutes
            .filter(|h| *h > 0)
            .map(|h| self.agent_minutes as f64 / h as f64)
    }

    /// `handsOnText` — "—" when unmeasured.
    pub fn hands_on_text(&self) -> String {
        self.hands_on_minutes
            .map(|m| m.to_string())
            .unwrap_or_else(|| "\u{2014}".to_string())
    }

    /// `leverageText` — "12×", "3.2×", or "—".
    pub fn leverage_text(&self) -> String {
        self.leverage()
            .map(|l| {
                if l >= 10.0 {
                    format!("{}\u{00D7}", l.round() as i64)
                } else {
                    format!("{l:.1}\u{00D7}")
                }
            })
            .unwrap_or_else(|| "\u{2014}".to_string())
    }
}

/// `totals(_:)`.
pub fn export_totals(laps: &[Lap]) -> ExportTotals {
    ExportTotals {
        laps: laps.len(),
        agent_minutes: (laps.iter().map(|l| l.agent_seconds).sum::<f64>() / 60.0).round() as i64,
        hands_on_minutes: if laps.iter().any(|l| l.hands_on_seconds.is_some()) {
            Some(
                (laps.iter().filter_map(|l| l.hands_on_seconds).sum::<f64>() / 60.0).round() as i64,
            )
        } else {
            None
        },
        step_ins: laps.iter().map(|l| l.step_ins).sum(),
        commits: laps.iter().map(|l| l.commits.len()).sum(),
    }
}

fn minutes(seconds: f64) -> i64 {
    (seconds / 60.0).round() as i64
}

/// `shipped(_:)` — committed step texts, masked.
fn shipped(lap: &Lap, clean: &dyn Fn(&str) -> String) -> Vec<String> {
    lap.steps
        .iter()
        .filter(|s| s.kind == ReplayKind::Committed)
        .map(|s| clean(&s.text))
        .collect()
}

/// `markdown(_:level:)` — `format_time` is the "yyyy-MM-dd HH:mm" seam,
/// `clean` the ShareMask seam.
pub fn export_markdown(
    laps: &[Lap],
    level: ExportLevel,
    format_time: impl Fn(f64) -> String,
    clean: impl Fn(&str) -> String,
) -> String {
    let total = export_totals(laps);
    let mut out = vec![
        "# Agent laps".to_string(),
        String::new(),
        format!(
            "{} laps \u{00B7} {} agent min \u{00B7} {} hands-on min \u{00B7} {} leverage \u{00B7} {} step-ins \u{00B7} {} commits",
            total.laps,
            total.agent_minutes,
            total.hands_on_text(),
            total.leverage_text(),
            total.step_ins,
            total.commits
        ),
        String::new(),
    ];
    for (index, lap) in laps.iter().enumerate() {
        out.push(format!(
            "## Lap {} \u{00B7} {} \u{00B7} {}",
            index + 1,
            lap.agent,
            clean(&lap.repo_path)
        ));
        if level != ExportLevel::Stats {
            if let Some(task) = &lap.task {
                out.push(String::new());
                out.push(format!("> {}", clean(task)));
            }
        }
        out.push(String::new());
        out.push(format!(
            "- {} to {}",
            format_time(lap.started_at),
            format_time(lap.ended_at)
        ));
        out.push(format!(
            "- {} agent min, {} hands-on min",
            minutes(lap.agent_seconds),
            lap.hands_on_seconds
                .map(minutes)
                .map(|m| m.to_string())
                .unwrap_or_else(|| "\u{2014}".to_string())
        ));
        out.push(format!(
            "- {} step-ins, {} commits, {} files modified",
            lap.step_ins,
            lap.commits.len(),
            lap.files_modified
        ));
        if level != ExportLevel::Stats {
            let shipped = shipped(lap, &clean);
            if !shipped.is_empty() {
                out.push(format!("- Shipped: {}", shipped.join(", ")));
            }
        }
        if level == ExportLevel::Replay && !lap.steps.is_empty() {
            out.push(String::new());
            for (number, step) in lap.steps.iter().enumerate() {
                out.push(format!("{}. {}", number + 1, clean(&step.text)));
            }
        }
        out.push(String::new());
    }
    out.join("\n")
}

/// `json(_:level:)` — `iso` is the ISO8601 seam, `clean` ShareMask.
pub fn export_json(
    laps: &[Lap],
    level: ExportLevel,
    iso: impl Fn(f64) -> String,
    clean: impl Fn(&str) -> String,
) -> serde_json::Value {
    let objects: Vec<serde_json::Value> = laps
        .iter()
        .map(|lap| {
            let mut object = serde_json::json!({
                "agent": lap.agent,
                "project": clean(&lap.repo_path),
                "started_at": iso(lap.started_at),
                "ended_at": iso(lap.ended_at),
                "agent_minutes": minutes(lap.agent_seconds),
                "hands_on_minutes": lap.hands_on_seconds.map(minutes),
                "step_ins": lap.step_ins,
                "commits": lap.commits.len(),
                "files_modified": lap.files_modified,
            });
            if level != ExportLevel::Stats {
                if let Some(task) = &lap.task {
                    object["task"] = serde_json::json!(clean(task));
                }
                object["commit_hashes"] = serde_json::json!(lap
                    .commits
                    .iter()
                    .filter(|c| !c.is_empty())
                    .collect::<Vec<_>>());
                object["shipped"] = serde_json::json!(shipped(lap, &clean));
            }
            if level == ExportLevel::Replay {
                object["steps"] = serde_json::json!(lap
                    .steps
                    .iter()
                    .map(|step| {
                        let mut row = serde_json::json!({
                            "kind": step.kind,
                            "text": clean(&step.text),
                            "at": iso(step.date),
                        });
                        if let Some(code) = step.exit_code {
                            row["exit_code"] = serde_json::json!(code);
                        }
                        row
                    })
                    .collect::<Vec<_>>());
            }
            object
        })
        .collect();
    let total = export_totals(laps);
    serde_json::json!({
        "level": level.raw_value(),
        "totals": {
            "laps": total.laps,
            "agent_minutes": total.agent_minutes,
            "hands_on_minutes": total.hands_on_minutes,
            "leverage": total.leverage().map(|l| (l * 10.0).round() / 10.0),
            "step_ins": total.step_ins,
            "commits": total.commits,
        },
        "laps": objects,
    })
}
