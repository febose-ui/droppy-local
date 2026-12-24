import Foundation

/// AgentHub — telemetry ingestion: hook events become session state and replay steps. Split from the monolithic hub; everything here is
/// main-actor state mutation on the same object, nothing leaves the module.
extension AgentHub {
    // MARK: Telemetry

    func record(_ telemetry: AgentTelemetry) {
        let id = telemetry.agentId
        touch(id, kind: telemetry.agentType, repo: telemetry.repoPath, pid: telemetry.pid)
        let tool = telemetry.tool ?? ""
        let command = telemetry.command.map(SecretRedactor.redact)
        let files = telemetry.files ?? []
        let names = files.map { URL(fileURLWithPath: $0).lastPathComponent }
        update(id) { session in
            session.state = telemetry.state
            if let prompt = telemetry.prompt.map(SecretRedactor.redact), !prompt.isEmpty { session.task = prompt }
            switch telemetry.state {
            case .running: session.activity = Self.activity(tool: tool, command: command, files: names)
            default: session.activity = nil
            }
        }
        switch telemetry.event {
        case "UserPromptSubmit":
            if let prompt = telemetry.prompt { appendStep(.prompt, L10n.f("You asked: %@", SecretRedactor.redact(prompt)), to: id) }
        case "PostToolUse", "PostToolUseFailure":
            let failed = telemetry.failed == true || (telemetry.exitCode ?? 0) != 0 || telemetry.event == "PostToolUseFailure"
            if AlwaysAllowRule.isShell(tool), let command {
                if !failed, Self.isCommit(command) {
                    let hash = telemetry.commitHash.flatMap { Self.isValidCommitHash($0) ? $0 : nil }
                    let files = sessions[id]?.filesSinceCommit.count ?? 0
                    update(id) { session in
                        session.commits += 1
                        session.filesSinceCommit.removeAll()
                        if let hash { session.commitHashes.append(HookSession.CommitRef(hash: hash, date: now())) }
                    }
                    appendStep(.committed, files > 0 ? L10n.f(files == 1 ? "Committed · %lld file" : "Committed · %lld files", files) : L10n.s("Committed"), to: id)
                } else {
                    appendStep(failed ? .failed : .ran, L10n.f(failed ? "Failed: %@" : "Ran %@", command), to: id, exitCode: telemetry.exitCode)
                }
            } else if ["Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch"].contains(tool) {
                appendStep(.edit, L10n.f("Edited %@", names.isEmpty ? L10n.s("files") : names.joined(separator: ", ")), to: id)
                update(id) { $0.filesSinceCommit.formUnion(files) }
            } else if tool == "Read" {
                appendStep(.read, L10n.f("Read %@", names.first ?? L10n.s("a file")), to: id)
            } else if !tool.isEmpty {
                appendStep(failed ? .failed : .other, command ?? L10n.f("Used %@", tool), to: id)
            }
        default:
            break
        }
    }


    private static func isValidCommitHash(_ text: String) -> Bool {
        let utf8 = text.utf8
        guard (7...40).contains(utf8.count) else { return false }
        return utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    static func isCommit(_ command: String) -> Bool {
        guard command.contains("git"), command.contains("commit") else { return false }
        let range = NSRange(location: 0, length: (command as NSString).length)
        guard StaticRegexes.gitCommitCommand.firstMatch(in: command, range: range) != nil else { return false }
        let valueFlags: Set<String> = ["-m", "--message", "-F", "--file", "-C", "--reuse-message", "-c",
                                       "--reedit-message", "--fixup", "--squash", "--author", "--date",
                                       "-t", "--template", "--trailer", "--pathspec-from-file", "--cleanup",
                                       "--untracked-files"]
        let globalValueFlags: Set<String> = ["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--config-env"]
        for tokens in shellSegments(command) {
            guard tokens.first == "git" else { continue }
            var index = 1
            while index < tokens.count {
                let token = tokens[index]
                if globalValueFlags.contains(token) { index += 2; continue }
                if token.hasPrefix("-") { index += 1; continue }
                break
            }
            guard index < tokens.count, tokens[index] == "commit" else { continue }
            var argIndex = index + 1
            var excluded = false
            while argIndex < tokens.count {
                let token = tokens[argIndex]
                if token == "--" { break }
                if token == "--dry-run" || token == "--help" || token == "-h" { excluded = true; break }
                if valueFlags.contains(token) { argIndex += 2; continue }
                argIndex += 1
            }
            if !excluded { return true }
        }
        return false
    }

    private static func shellSegments(_ command: String) -> [[String]] {
        var segments: [[String]] = []
        var currentSegment: [String] = []
        var currentToken = ""
        var quote: Character?
        var escaping = false

        func flushToken() {
            if !currentToken.isEmpty {
                currentSegment.append(currentToken)
                currentToken = ""
            }
        }
        func flushSegment() {
            flushToken()
            if !currentSegment.isEmpty {
                segments.append(currentSegment)
                currentSegment = []
            }
        }

        for ch in command {
            if escaping {
                currentToken.append(ch)
                escaping = false
                continue
            }
            if ch == "\\", quote != "'" {
                escaping = true
                continue
            }
            if let activeQuote = quote {
                if ch == activeQuote { quote = nil } else { currentToken.append(ch) }
                continue
            }
            if ch == "'" || ch == "\"" {
                quote = ch
            } else if ch == " " || ch == "\t" {
                flushToken()
            } else if ch == ";" || ch == "|" || ch == "&" || ch == "\n" {
                flushSegment()
            } else {
                currentToken.append(ch)
            }
        }
        flushSegment()
        return segments
    }

    static func activity(tool: String, command: String?, files: [String]) -> String? {
        switch tool {
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch":
            return files.first.map { L10n.f("editing %@", $0) } ?? L10n.s("editing files")
        case "Read": return files.first.map { L10n.f("reading %@", $0) } ?? L10n.s("reading")
        case "Grep", "Glob": return L10n.s("searching")
        case "": return nil
        default:
            if isShell(tool), let command { return L10n.f("running %@", String(command.prefix(60))) }
            return L10n.f("using %@", tool)
        }
    }

    private static func isShell(_ tool: String) -> Bool { AlwaysAllowRule.isShell(tool) }
}
