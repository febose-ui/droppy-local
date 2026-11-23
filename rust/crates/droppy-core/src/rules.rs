//! `AlwaysAllowRule` ported — "always allow" for one repo + command shape.
//! Deliberately narrow: a rule never covers a command that chains, pipes or
//! redirects, and some commands are never offered at all.

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct AlwaysAllowRule {
    pub repo: String,
    pub tool: String,
    /// Leading words the command must start with. Empty for a non-shell tool.
    pub prefix: Vec<String>,
}

impl AlwaysAllowRule {
    pub fn id(&self) -> String {
        format!("{}|{}|{}", self.repo, self.tool, self.prefix.join(" "))
    }
    /// How the card names it: "git status", or "Edit".
    pub fn label(&self) -> String {
        if self.prefix.is_empty() {
            self.tool.clone()
        } else {
            self.prefix.join(" ")
        }
    }

    /// Commands whose first word alone can do too much to approve wholesale.
    pub const NEVER_ALWAYS: &[&str] = &[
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
    ];

    /// Tools where the second word picks the sub-command: `git push` is not `git status`.
    pub const SUBCOMMAND_TOOLS: &[&str] = &[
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
    ];

    /// Characters that let one command run another or write somewhere.
    const UNSAFE: &[char] = &[
        ';', '&', '|', '`', '$', '>', '<', '\n', '\r', '(', ')', '{', '}', '*', '?', '\\', '!',
    ];

    pub fn is_shell(tool: &str) -> bool {
        [
            "Bash",
            "shell",
            "exec_command",
            "local_shell",
            "container.exec",
        ]
        .contains(&tool)
    }

    /// Plain words, or None when the command isn't simple enough to match safely.
    pub fn words(command: &str) -> Option<Vec<String>> {
        let trimmed = command.trim();
        if trimmed.is_empty()
            || trimmed.chars().any(|c| Self::UNSAFE.contains(&c))
            || trimmed.contains('"')
            || trimmed.contains('\'')
        {
            return None;
        }
        Some(
            trimmed
                .split(|c| [' ', '\t'].contains(&c))
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .collect(),
        )
    }

    /// The rule "Always allow" would save for this request, or None.
    pub fn proposed(repo: &str, tool: &str, command: &str) -> Option<Self> {
        if repo.is_empty() {
            return None;
        }
        if !Self::is_shell(tool) {
            return Some(Self {
                repo: repo.into(),
                tool: tool.into(),
                prefix: vec![],
            });
        }
        let words = Self::words(command)?;
        let first = words.first()?;
        if first.contains('/')
            || first.contains('=')
            || Self::NEVER_ALWAYS.contains(&first.as_str())
        {
            return None;
        }
        if Self::SUBCOMMAND_TOOLS.contains(&first.as_str()) {
            if words.len() <= 1 || words[1].starts_with('-') {
                return None;
            }
            return Some(Self {
                repo: repo.into(),
                tool: tool.into(),
                prefix: words[..2].to_vec(),
            });
        }
        Some(Self {
            repo: repo.into(),
            tool: tool.into(),
            prefix: vec![first.clone()],
        })
    }

    pub fn matches(&self, repo: &str, tool: &str, command: &str) -> bool {
        if repo != self.repo || tool != self.tool {
            return false;
        }
        if !Self::is_shell(tool) {
            return self.prefix.is_empty();
        }
        if self.prefix.is_empty() {
            return false;
        }
        let Some(words) = Self::words(command) else {
            return false;
        };
        words.len() >= self.prefix.len() && words[..self.prefix.len()] == self.prefix[..]
    }
}
