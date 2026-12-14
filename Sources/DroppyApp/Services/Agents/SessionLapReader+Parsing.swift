import Foundation

extension SessionLapReader {
    enum LogKind: Sendable {
        case claude, codex
    }

    struct PendingCommand: Equatable, Sendable {
        let command: String
        let date: Date
    }

    /// Everything expensive to derive from one log file, before a particular
    /// statistics window is applied. Events carry the whole session so changing
    /// `since` only filters and rebuilds a lap; it never reparses the file.
    struct ParsedLog: Sendable {
        let id: String
        let kind: AgentKind
        let repo: String?
        let title: String?
        let events: [LogEvent]
        let pendingCommands: [String: PendingCommand]

        func lap(since: Date, recordsSteps: Bool = true) -> Lap? {
            // Commands still running (or cut off) count without a result.
            var allEvents = events
            for call in pendingCommands.values {
                allEvents.append(LogEvent(kind: .ran(call.command, exitCode: nil, output: nil), date: call.date))
            }
            let window = allEvents.filter { $0.date >= since }
            guard let repo, window.contains(where: { event in
                if case .agent = event.kind { return false } else { return true }
            }) else { return nil }
            return LapBuilder.lap(id: id, kind: kind, repo: repo, title: title, events: window, source: .log, recordsSteps: recordsSteps)
        }
    }

    struct ClaudeParserState: Sendable {
        var events: [LogEvent] = []
        var title: String?
        var cwd: String?
        var sessionID: String
        var pending: [String: PendingCommand] = [:]

        init(file: URL) { sessionID = file.deletingPathExtension().lastPathComponent }

        mutating func consume(_ line: Data) {
            guard line.count < 2_000_000, let object = SessionLapReader.object(line) else { return }
            let type = object["type"] as? String
            if type == "custom-title", title == nil, let text = object["customTitle"] as? String { title = SessionLapReader.title(text) }
            guard type == "user" || type == "assistant", let date = SessionLapReader.date(object["timestamp"]) else { return }
            if cwd == nil { cwd = object["cwd"] as? String }
            if let id = object["sessionId"] as? String { sessionID = id }
            let sidechain = object["isSidechain"] as? Bool ?? false
            let content = (object["message"] as? [String: Any])?["content"]
            if type == "user" {
                if let text = content as? String {
                    if !sidechain, let prompt = SessionLapReader.userText(text) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
                } else if let blocks = content as? [[String: Any]] {
                    for block in blocks {
                        switch block["type"] as? String {
                        case "text":
                            if !sidechain, let prompt = (block["text"] as? String).flatMap(SessionLapReader.userText) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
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
                        if let id = block["id"] as? String, let command = input["command"] as? String { pending[id] = PendingCommand(command: command, date: date) }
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

        var parsed: ParsedLog {
            let firstPrompt = events.compactMap(\.promptText).first
            return ParsedLog(id: "claude-\(sessionID.lowercased())", kind: .claude, repo: cwd,
                             title: title ?? firstPrompt.map(SessionLapReader.title), events: events, pendingCommands: pending)
        }
    }

    struct CodexParserState: Sendable {
        var events: [LogEvent] = []
        var cwd: String?
        var sessionID: String?
        let fallbackID: String

        init(file: URL) { fallbackID = file.deletingPathExtension().lastPathComponent }

        mutating func consume(_ line: Data) {
            let marker = Data("item_completed".utf8)
            let meta = Data("session_meta".utf8)
            guard line.count < 2_000_000, line.range(of: marker) != nil || line.range(of: meta) != nil,
                  let object = SessionLapReader.object(line) else { return }
            let payload = object["payload"] as? [String: Any] ?? [:]
            if object["type"] as? String == "session_meta" {
                sessionID = payload["id"] as? String ?? payload["session_id"] as? String
                cwd = payload["cwd"] as? String
                return
            }
            guard payload["type"] as? String == "item_completed", let item = payload["item"] as? [String: Any],
                  let date = SessionLapReader.date(object["timestamp"]) else { return }
            switch item["type"] as? String {
            case "UserMessage":
                let text = (item["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
                if let prompt = SessionLapReader.userText(text) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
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

        var parsed: ParsedLog {
            let firstPrompt = events.compactMap(\.promptText).first
            return ParsedLog(id: "codex-\((sessionID ?? fallbackID).lowercased())", kind: .codex,
                             repo: cwd?.replacingOccurrences(of: "file://", with: ""),
                             title: firstPrompt.map(SessionLapReader.title), events: events, pendingCommands: [:])
        }
    }

    enum ParserState: Sendable {
        case claude(ClaudeParserState)
        case codex(CodexParserState)

        static func initial(for kind: LogKind, file: URL) -> ParserState {
            switch kind {
            case .claude: .claude(ClaudeParserState(file: file))
            case .codex: .codex(CodexParserState(file: file))
            }
        }

        var parsed: ParsedLog {
            switch self {
            case .claude(let state): state.parsed
            case .codex(let state): state.parsed
            }
        }

        var eventCount: Int {
            switch self {
            case .claude(let state): state.events.count + state.pending.count
            case .codex(let state): state.events.count
            }
        }
    }

}
