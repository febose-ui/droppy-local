import Foundation

/// Runs one read-only query through the system `sqlite3` and returns its JSON
/// rows. Never writes: `-readonly`, and if that can't open the file (no `-shm`
/// beside a WAL database, say), `immutable=1`, which reads the main file only.
enum SQLiteJSON {
    static func rows(_ database: URL, _ query: String) -> [[String: Any]] {
        if let rows = run(["-readonly", "-cmd", ".timeout 1000", "-json", database.path, query]) { return rows }
        let uri = "file:\(database.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? database.path)?immutable=1"
        return run(["-cmd", ".timeout 1000", "-json", uri, query]) ?? []
    }

    private static func run(_ arguments: [String]) -> [[String: Any]]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // A healthy read takes milliseconds; never wait on a stuck one.
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationStatus == 0 else { return nil }
        // No matching rows prints nothing at all.
        if data.isEmpty { return [] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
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
         WHERE p.session_id = s.id AND json_extract(p.data, '$.type') = 'tool' ORDER BY p.time_created DESC LIMIT 1) AS file \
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
                repoPath: directory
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

    /// "2026-11-10 12:19:26.450792+00:00", the format it stores.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String, text.count >= 19 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        guard var date = formatter.date(from: String(text.prefix(19))) else { return nil }
        // Fractional seconds, then the offset (+00:00 in practice).
        if let offset = text.range(of: #"[+-]\d{2}:\d{2}$"#, options: .regularExpression) {
            let sign: Double = text[offset].hasPrefix("-") ? -1 : 1
            let parts = text[offset].dropFirst().split(separator: ":").compactMap { Double($0) }
            if parts.count == 2 { date.addTimeInterval(-sign * (parts[0] * 3600 + parts[1] * 60)) }
        }
        return date
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func truthy(_ value: Any?) -> Bool {
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? String { return value == "1" || value.lowercased() == "true" }
        return false
    }
}
