//! `GitOverlapDetector` ported — "two agents on the same file": sessions in
//! one repo edited the same file in the last half hour and `git status` still
//! shows it changed. `dirty(repo)` and lap-id resolution stay injectable.

use crate::lapboard::Lap;
use serde::Serialize;
use std::collections::{HashMap, HashSet};

pub const WINDOW: f64 = 30.0 * 60.0;

#[derive(Clone, Debug, Serialize)]
pub struct AgentOverlap {
    pub file: String,
    pub agents: Vec<String>,
    pub date: f64,
    pub latest: Option<String>,
    pub names: HashMap<String, String>,
}

/// `dirty(repo)` returns the absolute paths `git status` lists as changed.
pub fn overlaps<F, R>(laps: &[Lap], now: f64, dirty: F, resolve: R) -> Vec<AgentOverlap>
where
    F: Fn(&str) -> HashSet<String>,
    R: Fn(&Lap) -> String,
{
    let since = now - WINDOW;
    let active: Vec<&Lap> = laps
        .iter()
        .filter(|l| l.ended_at >= since && !l.edited_paths.is_empty())
        .collect();
    let mut found = Vec::new();
    let mut by_repo: HashMap<&str, Vec<&Lap>> = HashMap::new();
    for lap in active {
        by_repo.entry(&lap.repo_path).or_default().push(lap);
    }
    for (repo, group) in by_repo {
        if group.iter().map(|l| &l.id).collect::<HashSet<_>>().len() <= 1 {
            continue;
        }
        let mut editors: HashMap<&str, Vec<(&Lap, f64)>> = HashMap::new();
        for lap in &group {
            for (path, date) in &lap.edited_paths {
                if *date >= since {
                    editors.entry(path).or_default().push((lap, *date))
                }
            }
        }
        let changed = dirty(repo);
        for (path, edits) in editors
            .iter()
            .filter(|(_, v)| v.iter().map(|(l, _)| &l.id).collect::<HashSet<_>>().len() > 1)
        {
            if !changed.contains(*path) {
                continue;
            }
            let mut ordered = edits.clone();
            ordered.sort_by(|a, b| a.1.partial_cmp(&b.1).unwrap());
            let mut ids: Vec<String> = Vec::new();
            let mut names: HashMap<String, String> = HashMap::new();
            for (lap, _) in &ordered {
                let id = resolve(lap);
                if !ids.contains(&id) {
                    ids.push(id.clone())
                } // NSOrderedSet: first-seen order, no dupes
                names.insert(id, lap.agent.clone());
            }
            found.push(AgentOverlap {
                file: path.to_string(),
                date: ordered.last().map(|(_, d)| *d).unwrap_or(now),
                latest: ids.last().cloned(),
                agents: ids,
                names,
            });
        }
    }
    found.sort_by(|a, b| b.date.partial_cmp(&a.date).unwrap());
    found
}

/// Absolute paths of changed files in the repo containing `path` — the
/// `gitDirty` helper (porcelain status, rename arrow and quoting handled).
pub fn git_dirty(path: &str) -> HashSet<String> {
    let top = git(path, &["rev-parse", "--show-toplevel"])
        .trim()
        .to_string();
    if top.is_empty() {
        return HashSet::new();
    }
    let status = git(&top, &["status", "--porcelain", "--untracked-files=all"]);
    let mut result = HashSet::new();
    for line in status.lines() {
        if line.len() <= 3 {
            continue;
        }
        let mut name = &line[3..];
        if let Some(arrow) = name.rfind(" -> ") {
            name = &name[arrow + 4..];
        }
        let name = name.trim_matches('"');
        result.insert(format!("{top}/{name}"));
    }
    result
}

fn git(repo: &str, arguments: &[&str]) -> String {
    let out = std::process::Command::new("/usr/bin/git")
        .arg("-C")
        .arg(repo)
        .args(arguments)
        .output();
    match out {
        Ok(o) if o.status.success() => String::from_utf8_lossy(&o.stdout).into_owned(),
        _ => String::new(),
    }
}
