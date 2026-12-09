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

    private static let isCommitRegex = try! NSRegularExpression(pattern: #"(^|[\s;&|])git\s+(-C\s+\S+\s+)?commit\b"#)

    private static func isValidCommitHash(_ text: String) -> Bool {
        let utf8 = text.utf8
        guard (7...40).contains(utf8.count) else { return false }
        return utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    static func isCommit(_ command: String) -> Bool {
        guard command.contains("git"), command.contains("commit") else { return false }
        let range = NSRange(location: 0, length: (command as NSString).length)
        return isCommitRegex.firstMatch(in: command, range: range) != nil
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
