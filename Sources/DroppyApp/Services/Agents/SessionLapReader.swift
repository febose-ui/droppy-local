import Foundation

/// One thing that happened in an agent session, read from its own log.
struct LogEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Something you typed. The first one starts the lap; later ones are step-ins.
        case prompt(String)
        case ran(String, exitCode: Int?, output: String?)
        case edit([String])
        case read(String)
        /// The agent was busy (a message, a search, any other tool).
        case agent
    }

    let kind: Kind
    let date: Date
}

/// Turns a session's events into a lap. Pure, so it can be tested and reused
/// for trimming and splitting.
enum LapBuilder {
    /// Gaps longer than this between agent events don't count as agent time.
    static let longestWorkingGap: TimeInterval = 300

    static func lap(id: String, kind: AgentKind, repo: String, title: String?, events: [LogEvent], source: Lap.Source) -> Lap? {
        let events = events.sorted { $0.date < $1.date }
        guard let first = events.first, let last = events.last else { return nil }
        var agentSeconds: Double = 0
        var stepIns = 0
        var prompts = 0
        var files = Set<String>()
        var sinceCommit = Set<String>()
        var commits: [String] = []
        var steps: [Lap.Step] = []
        var edited: [String: Date] = [:]

        for (index, event) in events.enumerated() {
            if index > 0, !event.isPrompt {
                agentSeconds += min(event.date.timeIntervalSince(events[index - 1].date), longestWorkingGap)
            }
            switch event.kind {
            case .prompt(let text):
                prompts += 1
                let clean = SecretRedactor.redact(text)
                if prompts > 1 {
                    stepIns += 1
                    steps.append(.init(kind: .steered, text: "You: \(clean)", date: event.date))
                } else {
                    steps.append(.init(kind: .prompt, text: "You asked: \(clean)", date: event.date))
                }
            case .ran(let command, let exitCode, let output):
                let shown = SecretRedactor.redact(Self.firstLine(command))
                let failed = (exitCode ?? 0) != 0
                if !failed, Self.isCommit(command) {
                    commits.append(output.flatMap(Self.commitHash) ?? "")
                    let count = sinceCommit.count
                    steps.append(.init(kind: .committed, text: count > 0 ? "Committed \u{00B7} \(count) file\(count == 1 ? "" : "s")" : "Committed", date: event.date))
                    sinceCommit.removeAll()
                } else {
                    steps.append(.init(kind: failed ? .failed : .ran, text: failed ? "Failed: \(shown)" : "Ran \(shown)", date: event.date, exitCode: exitCode))
                }
            case .edit(let paths):
                for path in paths { edited[path] = event.date }
                files.formUnion(paths)
                sinceCommit.formUnion(paths)
                let names = paths.map { ($0 as NSString).lastPathComponent }
                steps.append(.init(kind: .edit, text: "Edited \(names.isEmpty ? "files" : names.prefix(3).joined(separator: ", "))", date: event.date))
            case .read(let path):
                steps.append(.init(kind: .read, text: "Read \((path as NSString).lastPathComponent)", date: event.date))
            case .agent:
                break
            }
        }

        return Lap(
            id: id, kind: kind, repoPath: repo,
            task: title.map(SecretRedactor.redact),
            startedAt: first.date, endedAt: last.date,
            agentSeconds: agentSeconds,
            // Logs don't say how long you spent reading or deciding: missing, not guessed.
            handsOnSeconds: nil,
            stepIns: stepIns, commits: commits, filesModified: files.count,
            steps: Array(steps.suffix(HookSession.maxSteps)),
            source: source,
            editedPaths: edited
        )
    }

