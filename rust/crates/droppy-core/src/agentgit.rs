//! `AgentGit` + `AgentWorktrees` + `AgentCheckpoints` — the git helpers'
//! pure halves: slug/stamp naming, argument builders, porcelain and
//! `ls-tree` output parsing. `/usr/bin/git` runs stay a shell seam.

/// `AgentGit`'s executable.
pub const GIT_EXECUTABLE: &str = "/usr/bin/git";
/// `AgentCheckpoints.refPrefix`.
pub const REF_PREFIX: &str = "refs/droppy/checkpoints/";

/// `AgentWorktrees.slug` — "Fix the double checkout!" →
/// "fix-the-double-checkout"; empty ⇒ "task".
pub fn slug(task: &str) -> String {
    let joined = task
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .take(5)
        .collect::<Vec<_>>()
        .join("-");
    if joined.is_empty() {
        "task".to_string()
    } else {
        joined.chars().take(40).collect()
    }
}

/// `create`'s stamp — `Int(unix) % 1_000_000` in base 36.
pub fn worktree_stamp(now: f64) -> String {
    let value = (now as i64).rem_euclid(1_000_000);
    // Radix-36, lowercase digits matching `String(_:radix:36)`.
    let digits = b"0123456789abcdefghijklmnopqrstuvwxyz";
    if value == 0 {
        return "0".to_string();
    }
    let mut v = value;
    let mut out = Vec::new();
    while v > 0 {
        out.push(digits[(v % 36) as usize]);
        v /= 36;
    }
    out.reverse();
    String::from_utf8(out).unwrap_or_default()
}

/// The worktree name — `\(slug)-\(stamp)`.
pub fn worktree_name(task: &str, now: f64) -> String {
    format!("{}-{}", slug(task), worktree_stamp(now))
}

/// `create`'s root — `~/.notchagent/worktrees/<repo>` (0700).
pub fn worktree_root(home: &str, repo_name: &str) -> String {
    format!("{home}/.notchagent/worktrees/{repo_name}")
}

/// `git -C <top> worktree add -b droppy/<name> <target> HEAD`.
pub fn worktree_add_args(name: &str, target: &str) -> Vec<String> {
    vec![
        "worktree".to_string(),
        "add".to_string(),
        "-b".to_string(),
        format!("droppy/{name}"),
        target.to_string(),
        "HEAD".to_string(),
    ]
}

/// `create`'s tail — an agent started in a subfolder keeps that subfolder
/// in the worktree.
pub fn worktree_result(folder: &str, top: &str, target: &str) -> String {
    let standardized_top = crate::transform::standardize_path(top);
    let standardized_folder = crate::transform::standardize_path(folder);
    let relative = standardized_folder
        .strip_prefix(&standardized_top)
        .unwrap_or(&standardized_folder)
        .trim_matches('/');
    if relative.is_empty() {
        target.to_string()
    } else {
        format!("{target}/{relative}")
    }
}

// MARK: - Checkpoint argument builders

pub fn top_level_args() -> Vec<String> {
    vec!["rev-parse".to_string(), "--show-toplevel".to_string()]
}

pub fn absolute_git_dir_args() -> Vec<String> {
    vec!["rev-parse".to_string(), "--absolute-git-dir".to_string()]
}

pub fn add_all_args() -> Vec<String> {
    vec![
        "add".to_string(),
        "-A".to_string(),
        "--".to_string(),
        ".".to_string(),
    ]
}

pub fn write_tree_args() -> Vec<String> {
    vec!["write-tree".to_string()]
}

pub fn verify_head_args() -> Vec<String> {
    vec![
        "rev-parse".to_string(),
        "--verify".to_string(),
        "-q".to_string(),
        "HEAD".to_string(),
    ]
}

