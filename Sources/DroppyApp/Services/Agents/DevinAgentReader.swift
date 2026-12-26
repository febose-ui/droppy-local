import Foundation

/// Devin (`~/.local/share/devin/cli/`): the CLI keeps its sessions in
/// `sessions.db` — one row per session with the project directory, title,
/// model and activity timestamps — and drops a `<id>.lock` holding the owning
/// process's pid in `session_locks/` while a session is open.
///
/// A session counts while its lock's pid is alive (the same convention the
/// Claude Code reader uses). It is *working* while `live_row_times` holds a
/// row for it — the CLI writes one for every in-flight tool call, text reply
/// and thought, and removes it when that work lands — and idle, not gone,
/// for a while afterwards: an interactive CLI stays resident waiting for the
/// next prompt, so a live process alone is not "working".
///
/// Read-only: the database is opened through `SQLiteJSON` (`-readonly`,
/// WAL-safe) and lock files are only read. Devin's own format, so a CLI
/// update can change it.
enum DevinAgentReader {
    static func database(home: URL) -> URL {
        home.appendingPathComponent(".local/share/devin/cli/sessions.db")
    }

    static func locksDirectory(home: URL) -> URL {
        home.appendingPathComponent(".local/share/devin/cli/session_locks")
    }

    /// Sessions touched since `since`, plus any with a live row — a command
    /// can run longer than the activity horizon without new rows, so liveness
    /// must not depend on `last_activity_at` alone.
    static func query(since: Date) -> String {
        let raw = since.timeIntervalSince1970
        let clamped = raw.isFinite ? min(Double(Int64.max / 2), max(Double(Int64.min / 2), raw)) : 0
        let seconds = Int64(clamped)
        return """
        SELECT s.id AS id, s.title AS title, s.working_directory AS directory, s.model AS model, \
        s.created_at AS created, s.last_activity_at AS updated, \
        (SELECT l.row_key FROM live_row_times l WHERE l.session_id = s.id ORDER BY l.started_at DESC LIMIT 1) AS live, \
        (SELECT l2.started_at FROM live_row_times l2 WHERE l2.session_id = s.id ORDER BY l2.started_at DESC LIMIT 1) AS live_since \
        FROM sessions s \
        WHERE s.hidden = 0 AND (s.last_activity_at >= \(seconds) \
          OR EXISTS (SELECT 1 FROM live_row_times l3 WHERE l3.session_id = s.id)) \
        ORDER BY s.last_activity_at DESC LIMIT 20;
        """
    }

    static func sessions(
        rows: [[String: Any]],
        now: Date,
        doneFor: TimeInterval,
        home: URL,
        isAlive: (Int32) -> Bool,
        procStarted: (Int32) -> Date? = { _ in nil },
        fileManager: FileManager = .default
    ) -> [AgentSession] {
        rows.compactMap { row in
            guard let id = row["id"] as? String,
                  let updatedSeconds = number(row["updated"]) else { return nil }
            let updated = Date(timeIntervalSince1970: updatedSeconds)
            guard let lock = self.lock(session: id, home: home, fileManager: fileManager),
                  isAlive(lock.pid) else { return nil }
            // Locks outlive their processes, and macOS recycles pid numbers. A
            // process that started well after the lock was written is a
            // different program wearing the dead owner's number — not the
            // session. (Nil means the start time couldn't be read: liveness
            // alone still decides, matching the other readers.)
            if let started = procStarted(lock.pid), started.timeIntervalSince(lock.modified) > 60 { return nil }
            let pid = lock.pid
            let liveKey = row["live"] as? String
            let isWorking = liveKey != nil
            if !isWorking, now.timeIntervalSince(updated) >= doneFor { return nil }
            let directory = (row["directory"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let project = directory.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Devin"
            let task = (row["title"] as? String).flatMap(AgentActivityReader.cleanPrompt)
                ?? "Working in \(project)"
            let created = number(row["created"]).map { Date(timeIntervalSince1970: $0) } ?? updated
            let liveSince = (row["live_since"] as? String).flatMap(isoDate)
            return AgentSession(
                id: "devin-\(id)",
                tool: .devin,
                project: project,
                task: task,
                activity: isWorking ? activity(liveKey) : nil,
                isWorking: isWorking,
                startedAt: created,
                statusSince: isWorking ? (liveSince ?? updated) : updated,
                nativeSessionID: id,
                processID: pid,
                repoPath: directory,
                lastActivityAt: updated
            )
        }
    }

    /// The pid a live session's lock holds, or nil when the session is closed
    /// (the CLI removes the file) or the lock can't be read.
    static func lockPID(session id: String, home: URL, fileManager: FileManager = .default) -> Int32? {
        lock(session: id, home: home, fileManager: fileManager)?.pid
    }

    /// The lock's pid and last-write time, used to tell the real owner from a
    /// recycled pid.
    static func lock(session id: String, home: URL, fileManager: FileManager = .default) -> (pid: Int32, modified: Date)? {
        // Session ids are CLI-assigned codenames ("accurate-sprite"); stay on
        // the filename so a hostile id can't escape the locks directory.
        guard !id.isEmpty, !id.contains("/"), !id.contains("..") else { return nil }
        let url = locksDirectory(home: home).appendingPathComponent("\(id).lock")
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0, size <= 1024,
              let data = fileManager.contents(atPath: url.path),
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let pid = Int32(text), pid > 0 else { return nil }
        let modified = (attrs[.modificationDate] as? Date) ?? .distantPast
        return (pid, modified)
    }

    /// "tool:exec:0#b1f7b4" → "Running a command"; "text:…" → "Writing a reply".
    static func activity(_ liveKey: String?) -> String {
        guard let liveKey, let head = liveKey.split(separator: ":").first else { return "Working" }
        let kind = String(head)
        if kind == "tool" {
            let name = liveKey.split(separator: ":").dropFirst().first.map(String.init) ?? ""
            switch name {
            case "exec": return "Running a command"
            case "edit", "write", "notebook_edit": return "Editing"
            case "read": return "Reading"
            case "grep", "find_file_by_name": return "Searching"
            case "web_search", "webfetch": return "Searching the web"
            case "run_subagent", "read_subagent": return "Running a subagent"
            case "todo_write", "todo_read": return "Planning"
            case "mcp_call_tool": return "Using a tool"
            default:
                return name.isEmpty ? "Using a tool" : "Using \(name.replacingOccurrences(of: "_", with: " "))"
            }
        }
        switch kind {
        case "text": return "Writing a reply"
        case "thought": return "Thinking"
        default: return "Working"
        }
    }

    /// "2026-11-22T18:08:04.884834+00:00" — the format live_row_times stores.
    static func isoDate(_ text: String) -> Date? {
        FastISO8601.parse(text)
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }
}
