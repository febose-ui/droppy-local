import Darwin
import Foundation
import SQLite3

/// Runs one read-only query directly through system `libsqlite3` (never
/// spawning a subprocess) and returns rows matching `sqlite3 -json` types.
/// Never writes: `SQLITE_OPEN_READONLY`, falling back to `immutable=1` if a
/// WAL database sits in a read-only folder without `-shm`.
enum SQLiteJSON {
    private static let queryTimeoutNanos: UInt64 = 4_000_000_000

    static func rows(_ database: URL, _ query: String) -> [[String: Any]] {
        queryRows(database, query).rows ?? []
    }

    /// Returns `(rows, timedOut)`. `rows == nil` signals a real SQLite open,
    /// prepare, or execution error (distinct from zero matching rows).
    static func queryRows(_ database: URL, _ query: String) -> (rows: [[String: Any]]?, timedOut: Bool) {
        let escaped = uriEscapedPath(database.path)
        let primary = run(uri: "file:\(escaped)?mode=ro", query: query)
        if primary.rows != nil || primary.timedOut { return primary }
        // Only fall back to immutable=1 when the plain read-only open/read
        // failed (e.g. a WAL database without -shm in an unwritable directory).
        return run(uri: "file:\(escaped)?mode=ro&immutable=1", query: query)
    }

    static func uriEscapedPath(_ path: String) -> String {
        // Collapse repeated leading slashes so `file://foo/bar` is never
        // misinterpreted by SQLite's URI parser as an authority/hostname.
        var normalized = path
        while normalized.hasPrefix("//") {
            normalized.removeFirst()
        }
        var out = ""
        out.reserveCapacity(normalized.utf8.count)
        for ch in normalized {
            switch ch {
            case "%": out.append("%25")
            case "?": out.append("%3F")
            case "#": out.append("%23")
            default: out.append(ch)
            }
        }
        return out
    }

