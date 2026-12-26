import Foundation

/// "Always allow" for one repository and one command shape, e.g. `git status`
/// in droppy. Kept deliberately narrow: a rule never covers a command that
/// chains, pipes or redirects, and some commands are never offered at all.
struct AlwaysAllowRule: Codable, Equatable, Hashable, Identifiable, Sendable {
    let repo: String
    let tool: String
    /// Leading words the command must start with. Empty for a non-shell tool,
    /// where the rule covers that tool in that repository.
    let prefix: [String]

    var id: String { "\(repo)|\(tool)|\(prefix.joined(separator: " "))" }

    /// How the card names it: "git status", or "Edit".
    var label: String { prefix.isEmpty ? tool : prefix.joined(separator: " ") }

    static let shellTools: Set<String> = ["Bash", "shell", "exec_command", "local_shell", "container.exec"]

    /// Commands whose first word alone can do too much to approve wholesale.
    static let neverAlways: Set<String> = [
        "rm", "rmdir", "sudo", "su", "doas", "dd", "mkfs", "diskutil", "chmod", "chown", "chflags",
        "curl", "wget", "sh", "bash", "zsh", "fish", "eval", "exec", "env", "xargs", "ssh", "scp",
        "rsync", "kill", "killall", "pkill", "launchctl", "osascript", "security", "defaults",
        "open", "mv", "cp", "ln", "find", "python", "python3", "node", "ruby", "perl", "git-lfs",
        "command", "builtin", "nohup", "nice", "time", "timeout", "stdbuf", "sed", "awk", "tee",
        "lua", "php", "pwsh", "tclsh",
        ".", "source", "tar", "zip", "unzip", "rg", "fd", "nc", "ncat", "netcat", "socat", "sftp",
        "ftp", "patch", "install", "truncate", "sqlite3", "tmux", "screen", "script", "expect",
        "crontab", "at", "codesign", "xattr", "plutil", "ditto", "hdiutil", "installer", "pkgutil",
        "chsh", "dscl", "scutil", "networksetup", "pmset", "pbcopy", "git-upload-pack", "git-receive-pack",
    ]

    /// Tools where the second word picks the sub-command: `git push` is not `git status`.
    static let subcommandTools: Set<String> = [
        "git", "npm", "pnpm", "yarn", "bun", "npx", "swift", "cargo", "go", "make", "docker",
        "kubectl", "brew", "gh", "psql", "mix", "bundle", "rails", "pip", "pip3", "uv", "deno",
        "xcodebuild", "terraform", "pod", "dotnet", "gradle", "mvn",
    ]

    /// Sub-commands of `subcommandTools` that can mutate remote history,
    /// destroy working-tree state, or inject executable hooks/configs.
    static let neverAlwaysSubcommands: [String: Set<String>] = [
        "git": ["push", "reset", "clean", "rebase", "filter-branch", "filter-repo", "config", "remote", "submodule"],
    ]

    /// Characters that let one command run another or write somewhere.
    static let unsafeCharacters: Set<Character> = [
        ";", "&", "|", "`", "$", ">", "<", "\n", "\r", "(", ")", "{", "}", "[", "]", "*", "?", "\\", "!", "~", "#",
    ]

    static func isShell(_ tool: String) -> Bool { shellTools.contains(tool) }

    /// Plain words, or nil when the command isn't simple enough to match safely.
    static func words(_ command: String) -> [String]? {
        let trimmed = command.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !trimmed.isEmpty,
              !trimmed.contains(where: unsafeCharacters.contains),
              !trimmed.unicodeScalars.contains(where: {
                  $0.value < 0x20 || $0.value == 0x7F || ($0.properties.isWhitespace && $0 != " " && $0 != "\t")
              }),
              !trimmed.contains("\""), !trimmed.contains("'") else { return nil }
        return trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    }

    /// The rule "Always allow" would save for this request, or nil if it can't be offered.
    static func proposed(repo: String, tool: String, command: String) -> AlwaysAllowRule? {
        guard !repo.isEmpty else { return nil }
        guard isShell(tool) else { return AlwaysAllowRule(repo: repo, tool: tool, prefix: []) }
        guard let words = words(command), let first = words.first,
              !first.contains("/"), !first.contains("=") else { return nil }
        // Default macOS APFS is case-insensitive, so `RM` or `Git push` resolves
        // to the same binary as `rm` or `git push`.
        let lowerFirst = first.lowercased()
        guard !neverAlways.contains(lowerFirst) else { return nil }
        if subcommandTools.contains(lowerFirst) {
            guard words.count > 1, !words[1].hasPrefix("-") else { return nil }
            if let blocked = neverAlwaysSubcommands[lowerFirst], blocked.contains(words[1].lowercased()) {
                return nil
            }
            return AlwaysAllowRule(repo: repo, tool: tool, prefix: Array(words.prefix(2)))
        }
        return AlwaysAllowRule(repo: repo, tool: tool, prefix: [first])
    }

    func matches(repo: String, tool: String, command: String) -> Bool {
        guard repo == self.repo, tool == self.tool else { return false }
        guard Self.isShell(tool) else { return prefix.isEmpty }
        guard !prefix.isEmpty, let words = Self.words(command), words.count >= prefix.count else { return false }
        return Array(words.prefix(prefix.count)) == prefix
    }
}

/// Saved rules, under `agents.alwaysAllow.v1`.
struct AlwaysAllowStore {
    static let key = "agents.alwaysAllow.v1"
    let defaults: UserDefaults

    func load() -> [AlwaysAllowRule] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([AlwaysAllowRule].self, from: data)) ?? []
    }

    func save(_ rules: [AlwaysAllowRule]) {
        if let data = try? JSONEncoder().encode(rules) { defaults.set(data, forKey: Self.key) }
    }
}
