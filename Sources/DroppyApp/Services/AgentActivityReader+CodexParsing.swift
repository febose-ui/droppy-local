import Foundation

extension AgentActivityReader {
    // MARK: Codex

    func codexSessions(now: Date) -> [AgentSession] {
        let calendar = Calendar.current
        let days = [now, calendar.date(byAdding: .day, value: -1, to: now) ?? now].map { calendar.dateComponents([.year, .month, .day], from: $0) }
        let folders = days.map { parts in
            home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
        }

        let keySet: Set<URLResourceKey> = [.contentModificationDateKey]
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        return folders.flatMap { folder -> [AgentSession] in
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
            return files.compactMap { file -> AgentSession? in
                guard file.pathExtension == "jsonl",
                      let modified = try? file.resourceValues(forKeys: keySet).contentModificationDate,
                      now.timeIntervalSince(modified) < Self.codexQuietLimit else { return nil }

                // Parse header metadata inside the cached digest builder so an
                // unchanged rollout never re-reads 1 MB from disk on every poll.
                let digest = self.digest(of: file, knownModified: modified) { tail in
                    var parsed = Self.readCodexTail(tail)
                    if parsed.project == nil || parsed.startedAt == nil || parsed.cwd == nil {
                        self.fillCodexHeader(of: file, into: &parsed)
                    }
                    return parsed
                }
                let project = digest.project ?? "Codex"
                let startedAt = digest.startedAt ?? modified

                return AgentSession(
                    id: "codex-\(file.deletingPathExtension().lastPathComponent)",
                    tool: .codex,
                    project: project,
                    task: digest.task ?? "Working in \(project)",
                    activity: digest.isWorking ? digest.activity : nil,
                    isWorking: digest.isWorking,
                    startedAt: startedAt,
                    statusSince: digest.statusSince ?? modified,
                    nativeSessionID: UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.suffix(36)))?.uuidString.lowercased(),
                    repoPath: digest.cwd,
                    recentSteps: digest.recentSteps,
                    lastReply: digest.lastReply
                )
            }
        }
    }

    private static func readCodexTail(_ tail: TailBuffer) -> Digest {
        var digest = Digest()
        var foundStatus = false
        var collected: [(ReplayStep.Kind, String, Date?)] = []
        let stepLimit = 6
        tail.forEachLineReversed { slice in
            if foundStatus, digest.task != nil, digest.activity != nil, digest.lastReply != nil, collected.count >= stepLimit { return false }
            guard let object = json(slice), let payload = object["payload"] as? [String: Any] else { return true }
            let timestamp = date(object["timestamp"])
            switch (object["type"] as? String, payload["type"] as? String) {
            case ("event_msg", "task_started"?) where !foundStatus:
                foundStatus = true
                digest.isWorking = true
                digest.statusSince = timestamp
            case ("event_msg", "task_complete"?) where !foundStatus, ("event_msg", "turn_aborted"?) where !foundStatus:
                foundStatus = true
                digest.statusSince = timestamp
            case ("event_msg", "agent_message"?):
                if digest.lastReply == nil, let message = (payload["message"] as? String).flatMap({ cleanReply($0) }) {
                    digest.lastReply = message
                }
            case ("response_item", "message"?) where payload["role"] as? String == "user":
                let content = payload["content"] as? [[String: Any]] ?? []
                if let prompt = content.compactMap({ $0["text"] as? String }).compactMap(cleanPrompt).last {
                    if digest.task == nil { digest.task = prompt }
                    if collected.count < stepLimit {
                        collected.append((.prompt, "You asked: \(SecretRedactor.redact(String(prompt.prefix(120))))", timestamp))
                    }
                }
            case ("response_item", "message"?) where payload["role"] as? String == "assistant":
                if digest.lastReply == nil {
                    let content = payload["content"] as? [[String: Any]] ?? []
                    let text = content.compactMap { $0["text"] as? String }.joined(separator: " ")
                    digest.lastReply = cleanReply(text)
                }
            case ("response_item", "custom_tool_call"?), ("response_item", "function_call"?):
                let name = payload["name"] as? String ?? ""
                let args = codexArguments(payload)
                if digest.activity == nil {
                    digest.activity = describeCodex(tool: name, args: args)
                }
                if collected.count < stepLimit, let step = codexStep(tool: name, args: args) {
                    collected.append((step.0, step.1, timestamp))
                }
            default:
                break
            }
            return true
        }
        digest.recentSteps = Self.finalizeSteps(collected)
        return digest
    }

    private static func codexArguments(_ payload: [String: Any]) -> [String: Any] {
        if let dict = payload["arguments"] as? [String: Any] { return dict }
        if let raw = (payload["arguments"] as? String) ?? (payload["input"] as? String),
           let data = raw.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return dict
        }
        return [:]
    }

    private static func codexStep(tool: String, args: [String: Any]) -> (ReplayStep.Kind, String)? {
        if tool.contains("patch") || tool.contains("edit") {
            return (.edit, "Edited files")
        }
        if tool.contains("exec") || tool.contains("shell") {
            let cmd = ((args["cmd"] as? String) ?? (args["command"] as? String)).flatMap(T3Step.commandWords)
            return (.ran, cmd.map { "Ran \($0)" } ?? "Ran a command")
        }
        if tool.isEmpty { return nil }
        return (.other, "Used \(tool.replacingOccurrences(of: "_", with: " "))")
    }

    private static func describeCodex(tool: String, args: [String: Any] = [:]) -> String {
        if tool.contains("patch") || tool.contains("edit") { return "Editing files" }
        if tool.contains("exec") || tool.contains("shell") {
            let cmd = ((args["cmd"] as? String) ?? (args["command"] as? String)).flatMap(T3Step.commandWords)
            return cmd.map { "Running \($0)" } ?? "Running a command"
        }
        return tool.isEmpty ? "Working" : "Using \(tool.replacingOccurrences(of: "_", with: " "))"
    }

    /// The first line says where it runs and when it began. It carries the
    /// tool's whole instructions, so it can be long.
    private func fillCodexHeader(of file: URL, into digest: inout Digest) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1_000_000),
              let first = head.split(separator: UInt8(ascii: "\n"), maxSplits: 1, omittingEmptySubsequences: true).first,
              let object = try? JSONSerialization.jsonObject(with: Data(first)) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }
        if let cwd = payload["cwd"] as? String { digest.project = Self.projectName(cwd); digest.cwd = cwd }
        digest.startedAt = Self.date(payload["timestamp"]) ?? Self.date(object["timestamp"])
    }


}
