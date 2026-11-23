//! `SecretRedactor` + `AlwaysAllowRules` — the mask every replay step,
//! prompt, lap and export goes through, and the narrow "Always allow"
//! approval rules.

use serde::{Deserialize, Serialize};

// MARK: - SecretRedactor

/// `SecretRedactor.mask`.
pub const REDACT_MASK: &str = "\u{2022}\u{2022}\u{2022}\u{2022}";

/// The 11 patterns, verbatim order. Index 0 keeps the key + separator.
pub fn redactor_patterns() -> Vec<regex::Regex> {
    [
        // NAME_KEY=value, NAME_TOKEN: value, NAME_SECRET="value",
        // NAME_PASSWORD=value
        r#"(?i)\b([A-Z0-9_]*(?:_KEY|_TOKEN|_SECRET|_PASSWORD|_PASSWD|_PWD|APIKEY|API_KEY))(\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s"']+)"#,
        r"\bsk_(?:live|test)_[A-Za-z0-9]{8,}",
        r"\b(?:rk|pk)_live_[A-Za-z0-9]{8,}",
        r"\bsk-(?:ant-|proj-)?[A-Za-z0-9_\-]{16,}",
        r"\bgh[pousr]_[A-Za-z0-9]{20,}",
        r"\bgithub_pat_[A-Za-z0-9_]{20,}",
        r"\bxox[abprs]-[A-Za-z0-9\-]{10,}",
        r"\bAKIA[0-9A-Z]{16}\b",
        r"\bAIza[0-9A-Za-z_\-]{30,}",
        r"(?i)\bBearer\s+[A-Za-z0-9._\-]{16,}",
        r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----",
    ]
    .iter()
    .map(|p| regex::Regex::new(p).unwrap())
    .collect()
}

/// `SecretRedactor.redact` — pattern 0 keeps `$1$2` + mask; the rest
/// replace the whole match.
pub fn redact(text: &str) -> String {
    let mut result = text.to_string();
    for (index, pattern) in redactor_patterns().iter().enumerate() {
        if index == 0 {
            result = pattern
                .replace_all(&result, format!("$1$2{REDACT_MASK}").as_str())
                .into_owned();
        } else {
            result = pattern.replace_all(&result, REDACT_MASK).into_owned();
        }
    }
    result
}

// MARK: - AlwaysAllowRule

/// `AlwaysAllowRule` — "always allow" for one repository and one
/// command shape, e.g. `git status` in droppy.
#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct AlwaysAllowRule {
    pub repo: String,
    pub tool: String,
    /// Leading words the command must start with. Empty for a non-shell
    /// tool, where the rule covers that tool in that repository.
    pub prefix: Vec<String>,
}

impl AlwaysAllowRule {
    /// `id` — "repo|tool|prefix words".
    pub fn id(&self) -> String {
        format!("{}|{}|{}", self.repo, self.tool, self.prefix.join(" "))
    }

    /// `label` — "git status", or "Edit".
    pub fn label(&self) -> String {
        if self.prefix.is_empty() {
            self.tool.clone()
        } else {
            self.prefix.join(" ")
        }
    }

    /// `matches(repo:tool:command:)`.
    pub fn matches(&self, repo: &str, tool: &str, command: &str) -> bool {
        if repo != self.repo || tool != self.tool {
            return false;
        }
        if !is_shell(tool) {
            return self.prefix.is_empty();
        }
        let Some(words) = words(command) else {
            return false;
        };
        if self.prefix.is_empty() || words.len() < self.prefix.len() {
            return false;
        }
        words[..self.prefix.len()] == self.prefix[..]
    }
}

/// `shellTools`.
pub fn shell_tools() -> std::collections::HashSet<&'static str> {
    [
        "Bash",
        "shell",
        "exec_command",
        "local_shell",
        "container.exec",
    ]
    .into_iter()
    .collect()
}

/// `neverAlways` — first words that can do too much to approve
/// wholesale.
pub fn never_always() -> std::collections::HashSet<&'static str> {
    [
        "rm",
        "rmdir",
        "sudo",
        "su",
        "doas",
        "dd",
        "mkfs",
        "diskutil",
        "chmod",
        "chown",
        "chflags",
        "curl",
        "wget",
        "sh",
        "bash",
        "zsh",
        "fish",
        "eval",
        "exec",
        "env",
        "xargs",
        "ssh",
        "scp",
        "rsync",
        "kill",
        "killall",
        "pkill",
        "launchctl",
        "osascript",
        "security",
        "defaults",
        "open",
        "mv",
        "cp",
        "ln",
        "find",
        "python",
        "python3",
        "node",
        "ruby",
        "perl",
        "git-lfs",
    ]
    .into_iter()
    .collect()
}

/// `subcommandTools` — tools whose second word picks the sub-command.
pub fn subcommand_tools() -> std::collections::HashSet<&'static str> {
    [
        "git",
        "npm",
        "pnpm",
        "yarn",
        "bun",
        "npx",
        "swift",
        "cargo",
        "go",
        "make",
        "docker",
        "kubectl",
        "brew",
        "gh",
        "psql",
        "mix",
        "bundle",
        "rails",
        "pip",
        "pip3",
        "uv",
        "deno",
        "xcodebuild",
        "terraform",
        "pod",
        "dotnet",
        "gradle",
        "mvn",
    ]
    .into_iter()
    .collect()
}

/// `unsafeCharacters`.
fn unsafe_char(c: char) -> bool {
    matches!(
        c,
        ';' | '&'
            | '|'
            | '`'
            | '$'
            | '>'
            | '<'
            | '\n'
            | '\r'
            | '('
            | ')'
            | '{'
            | '}'
            | '*'
            | '?'
            | '\\'
            | '!'
    )
}

/// `isShell(_:)`.
pub fn is_shell(tool: &str) -> bool {
    shell_tools().contains(tool)
}

/// `words(_:)` — plain words, or nil when the command isn't simple
/// enough to match safely.
pub fn words(command: &str) -> Option<Vec<String>> {
    let trimmed = command.trim_matches([' ', '\t']);
    if trimmed.is_empty()
        || trimmed.chars().any(unsafe_char)
        || trimmed.contains('"')
        || trimmed.contains('\'')
    {
        return None;
    }
    Some(
        trimmed
            .split([' ', '\t'])
            .filter(|s| !s.is_empty())
            .map(String::from)
            .collect(),
    )
}

/// `proposed(repo:tool:command:)` — the rule "Always allow" would save,
/// or nil if it can't be offered.
pub fn proposed(repo: &str, tool: &str, command: &str) -> Option<AlwaysAllowRule> {
    if repo.is_empty() {
        return None;
    }
    if !is_shell(tool) {
        return Some(AlwaysAllowRule {
            repo: repo.to_string(),
            tool: tool.to_string(),
            prefix: vec![],
        });
    }
    let words = words(command)?;
    let first = words.first()?;
    if first.contains('/') || first.contains('=') || never_always().contains(first.as_str()) {
        return None;
    }
    if subcommand_tools().contains(first.as_str()) {
        if words.len() <= 1 || words[1].starts_with('-') {
            return None;
        }
        return Some(AlwaysAllowRule {
            repo: repo.to_string(),
            tool: tool.to_string(),
            prefix: words[..2].to_vec(),
        });
    }
    Some(AlwaysAllowRule {
        repo: repo.to_string(),
        tool: tool.to_string(),
        prefix: vec![first.clone()],
    })
}

/// `AlwaysAllowStore.key`.
pub const ALWAYS_ALLOW_KEY: &str = "agents.alwaysAllow.v1";