/// `commit-tree <tree> [-p <head>] -m "Droppy checkpoint: <label>"`.
pub fn commit_tree_args(tree: &str, head: Option<&str>, label: &str) -> Vec<String> {
    let mut args = vec!["commit-tree".to_string(), tree.to_string()];
    if let Some(head) = head.filter(|h| !h.is_empty()) {
        args.push("-p".to_string());
        args.push(head.to_string());
    }
    args.push("-m".to_string());
    args.push(format!("Droppy checkpoint: {label}"));
    args
}

/// The throwaway commit's identity environment.
pub fn checkpoint_identity_env() -> Vec<(&'static str, &'static str)> {
    vec![
        ("GIT_AUTHOR_NAME", "Droppy"),
        ("GIT_AUTHOR_EMAIL", "droppy@localhost"),
        ("GIT_COMMITTER_NAME", "Droppy"),
        ("GIT_COMMITTER_EMAIL", "droppy@localhost"),
    ]
}

pub fn update_ref_args(id: &str, commit: &str) -> Vec<String> {
    vec![
        "update-ref".to_string(),
        format!("{REF_PREFIX}{id}"),
        commit.to_string(),
    ]
}

pub fn delete_ref_args(id: &str) -> Vec<String> {
    vec![
        "update-ref".to_string(),
        "-d".to_string(),
        format!("{REF_PREFIX}{id}"),
    ]
}

pub fn read_tree_args(commit: &str) -> Vec<String> {
    vec!["read-tree".to_string(), format!("{commit}^{{tree}}")]
}

pub fn checkout_index_args() -> Vec<String> {
    vec![
        "checkout-index".to_string(),
        "-a".to_string(),
        "-f".to_string(),
    ]
}

/// `ls-tree -r --name-only -z <commit>` — run with `trimOutput: false`.
pub fn ls_tree_args(commit: &str) -> Vec<String> {
    vec![
        "ls-tree".to_string(),
        "-r".to_string(),
        "--name-only".to_string(),
        "-z".to_string(),
        commit.to_string(),
    ]
}

/// `status --porcelain --untracked-files=all`.
pub fn status_args() -> Vec<String> {
    vec![
        "status".to_string(),
        "--porcelain".to_string(),
        "--untracked-files=all".to_string(),
    ]
}

/// `take`'s checkpoint id — unix milliseconds + "-" + 6 lowercase id
/// chars (UUID().prefix(6) shell-side).
pub fn checkpoint_id(now: f64, uuid_prefix6: &str) -> String {
    format!("{}-{}", (now * 1000.0) as i64, uuid_prefix6.to_lowercase())
}

/// `files(in:repo:)`'s parse — NUL-separated names.
pub fn ls_tree_files(output: &str) -> Vec<String> {
    output
        .split('\0')
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .collect()
}

/// `changedFiles`'s git-status parse — drop the 3-char status, take the
/// right side of a " -> " rename.
pub fn porcelain_files(output: &str) -> Vec<String> {
    output
        .lines()
        .filter(|line| line.len() > 3)
        .map(|line| {
            let name = &line[3..];
            match name.find(" -> ") {
                Some(index) => name[index + 4..].to_string(),
                None => name.to_string(),
            }
        })
        .collect()
}

/// `changedFiles(repo:edited:)` — the hook's list relativised to the
/// repo top, else the porcelain parse. `repo_top` is the resolved
/// `topLevel(repo) ?? repo`, or None when there is no repo at all.
pub fn changed_files(
    repo_top: Option<&str>,
    edited: &std::collections::HashSet<String>,
    status_output: Option<&str>,
) -> Vec<String> {
    let Some(top) = repo_top else {
        let mut out: Vec<String> = edited.iter().cloned().collect();
        out.sort();
        return out;
    };
    if !edited.is_empty() {
        let mut out: Vec<String> = edited
            .iter()
            .map(|path| {
                path.strip_prefix(&format!("{top}/"))
                    .unwrap_or(path)
                    .to_string()
            })
            .collect();
        out.sort();
        return out;
    }
    match status_output {
        Some(output) => porcelain_files(output),
        None => Vec::new(),
    }
}