    static func isCommit(_ command: String) -> Bool {
        command.range(of: #"(^|[;&|\s])git(\s+-C\s+\S+)?\s+commit\b"#, options: .regularExpression) != nil
    }

    /// "[main 1a2b3c4] Fix checkout" → "1a2b3c4".
    static func commitHash(_ output: String) -> String? {
        guard let range = output.range(of: #"\[[^\]\s]+(?: \([^)]*\))? ([0-9a-f]{7,40})\]"#, options: .regularExpression) else { return nil }
        let match = String(output[range])
        return match.split(separator: " ").last.map { String($0.dropLast()) }
    }

    static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > 160 ? String(line.prefix(160)) + "\u{2026}" : line
    }
}

private extension LogEvent {
    var isPrompt: Bool { if case .prompt = kind { return true } else { return false } }
}

/// Reads Claude Code and Codex session logs into laps, read-only. Every
/// session becomes a lap with nothing to start: the logs are already there.
actor SessionLapReader {
    static let shared = SessionLapReader()

    private let home: URL
    private var cache: [String: (modified: Date, lap: Lap?)] = [:]

    init(home: URL = AppRuntime.home) { self.home = home }

    /// Sessions active at or after `since`, cut to that window, outside hidden folders.
    func laps(since: Date, now: Date = Date(), hidden: [String] = []) -> [Lap] {
        guard !AppRuntime.isIsolated || home != AppRuntime.home else { return [] }
        var result: [Lap] = []
        for file in claudeFiles(since: since) {
            if let lap = cached(file, since: since, parse: { Self.claudeLap($0, since: since) }) { result.append(lap) }
        }
        for file in codexFiles(since: since, now: now) {
            if let lap = cached(file, since: since, parse: { Self.codexLap($0, since: since) }) { result.append(lap) }
        }
        return result.filter { lap in !LapPrivacy.isHidden(lap.repoPath, hidden: hidden) }
    }

    private func cached(_ file: URL, since: Date, parse: (URL) -> Lap?) -> Lap? {
        guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        let key = "\(file.path)|\(Int(since.timeIntervalSince1970))"
        if let hit = cache[key], hit.modified == modified { return hit.lap }
        let lap = parse(file)
        cache[key] = (modified, lap)
        return lap
    }

    private func recent(_ folder: URL, since: Date) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { url in
            url.pathExtension == "jsonl"
                && ((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) >= since
        }
    }

    private func claudeFiles(since: Date) -> [URL] {
        ClaudeRoots.all(home: home).flatMap { root -> [URL] in
            let folders = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("projects"), includingPropertiesForKeys: nil)) ?? []
            return folders.flatMap { recent($0, since: since) }
        }
    }

    private func codexFiles(since: Date, now: Date) -> [URL] {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: since.addingTimeInterval(-86_400))
        var files: [URL] = []
        while day <= now {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let folder = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
            files += recent(folder, since: since)
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? now.addingTimeInterval(1)
        }
        return files
    }

    // MARK: Parsing

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return iso.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    private static func lines(_ file: URL) -> [Data] {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return [] }
        return data.split(separator: 10, omittingEmptySubsequences: true).map { Data($0) }
    }

    private static func object(_ line: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    /// A prompt worth showing: not a tool echo, an injected instruction file or empty.
    static func userText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("# AGENTS.md instructions") || trimmed.hasPrefix("<environment_context") || trimmed.hasPrefix("Caveat:") { return nil }
        return AgentActivityReader.cleanPrompt(trimmed).map { String($0.prefix(400)) }
    }

    /// "# Task: Fix checkout" → "Fix checkout".
    static func title(_ raw: String) -> String {
        var text = raw.split(separator: "\n").first.map(String.init) ?? raw
        while text.hasPrefix("#") { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix("task:") { text = String(text.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
        return String(text.prefix(90))
    }

    static func claudeLap(_ file: URL, since: Date) -> Lap? {
        var events: [LogEvent] = []
        var title: String?
        var cwd: String?
        var sessionID = file.deletingPathExtension().lastPathComponent
        var pending: [String: (command: String, date: Date)] = [:]

        for line in lines(file) {
            guard line.count < 2_000_000, let object = object(line) else { continue }
            let type = object["type"] as? String
            if type == "custom-title", title == nil, let text = object["customTitle"] as? String { title = Self.title(text) }
            guard type == "user" || type == "assistant", let date = date(object["timestamp"]) else { continue }
            if cwd == nil { cwd = object["cwd"] as? String }
            if let id = object["sessionId"] as? String { sessionID = id }
            let sidechain = object["isSidechain"] as? Bool ?? false
            let content = (object["message"] as? [String: Any])?["content"]
            if type == "user" {
                if let text = content as? String {
                    if !sidechain, let prompt = userText(text) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
                } else if let blocks = content as? [[String: Any]] {
                    for block in blocks {
                        switch block["type"] as? String {
                        case "text":
                            if !sidechain, let prompt = (block["text"] as? String).flatMap(userText) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
                        case "tool_result":
                            guard let id = block["tool_use_id"] as? String, let call = pending.removeValue(forKey: id) else { continue }
                            let failed = block["is_error"] as? Bool ?? false
                            let output = (block["content"] as? String) ?? ((block["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n"))
                            events.append(LogEvent(kind: .ran(call.command, exitCode: failed ? 1 : 0, output: output.map { String($0.prefix(2000)) }), date: date))
                        default: break
                        }
                    }
                }
            } else if let blocks = content as? [[String: Any]] {
                for block in blocks {
                    guard block["type"] as? String == "tool_use" else {
                        if block["type"] as? String == "text" { events.append(LogEvent(kind: .agent, date: date)) }
                        continue
                    }
                    let name = block["name"] as? String ?? ""
                    let input = block["input"] as? [String: Any] ?? [:]
                    switch name {
                    case "Bash":
                        if let id = block["id"] as? String, let command = input["command"] as? String { pending[id] = (command, date) }
                        events.append(LogEvent(kind: .agent, date: date))
                    case "Edit", "Write", "MultiEdit", "NotebookEdit":
                        let path = (input["file_path"] as? String) ?? (input["notebook_path"] as? String)
                        events.append(LogEvent(kind: .edit(path.map { [$0] } ?? []), date: date))
                    case "Read":
                        if let path = input["file_path"] as? String { events.append(LogEvent(kind: .read(path), date: date)) }
                    default:
                        events.append(LogEvent(kind: .agent, date: date))
                    }
                }
            }
        }
        // Commands still running (or cut off) count without a result.
        for call in pending.values { events.append(LogEvent(kind: .ran(call.command, exitCode: nil, output: nil), date: call.date)) }
        let window = events.filter { $0.date >= since }
        guard let cwd, window.contains(where: { if case .agent = $0.kind { return false } else { return true } }) else { return nil }
        let firstPrompt = events.compactMap { event -> String? in if case .prompt(let text) = event.kind { return text } else { return nil } }.first
        return LapBuilder.lap(id: "claude-\(sessionID.lowercased())", kind: .claude, repo: cwd,
                              title: title ?? firstPrompt.map(Self.title), events: window, source: .log)
    }

    static func codexLap(_ file: URL, since: Date) -> Lap? {
        var events: [LogEvent] = []
        var cwd: String?
        var sessionID: String?
        let marker = Data("item_completed".utf8)
        let meta = Data("session_meta".utf8)

        for line in lines(file) {
            guard line.count < 2_000_000, line.range(of: marker) != nil || line.range(of: meta) != nil, let object = object(line) else { continue }
            let payload = object["payload"] as? [String: Any] ?? [:]
            if object["type"] as? String == "session_meta" {
                sessionID = payload["id"] as? String ?? payload["session_id"] as? String
                cwd = payload["cwd"] as? String
                continue
            }
            guard payload["type"] as? String == "item_completed", let item = payload["item"] as? [String: Any],
                  let date = date(object["timestamp"]) else { continue }
            switch item["type"] as? String {
            case "UserMessage":
                let text = (item["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
                if let prompt = userText(text) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
            case "CommandExecution":
                let parts = item["command"] as? [String] ?? []
                let command = parts.count >= 3 && parts[1] == "-lc" ? parts[2] : parts.joined(separator: " ")
                let exit = (item["exit_code"] as? Int) ?? (item["exit_code"] as? NSNumber)?.intValue
                events.append(LogEvent(kind: .ran(command, exitCode: exit, output: (item["aggregated_output"] as? String).map { String($0.prefix(2000)) }), date: date))
            case "FileChange":
                let paths = (item["changes"] as? [String: Any]).map { Array($0.keys).sorted() } ?? []
                events.append(LogEvent(kind: .edit(paths), date: date))
            case "AgentMessage", "McpToolCall", "Extension":
                events.append(LogEvent(kind: .agent, date: date))
            default:
                break
            }
        }
        let window = events.filter { $0.date >= since }
        guard let cwd, window.contains(where: { if case .agent = $0.kind { return false } else { return true } }) else { return nil }
        let firstPrompt = events.compactMap { event -> String? in if case .prompt(let text) = event.kind { return text } else { return nil } }.first
        let id = sessionID ?? file.deletingPathExtension().lastPathComponent
        return LapBuilder.lap(id: "codex-\(id.lowercased())", kind: .codex, repo: cwd.replacingOccurrences(of: "file://", with: ""),
                              title: firstPrompt.map(Self.title), events: window, source: .log)
    }
}

/// Folders whose work is never tracked: no laps, no rows, no overlaps.
enum LapPrivacy {
    static let key = "privacy.hiddenFolders.v1"

    static func hiddenFolders(in defaults: UserDefaults = .droppy) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    static func setHiddenFolders(_ folders: [String], in defaults: UserDefaults = .droppy) {
        defaults.set(Array(Set(folders)).sorted(), forKey: key)
    }

    static func isHidden(_ path: String, hidden: [String]) -> Bool {
        let standard = (path as NSString).standardizingPath
        return hidden.contains { folder in
            let base = (folder as NSString).standardizingPath
            return standard == base || standard.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }
    }
}

/// Claude Code's config folders: `~/.claude`, plus the separate ones T3 Code
/// gives the sessions it runs (`~/.claude-t3/<profile>`).
enum ClaudeRoots {
    static func all(home: URL) -> [URL] {
        var roots = [home.appendingPathComponent(".claude")]
        let t3 = home.appendingPathComponent(".claude-t3")
        let profiles = (try? FileManager.default.contentsOfDirectory(at: t3, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        roots += profiles.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("projects").path) }
            .sorted { $0.path < $1.path }
        return roots
    }
}
