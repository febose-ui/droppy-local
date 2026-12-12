import Foundation

extension AgentActivityReader {
    // MARK: Claude Code

    func claudeSessions() -> [AgentSession] {
        ClaudeRoots.all(home: home).flatMap { claudeSessions(root: $0) }
    }

    private func claudeSessions(root: URL) -> [AgentSession] {
        let folder = root.appendingPathComponent("sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { file -> AgentSession? in
                guard let data = try? Data(contentsOf: file),
                      let record = try? decoder.decode(ClaudeRecord.self, from: data),
                      isAlive(record.pid) else { return nil }

                let folderName = String(record.cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" })
                let transcript = root.appendingPathComponent("projects/\(folderName)/\(record.sessionId).jsonl")
                let digest = self.digest(of: transcript, using: Self.readClaudeTail)
                let isWorking = record.status == "busy"
                let startedAt = Date(timeIntervalSince1970: record.startedAt / 1000)

                return AgentSession(
                    id: "claude-\(record.sessionId)",
                    tool: .claude,
                    project: Self.projectName(record.cwd),
                    task: digest.task ?? record.name ?? "Working in \(Self.projectName(record.cwd))",
                    activity: isWorking ? digest.activity : nil,
                    isWorking: isWorking,
                    startedAt: startedAt,
                    statusSince: record.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? startedAt,
                    nativeSessionID: record.sessionId.lowercased(),
                    processID: record.pid,
                    repoPath: record.cwd,
                    recentSteps: digest.recentSteps,
                    lastReply: digest.lastReply
                )
            }
    }

    private static func readClaudeTail(_ tail: TailBuffer) -> Digest {
        var digest = Digest()
        // A short nudge ("continue") is kept only if no real request is found.
        var followUp: String?
        var collected: [(ReplayStep.Kind, String, Date?)] = []
        let stepLimit = 6
        tail.forEachLineReversed { slice in
            if digest.task != nil, digest.activity != nil, digest.lastReply != nil, collected.count >= stepLimit { return false }
            guard let object = json(slice) else { return true }
            let timestamp = date(object["timestamp"])
            switch object["type"] as? String {
            case "last-prompt" where digest.task == nil:
                if let prompt = (object["lastPrompt"] as? String).flatMap(cleanPrompt) {
                    if isFollowUp(prompt) { followUp = followUp ?? prompt } else { digest.task = prompt }
                }
            case "user":
                let text = claudeUserText(object["message"])
                if let prompt = text.flatMap(cleanPrompt) {
                    if digest.task == nil {
                        if isFollowUp(prompt) { followUp = followUp ?? prompt } else { digest.task = prompt }
                    }
                    if collected.count < stepLimit {
                        collected.append((.prompt, "You asked: \(SecretRedactor.redact(String(prompt.prefix(120))))", timestamp))
                    }
                }
            case "assistant":
                let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                for block in content.reversed() {
                    let blockType = block["type"] as? String
                    if blockType == "tool_use", let name = block["name"] as? String {
                        let input = block["input"] as? [String: Any] ?? [:]
                        if digest.activity == nil {
                            digest.activity = describe(tool: name, input: input)
                        }
                        if collected.count < stepLimit, let step = claudeStep(tool: name, input: input) {
                            collected.append((step.0, step.1, timestamp))
                        }
                    } else if blockType == "text", digest.lastReply == nil,
                              let reply = (block["text"] as? String).flatMap({ cleanReply($0) }) {
                        digest.lastReply = reply
                    }
                }
            default:
                break
            }
            return true
        }
        if digest.task == nil { digest.task = followUp }
        digest.recentSteps = Self.finalizeSteps(collected)
        return digest
    }

    private static func claudeUserText(_ rawMessage: Any?) -> String? {
        guard let message = rawMessage as? [String: Any] else { return nil }
        if let text = message["content"] as? String { return text }
        if let blocks = message["content"] as? [[String: Any]] {
            return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
        }
        return nil
    }

    private static func claudeStep(tool: String, input: [String: Any]) -> (ReplayStep.Kind, String)? {
        let file = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Bash":
            if let description = (input["description"] as? String).flatMap({ cleanReply($0, limit: 90) }) {
                return (.ran, description)
            }
            if let command = (input["command"] as? String).flatMap(T3Step.commandWords) {
                return (.ran, "Ran \(command)")
            }
            return (.ran, "Ran a command")
        case "Edit", "Write", "MultiEdit", "NotebookEdit":
            return (.edit, file.map { "Edited \($0)" } ?? "Edited a file")
        case "Read":
            return (.read, file.map { "Read \($0)" } ?? "Read a file")
        case "Grep", "Glob":
            return (.read, "Searched the code")
        case "WebFetch", "WebSearch":
            return (.other, "Looked something up online")
        case "Agent", "Task":
            return (.other, "Ran a helper agent")
        default:
            let short = tool.components(separatedBy: "__").last ?? tool
            return (.other, "Used \(short.replacingOccurrences(of: "_", with: " "))")
        }
    }

    private static func describe(tool: String, input: [String: Any]) -> String {
        let file = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Bash": return (input["description"] as? String) ?? "Running a command"
        case "Edit", "Write", "NotebookEdit": return file.map { "Editing \($0)" } ?? "Editing a file"
        case "Read": return file.map { "Reading \($0)" } ?? "Reading a file"
        case "Grep", "Glob": return "Searching the code"
        case "WebFetch", "WebSearch": return "Looking something up online"
        case "Agent", "Task": return "Running a helper agent"
        default:
            let short = tool.components(separatedBy: "__").last ?? tool
            return "Using \(short.replacingOccurrences(of: "_", with: " "))"
        }
    }


}