    private static func run(uri: String, query: String) -> (rows: [[String: Any]]?, timedOut: Bool) {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let db = handle else {
            if let handle { sqlite3_close(handle) }
            return (nil, false)
        }
        sqlite3_busy_timeout(db, 1000)
        var deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &+ queryTimeoutNanos
        return withUnsafeMutablePointer(to: &deadline) { deadlinePtr in
            sqlite3_progress_handler(db, 10_000, { ctx in
                guard let ctx else { return 0 }
                let limit = ctx.assumingMemoryBound(to: UInt64.self).pointee
                return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= limit ? 1 : 0
            }, deadlinePtr)
            defer {
                sqlite3_progress_handler(db, 0, nil, nil)
                sqlite3_close(db)
            }

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
                if let statement { sqlite3_finalize(statement) }
                let code = sqlite3_errcode(db)
                return (nil, code == SQLITE_INTERRUPT)
            }
            defer { sqlite3_finalize(stmt) }

            let columnCount = Int(sqlite3_column_count(stmt))
            var columnNames: [String] = []
            columnNames.reserveCapacity(columnCount)
            for col in 0..<columnCount {
                if let cName = sqlite3_column_name(stmt, Int32(col)) {
                    columnNames.append(String(cString: cName))
                } else {
                    columnNames.append("col\(col)")
                }
            }

            var result: [[String: Any]] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    var row: [String: Any] = [:]
                    row.reserveCapacity(columnCount)
                    for col in 0..<columnCount {
                        let idx = Int32(col)
                        switch sqlite3_column_type(stmt, idx) {
                        case SQLITE_INTEGER:
                            row[columnNames[col]] = NSNumber(value: sqlite3_column_int64(stmt, idx))
                        case SQLITE_FLOAT:
                            row[columnNames[col]] = NSNumber(value: sqlite3_column_double(stmt, idx))
                        case SQLITE_TEXT:
                            if let ptr = sqlite3_column_text(stmt, idx) {
                                let length = Int(sqlite3_column_bytes(stmt, idx))
                                let buffer = UnsafeBufferPointer(start: ptr, count: max(0, length))
                                row[columnNames[col]] = String(decoding: buffer, as: UTF8.self)
                            } else {
                                row[columnNames[col]] = ""
                            }
                        case SQLITE_BLOB:
                            if let ptr = sqlite3_column_blob(stmt, idx) {
                                let length = Int(sqlite3_column_bytes(stmt, idx))
                                row[columnNames[col]] = Data(bytes: ptr, count: max(0, length))
                            } else {
                                row[columnNames[col]] = Data()
                            }
                        default:
                            row[columnNames[col]] = NSNull()
                        }
                    }
                    result.append(row)
                } else if rc == SQLITE_DONE {
                    return (result, false)
                } else {
                    return (nil, rc == SQLITE_INTERRUPT)
                }
            }
        }
    }

    /// The newest of a database's own modification time and its WAL's, so a
    /// cache notices committed writes that haven't been checkpointed yet.
    static func stamp(_ database: URL) -> Date? {
        let main = (try? database.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let wal = (try? URL(fileURLWithPath: database.path + "-wal").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let main else { return nil }
        return max(main, wal ?? main)
    }
}

/// OpenCode (`~/.local/share/opencode/opencode.db`): a top-level session is
/// working while its newest assistant message has no completion time, and
/// done for a while after its last update. Read-only; OpenCode's own format,
/// so an OpenCode update can change it.
enum OpenCodeReader {
    static func database(home: URL) -> URL { home.appendingPathComponent(".local/share/opencode/opencode.db") }
    /// A turn left open longer than this is a crashed run, not a working one.
    static let staleAfter: TimeInterval = 10 * 60

    static func query(since: Date) -> String {
        let ms = Int64(since.timeIntervalSince1970 * 1000)
        return """
        SELECT s.id AS id, s.title AS title, s.directory AS directory, s.time_created AS created, s.time_updated AS updated, \
        (SELECT json_extract(m.data, '$.role') = 'assistant' AND json_extract(m.data, '$.time.completed') IS NULL \
         FROM message m WHERE m.session_id = s.id ORDER BY m.time_created DESC LIMIT 1) AS open, \
        (SELECT json_extract(m.data, '$.error') IS NOT NULL \
         FROM message m WHERE m.session_id = s.id AND json_extract(m.data, '$.role') = 'assistant' ORDER BY m.time_created DESC LIMIT 1) AS failed, \
        (SELECT json_extract(p.data, '$.tool') FROM part p WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'tool' \
         ORDER BY p.time_created DESC LIMIT 1) AS tool, \
        (SELECT json_extract(p.data, '$.state.status') FROM part p WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'tool' \
         ORDER BY p.time_created DESC LIMIT 1) AS toolStatus, \
        (SELECT coalesce(json_extract(p.data, '$.state.input.filePath'), json_extract(p.data, '$.state.input.path')) FROM part p \
         WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'tool' ORDER BY p.time_created DESC LIMIT 1) AS file, \
        (SELECT substr(json_extract(p.data, '$.text'), 1, 400) FROM part p JOIN message m ON m.id = p.message_id \
         WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'text' AND json_extract(m.data, '$.role') = 'assistant' \
         ORDER BY p.time_created DESC LIMIT 1) AS reply \
        FROM session s WHERE s.parent_id IS NULL AND s.time_archived IS NULL AND s.time_updated >= \(ms) \
        ORDER BY s.time_updated DESC LIMIT 20;
        """
    }

    static func sessions(rows: [[String: Any]], now: Date, doneFor: TimeInterval) -> [AgentSession] {
        rows.compactMap { row in
            guard let id = row["id"] as? String, let updatedMS = number(row["updated"]) else { return nil }
            let updated = Date(timeIntervalSince1970: updatedMS / 1000)
            let created = number(row["created"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? updated
            let isWorking = number(row["open"]) == 1 && now.timeIntervalSince(updated) < staleAfter
            if !isWorking, now.timeIntervalSince(updated) >= doneFor { return nil }
            let directory = row["directory"] as? String
            let project = directory.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "OpenCode"
            let title = (row["title"] as? String).flatMap(AgentActivityReader.cleanPrompt)
            let reply = (row["reply"] as? String).flatMap { AgentActivityReader.cleanReply($0) }
            return AgentSession(
                id: "opencode-\(id)",
                tool: .opencode,
                project: project,
                task: title.flatMap { isPlaceholder($0) ? nil : $0 } ?? "Working in \(project)",
                activity: isWorking ? activity(tool: row["tool"] as? String, status: row["toolStatus"] as? String, file: row["file"] as? String) : nil,
                isWorking: isWorking,
                startedAt: created,
                statusSince: updated,
                nativeSessionID: id,
                failed: !isWorking && number(row["failed"]) == 1,
                repoPath: directory,
                lastReply: reply
            )
        }
    }

    /// "Running a command", "Editing checkout.ts", "Reading api.ts", "Searching".
    static func activity(tool: String?, status: String?, file: String?) -> String {
        guard status == "running" || status == "pending", let tool = tool?.lowercased() else { return "Thinking" }
        let name = file.map { URL(fileURLWithPath: $0).lastPathComponent }
        switch tool {
        case "bash": return "Running a command"
        case "edit", "write", "patch", "multiedit": return name.map { "Editing \($0)" } ?? "Editing"
        case "read": return name.map { "Reading \($0)" } ?? "Reading"
        case "grep", "glob", "list", "codesearch": return "Searching"
        case "webfetch", "websearch": return "Reading the web"
        case "todowrite", "todoread": return "Planning"
        case "task": return "Running a subagent"
        default: return "Using \(tool)"
        }
    }

    /// OpenCode names a fresh session "New session - 2026-11-11T…" until the model titles it.
    static func isPlaceholder(_ title: String) -> Bool {
        let lower = title.lowercased()
        return lower.hasPrefix("new session") || lower.hasPrefix("child session")
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }
}

/// Antigravity (`~/.gemini/antigravity/conversation_summaries.db`): one row per
/// conversation with a title, a run status and the workspace it works in.
/// Working while the status isn't idle or it says it isn't fully idle; done for
/// a while after its last change. Read-only; Antigravity's own format.
enum AntigravityReader {
    static func database(home: URL) -> URL { home.appendingPathComponent(".gemini/antigravity/conversation_summaries.db") }
    /// A conversation stuck "running" this long after its last change has stopped.
    static let staleAfter: TimeInterval = 15 * 60

    static func query(since: Date) -> String {
        """
        SELECT conversation_id AS id, title, preview, status, not_fully_idle AS busy, killed, \
        last_modified_time AS modified, last_user_input_time AS asked, workspace_uris AS workspaces \
        FROM conversation_summaries WHERE parent_conversation_id = '' AND last_modified_time >= '\(stamp(since))' \
        ORDER BY last_modified_time DESC LIMIT 20;
        """
    }

    static func sessions(rows: [[String: Any]], now: Date, doneFor: TimeInterval) -> [AgentSession] {
        rows.compactMap { row in
            guard let id = row["id"] as? String, let modified = date(row["modified"]) else { return nil }
            let status = (row["status"] as? String ?? "").uppercased()
            let killed = truthy(row["killed"])
            let busy = truthy(row["busy"]) || (!status.isEmpty && !status.hasSuffix("IDLE") && !status.contains("DONE") && !status.contains("ERROR"))
            let isWorking = busy && !killed && now.timeIntervalSince(modified) < staleAfter
            if !isWorking, now.timeIntervalSince(modified) >= doneFor { return nil }
            let path = workspace(row["workspaces"] as? String)
            // Throwaway workspaces (tests, one-off CLI runs) aren't anyone's work.
            if let path, path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/") || path.hasPrefix("/tmp/") { return nil }
            let project = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Antigravity"
            let title = (row["title"] as? String).flatMap(AgentActivityReader.cleanPrompt)
                ?? (row["preview"] as? String).flatMap(AgentActivityReader.cleanPrompt)
            return AgentSession(
                id: "antigravity-\(id)",
                tool: .antigravity,
                project: project,
                task: title ?? "Working in \(project)",
                activity: isWorking ? "Working" : nil,
                isWorking: isWorking,
                startedAt: date(row["asked"]) ?? modified,
                statusSince: isWorking ? (date(row["asked"]) ?? modified) : modified,
                nativeSessionID: id,
                failed: !isWorking && status.contains("ERROR"),
                stopped: killed,
                repoPath: path
            )
        }
    }

    /// The first `file://` workspace in its JSON list, as a path.
    static func workspace(_ raw: String?) -> String? {
        guard let data = raw?.data(using: .utf8),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [String],
              let first = list.first, let url = URL(string: first), url.isFileURL else { return nil }
        let path = url.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// "2026-11-10 12:19:26.450792+00:00", the format it stores (whole-second resolution).
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String, text.count >= 19,
              let parsed = FastISO8601.parse(text, allowSpaceSeparator: true) else { return nil }
        return Date(timeIntervalSince1970: floor(parsed.timeIntervalSince1970))
    }

    static func stamp(_ date: Date) -> String {
        FastISO8601.sqliteUTCString(from: date)
    }

    private static func truthy(_ value: Any?) -> Bool {
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? String { return value == "1" || value.lowercased() == "true" }
        return false
    }
}

/// What a T3 Code run is doing right now, from its newest turn item: T3 keeps
/// one normalized list for every provider, so Claude, Codex and OpenCode
/// threads read the same way. Commands are cut to their first words and
/// redacted; paths become file names.
struct T3Step: Equatable {
    let type: String
    let status: String
    let title: String
    let input: String?
    let file: String?
    let operation: String?
    let at: Date?

    init(type: String, status: String, title: String = "", input: String? = nil, file: String? = nil, operation: String? = nil, at: Date? = nil) {
        self.type = type; self.status = status; self.title = title
        self.input = input; self.file = file; self.operation = operation; self.at = at
    }

    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.init(object: object)
    }

    init?(object: [String: Any]) {
        guard let type = object["type"] as? String else { return nil }
        self.init(type: type, status: object["status"] as? String ?? "", title: object["title"] as? String ?? "",
                  input: object["input"] as? String, file: object["file"] as? String, operation: object["op"] as? String,
                  at: (object["at"] as? String).flatMap { FastISO8601.parse($0) })
    }

    /// Converts T3 turn items JSON (newest-first or oldest-first array of objects or JSON strings) into chronological ReplaySteps.
    static func replaySteps(from jsonArray: String?, fallbackDate: Date) -> [ReplayStep] {
        guard let jsonArray, let data = jsonArray.data(using: .utf8),
              let rawList = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        let parsed: [T3Step] = rawList.compactMap { entry in
            if let dict = entry as? [String: Any] { return T3Step(object: dict) }
            if let text = entry as? String { return T3Step(json: text) }
            return nil
        }
        // Query orders newest-first; reverse so steps are oldest -> newest, matching HookSession.steps.
        var result: [ReplayStep] = []
        for (index, step) in parsed.reversed().enumerated() {
            guard let (kind, text) = step.replayEntry else { continue }
            result.append(ReplayStep(id: index + 1, kind: kind, text: text, date: step.at ?? fallbackDate))
        }
        return result
    }

    var replayEntry: (ReplayStep.Kind, String)? {
        let running = status == "running"
        let failed = status == "failed" || status == "error"
        switch type {
        case "command_execution":
            let cmd = input.flatMap(Self.commandWords)
            if running { return (.ran, cmd.map { "Running \($0)" } ?? "Running a command") }
            if failed { return (.failed, cmd.map { "Failed: \($0)" } ?? "Command failed") }
            return (.ran, cmd.map { "Ran \($0)" } ?? "Ran a command")
        case "file_change":
            let name = file.map { URL(fileURLWithPath: $0).lastPathComponent }
            let verb = operation == "add" ? "Created" : operation == "delete" ? "Deleted" : "Edited"
            return (.edit, name.map { "\(verb) \($0)" } ?? "Edited files")
        case "dynamic_tool":
            let trimmed = title.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return (.other, "Used a tool") }
            let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
            let name = parts.count > 1 ? URL(fileURLWithPath: parts[1]).lastPathComponent : nil
            switch parts[0] {
            case "Read": return (.read, name.map { "Read \($0)" } ?? "Read a file")
            case "Edit", "Write", "MultiEdit": return (.edit, name.map { "Edited \($0)" } ?? "Edited a file")
            case "Grep", "Glob": return (.read, "Searched the code")
            case "WebFetch", "WebSearch": return (.other, "Searched the web")
            case "Task", "Agent": return (.other, "Ran a subagent")
            default: return (.other, Self.shortTitle(trimmed))
            }
        case "file_search": return (.read, "Searched files")
        case "web_search": return (.other, "Searched the web")
        case "subagent": return (.other, title.isEmpty ? "Ran a subagent" : "Subagent: \(Self.shortTitle(title))")
        case "compaction": return (.other, "Compacted context")
        default: return nil
        }
    }

    /// "Running swift test", "Editing NotesView.swift", "Thinking".
    var activity: String {
        let running = status == "running"
        switch type {
        case "command_execution" where running:
            return input.flatMap(Self.commandWords).map { "Running \($0)" } ?? "Running a command"
        case "file_change" where running:
            let name = file.map { URL(fileURLWithPath: $0).lastPathComponent }
            let verb = operation == "add" ? "Creating" : operation == "delete" ? "Deleting" : "Editing"
            return name.map { "\(verb) \($0)" } ?? "Editing files"
        case "dynamic_tool" where running:
            return Self.toolWords(title) ?? "Using a tool"
        case "file_search" where running: return "Searching"
        case "web_search" where running: return "Searching the web"
        case "subagent" where running: return title.isEmpty ? "Running a subagent" : "Subagent: \(Self.shortTitle(title))"
        case "assistant_message" where running: return "Writing a reply"
        case "compaction" where running: return "Compacting its context"
        default: return "Thinking"
        }
    }

    static func waitingText(_ kind: String) -> String {
        kind == "command" ? "needs your approval" : "has a question for you"
    }

    private static let shellSeparators = CharacterSet(charactersIn: "|;&\n")
    private static let shellQuotes = CharacterSet(charactersIn: "\"' ")
    private static let toolVerbs: [String: String] = [
        "Read": "Reading", "Edit": "Editing", "Write": "Writing", "MultiEdit": "Editing",
        "Grep": "Searching", "Glob": "Searching", "WebFetch": "Reading the web",
        "WebSearch": "Searching the web", "Task": "Running a subagent", "Agent": "Running a subagent",
        "TodoWrite": "Planning", "Skill": "Using a skill"
    ]
    private static let bareToolVerbs: Set<String> = [
        "Searching", "Reading the web", "Searching the web", "Running a subagent", "Planning", "Using a skill"
    ]

    /// `/bin/zsh -lc "swift test 2>&1 | tail"` reads as "swift test".
    static func commandWords(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let nsRange = NSRange(location: 0, length: (text as NSString).length)
        if let match = StaticRegexes.shellPrefix.firstMatch(in: text, range: nsRange),
           let range = Range(match.range, in: text) {
            text = String(text[range.upperBound...]).trimmingCharacters(in: shellQuotes)
        }
        // The first command of a chain, without leading `cd x &&` or env assignments.
        let first = text.components(separatedBy: shellSeparators)
            .lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("cd ") } ?? ""
        var head: String?
        var second: String?
        for tokenSub in first.split(separator: " ") {
            if head == nil {
                if tokenSub.contains("=") && !tokenSub.hasPrefix("-") { continue }
                head = String(tokenSub)
            } else {
                second = String(tokenSub)
                break
            }
        }
        guard let head else { return nil }
        let name = URL(fileURLWithPath: head).lastPathComponent
        guard !name.isEmpty else { return nil }
        var words = [name]
        if let next = second, next.count <= 16 {
            let nextRange = NSRange(location: 0, length: (next as NSString).length)
            if StaticRegexes.agentSubcommand.firstMatch(in: next, range: nextRange) != nil {
                words.append(next)
            }
        }
        return SecretRedactor.redact(words.joined(separator: " "))
    }

    /// Claude's tool titles through T3: "Read /x/y/notch.png" → "Reading notch.png".
    static func toolWords(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: " ", maxSplits: 1)
        guard let verb = toolVerbs[String(parts[0])] else { return shortTitle(trimmed) }
        if bareToolVerbs.contains(verb) { return verb }
        guard parts.count > 1 else { return verb }
        return "\(verb) \(URL(fileURLWithPath: String(parts[1])).lastPathComponent)"
    }

    /// Paths shortened to file names, cut to a row's length, secrets masked.
    static func shortTitle(_ title: String) -> String {
        let shortened: String
        if title.contains("/") {
            let nsRange = NSRange(location: 0, length: (title as NSString).length)
            shortened = StaticRegexes.trailingPathComponent.stringByReplacingMatches(in: title, range: nsRange, withTemplate: "$1")
        } else {
            shortened = title
        }
        return SecretRedactor.redact(String(shortened.prefix(60)))
    }
}
