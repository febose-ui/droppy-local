import Foundation

/// Reads historical agent laps from T3 Code's projection database, read-only.
/// T3 normalises every provider it hosts into run and turn-item tables, which
/// makes Devin/Antigravity/OpenCode work visible without inventing a format;
/// Claude/Codex rows carry their native transcript id so they can be deduped
/// against the agents' own logs.
actor T3LapReader {
    static let shared = T3LapReader()

    private let home: URL
    /// Rows already read for the broadest window this launch. T3's database is
    /// append-mostly; while its file/WAL stamp is unchanged a later, narrower
    /// window can be cut from the same rows without spawning sqlite again.
    private var rowCache: (since: Date, stamp: Date?, runs: [[String: Any]], items: [[String: Any]], recordsSteps: Bool)?

    init(home: URL = AppRuntime.home) { self.home = home }

    private struct RunContext {
        let threadID: String
        let providerThreadID: String?
        let runID: String
        let provider: String?
        let status: String
        let started: Date?
        let completed: Date?
        let threadTitle: String?
        let root: String?
        let nativeID: String?

        var key: String {
            providerThreadID.map { "provider:\($0)" } ?? "thread:\(threadID)"
        }
    }

    /// T3 rows grouped into laps active at or after `since`, outside hidden folders.
    func laps(since: Date, now: Date = Date(), hidden: [String] = [], recordsSteps: Bool = true) async -> [Lap] {
        guard !AppRuntime.isIsolated || home != AppRuntime.home else { return [] }
        let database = home.appendingPathComponent(".t3/userdata/statev2.sqlite")
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        let stamp = SQLiteJSON.stamp(database)
        let runs: [[String: Any]]
        let items: [[String: Any]]
        // A full read is a superset of a metrics read. The reverse is not true:
        // metrics rows replace ordinary command text with a one-byte placeholder.
        if let cached = rowCache, cached.stamp == stamp, cached.since <= since,
           cached.recordsSteps || !recordsSteps {
            runs = cached.runs
            items = cached.items
        } else {
            runs = SQLiteJSON.rows(database, Self.runQuery(since: since))
            items = SQLiteJSON.rows(database, Self.itemQuery(since: since, recordsSteps: recordsSteps))
            if !runs.isEmpty || !items.isEmpty { rowCache = (since, stamp, runs, items, recordsSteps) }
        }
        return Self.laps(runs: runs, items: items, since: since, now: now, hidden: hidden, recordsSteps: recordsSteps)
    }

    private static func stamp(_ since: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: since)
    }

    private static func runFilter(stamp: String) -> String {
        "(r.requested_at >= '\(stamp)' OR r.completed_at IS NULL OR r.completed_at >= '\(stamp)') "
          + "AND NOT (r.status = 'cancelled' AND json_extract(r.payload_json, '$.startedAt') IS NULL)"
    }

    /// One row per relevant run: the large/thread-local metadata is transferred
    /// once here instead of being repeated on thousands of turn-item rows.
    static func runQuery(since: Date) -> String {
        let stamp = stamp(since)
        return """
        SELECT r.thread_id AS threadID, r.provider_thread_id AS providerThreadID, r.run_id AS runID, \
        r.provider AS provider, r.status AS runStatus, \
        json_extract(r.payload_json, '$.startedAt') AS runStarted, r.completed_at AS runCompleted, \
        t.title AS threadTitle, COALESCE(NULLIF(json_extract(t.payload_json, '$.worktreePath'), ''), p.workspace_root) AS root, \
        json_extract(pt.payload_json, '$.nativeThreadRef.nativeId') AS nativeID \
        FROM orchestration_v2_projection_runs r \
        JOIN orchestration_v2_projection_threads t ON t.thread_id = r.thread_id AND t.deleted_at IS NULL \
        LEFT JOIN projection_projects p ON p.project_id = t.project_id \
        LEFT JOIN orchestration_v2_projection_provider_threads pt ON pt.provider_thread_id = r.provider_thread_id \
        WHERE \(runFilter(stamp: stamp)) \
        ORDER BY r.thread_id, r.provider_thread_id, r.run_id;
        """
    }

    /// One row per relevant turn item. Only small extracts leave the database:
    /// prompts and commands are capped, and command output is read only when
    /// the command looks like a commit because it is needed for the hash.
    static func itemQuery(since: Date, recordsSteps: Bool = true) -> String {
        let stamp = stamp(since)
        // Metrics callers need the command's shape for timing and commit
        // detection, not the command text itself. Keeping every ordinary
        // command would multiply the JSON leaving T3's large database.
        let commandCase = recordsSteps ? """
        CASE WHEN i.type = 'command_execution' THEN substr(coalesce(json_extract(i.payload_json, '$.input'), ''), 1, 1000) END
        """ : """
        CASE WHEN i.type = 'command_execution' AND lower(substr(coalesce(json_extract(i.payload_json, '$.input'), ''), 1, 1000)) LIKE '%git%commit%'
          THEN substr(coalesce(json_extract(i.payload_json, '$.input'), ''), 1, 1000)
             WHEN i.type = 'command_execution' THEN '-' END
        """
        return """
        SELECT i.run_id AS runID, i.type AS type, i.status AS status, \
        json_extract(i.payload_json, '$.startedAt') AS started, json_extract(i.payload_json, '$.completedAt') AS completed, i.updated_at AS updated, \
        CASE WHEN i.type = 'user_message' THEN substr(coalesce(json_extract(i.payload_json, '$.text'), ''), 1, 1000) END AS prompt, \
        CASE WHEN i.type = 'user_message' THEN json_extract(i.payload_json, '$.inputIntent') END AS inputIntent, \
        CASE WHEN i.type = 'user_message' AND (json_extract(i.payload_json, '$.notification') IS NOT NULL OR json_extract(i.payload_json, '$.delegatedCompletion') IS NOT NULL OR json_extract(i.payload_json, '$.senderThreadId') IS NOT NULL OR json_extract(i.payload_json, '$.idleCompaction') IS NOT NULL OR json_extract(i.payload_json, '$.creationSource') = 'provider' OR coalesce(json_extract(i.payload_json, '$.createdBy'), 'user') <> 'user') THEN 1 ELSE 0 END AS automaticInput, \
        \(commandCase) AS command, \
        CASE WHEN i.type = 'command_execution' THEN json_extract(i.payload_json, '$.exitCode') END AS exitCode, \
        CASE WHEN i.type = 'command_execution' AND lower(substr(coalesce(json_extract(i.payload_json, '$.input'), ''), 1, 1000)) LIKE '%git%commit%' \
          THEN substr(coalesce(json_extract(i.payload_json, '$.output'), ''), 1, 1200) END AS output, \
        CASE WHEN i.type = 'file_change' THEN json_extract(i.payload_json, '$.fileName') END AS fileName, \
        CASE WHEN i.type = 'file_change' AND json_type(i.payload_json, '$.changes') = 'array' THEN \
          (SELECT json_group_array(json_extract(value, '$.path')) FROM json_each(json_extract(i.payload_json, '$.changes')) \
           WHERE json_extract(value, '$.path') IS NOT NULL) END AS changePaths, \
        coalesce(json_extract(i.payload_json, '$.toolName'), substr(json_extract(i.payload_json, '$.title'), 1, 200)) AS toolName, \
        coalesce(json_extract(i.payload_json, '$.input.file_path'), json_extract(i.payload_json, '$.input.path'), \
          json_extract(i.payload_json, '$.input.Path'), json_extract(i.payload_json, '$.input.filePath')) AS toolPath \
        FROM orchestration_v2_projection_turn_items i \
        JOIN orchestration_v2_projection_runs r ON i.run_id = r.run_id \
        JOIN orchestration_v2_projection_threads t ON t.thread_id = r.thread_id AND t.deleted_at IS NULL \
        WHERE \(runFilter(stamp: stamp)) \
          AND (i.updated_at >= '\(stamp)' OR i.status IN ('pending', 'running', 'waiting')) \
          AND i.type IN ('user_message', 'command_execution', 'file_change', 'dynamic_tool', 'file_search', 'web_search', \
                         'assistant_message', 'reasoning', 'error', 'subagent', 'compaction', 'handoff') \
        ORDER BY i.run_id, i.ordinal;
        """
    }

    /// Pure grouping/parsing, separated from SQLite so fixture rows and real
    /// rows take exactly the same path after the read-only query.
    static func laps(runs runRows: [[String: Any]], items itemRows: [[String: Any]], since: Date, now: Date, hidden: [String], recordsSteps: Bool) -> [Lap] {
        var order: [String] = []
        var contextsByKey: [String: [RunContext]] = [:]
        var seenRuns = Set<String>()
        for row in runRows {
            guard let context = context(row), seenRuns.insert(context.runID).inserted else { continue }
            if contextsByKey[context.key] == nil { order.append(context.key) }
            contextsByKey[context.key, default: []].append(context)
        }
        var itemsByRun: [String: [[String: Any]]] = [:]
        for row in itemRows {
            guard let runID = string(row["runID"]) else { continue }
            itemsByRun[runID, default: []].append(row)
        }
        return order.compactMap { key in
            guard let runs = contextsByKey[key] else { return nil }
            let items = runs.flatMap { itemsByRun[$0.runID] ?? [] }
            return lap(runs: runs, items: items, key: key, since: since, now: now, recordsSteps: recordsSteps)
        }.filter { lap in !LapPrivacy.isHidden(lap.repoPath, hidden: hidden) }
    }

    private static func context(_ row: [String: Any]) -> RunContext? {
        guard let threadID = string(row["threadID"]), let runID = string(row["runID"]) else { return nil }
        return RunContext(
            threadID: threadID,
            providerThreadID: string(row["providerThreadID"]),
            runID: runID,
            provider: string(row["provider"]),
            status: string(row["runStatus"]) ?? "",
            started: date(row["runStarted"]),
            completed: date(row["runCompleted"]),
            threadTitle: string(row["threadTitle"]),
            root: string(row["root"]),
            nativeID: string(row["nativeID"]).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    private static func lap(runs contexts: [RunContext], items: [[String: Any]], key: String, since: Date, now: Date, recordsSteps: Bool) -> Lap? {
        var provider: String?
        var threadTitle: String?
        var repo: String?
        var nativeID: String?
        var events: [LogEvent] = []

        for context in contexts {
            provider = provider ?? context.provider
            threadTitle = threadTitle ?? context.threadTitle
            nativeID = nativeID ?? context.nativeID
            if repo == nil, let root = context.root, !root.isEmpty { repo = root }
        }
        for row in items { appendItemEvents(from: row, events: &events) }

        guard let repo, !repo.isEmpty else { return nil }
        for run in contexts {
            guard let started = run.started else { continue }
            events.append(LogEvent(kind: .runStart, date: started))
            if let completed = run.completed {
                events.append(LogEvent(kind: .agent, date: completed))
            } else if !finishedRunStatuses.contains(run.status), now >= started {
                events.append(LogEvent(kind: .agent, date: now))
            }
        }

        let window = events.filter { $0.date >= since }
        guard window.contains(where: { event in
            switch event.kind {
            case .agent, .runStart: false
            default: true
            }
        }) else { return nil }

        let fallbackID = key.hasPrefix("provider:") ? String(key.dropFirst("provider:".count)) : String(key.dropFirst("thread:".count))
        // The native transcript id is shorter and stabler than T3's encoded
        // provider-thread key, and it makes cross-source duplicate checks exact.
        let sessionID = nativeID ?? fallbackID
        let firstPrompt = window.sorted { $0.date < $1.date }.compactMap(promptText).first
        let title = AgentActivityReader.t3Title(threadTitle, prompt: firstPrompt).map { SessionLapReader.title($0) }
        guard var lap = LapBuilder.lap(id: "t3-\(sessionID.lowercased())", kind: kind(provider: provider), repo: repo,
                                       title: title, events: window, source: .log, recordsSteps: recordsSteps) else { return nil }
        lap.nativeSessionID = nativeID
        return lap
    }

    private static func promptText(_ event: LogEvent) -> String? {
        switch event.kind {
        case .prompt(let text), .steer(let text): text
        default: nil
        }
    }

    private static func appendItemEvents(from row: [String: Any], events: inout [LogEvent]) {
        guard let type = string(row["type"]),
              let start = date(row["started"]) ?? date(row["updated"]) else { return }
        let status = string(row["status"]) ?? ""
        let terminal = finishedItemStatuses.contains(status)
        let end = date(row["completed"]) ?? (terminal ? date(row["updated"]) : nil)
        defer {
            if let end, end > start { events.append(LogEvent(kind: .agent, date: end)) }
        }

        switch type {
        case "user_message":
            guard number(row["automaticInput"]) != 1,
                  let raw = string(row["prompt"]),
                  let prompt = SessionLapReader.userText(raw) else { return }
            let intent = string(row["inputIntent"])
            let steppedIn = intent == "steer" || intent == "promoted_queued_to_steer"
            events.append(LogEvent(kind: steppedIn ? .steer(prompt) : .prompt(prompt), date: start))
        case "command_execution":
            guard let command = string(row["command"]), !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                events.append(LogEvent(kind: .agent, date: start))
                return
            }
            let exitValue = number(row["exitCode"]).map(Int.init)
            let exitCode = exitValue ?? (status == "completed" ? 0 : (terminal ? 1 : nil))
            events.append(LogEvent(kind: .ran(command, exitCode: exitCode, output: string(row["output"])), date: end ?? start))
        case "file_change":
            let paths = changedPaths(in: row)
            events.append(LogEvent(kind: paths.isEmpty ? .agent : .edit(paths), date: end ?? start))
        case "dynamic_tool":
            let rawTool = string(row["toolName"]) ?? ""
            let tool = (rawTool.split(separator: " ").first.map(String.init) ?? rawTool).lowercased()
            let path = string(row["toolPath"])
            if tool.hasPrefix("read"), let path {
                events.append(LogEvent(kind: .read(path), date: end ?? start))
            } else if ["edit", "write", "multiedit", "notebookedit", "apply_patch"].contains(tool), let path {
                events.append(LogEvent(kind: .edit([path]), date: end ?? start))
            } else {
                events.append(LogEvent(kind: .agent, date: start))
            }
        default:
            events.append(LogEvent(kind: .agent, date: start))
        }
    }

    private static func changedPaths(in row: [String: Any]) -> [String] {
        var raw: [String] = []
        if let encoded = string(row["changePaths"]), let data = encoded.data(using: .utf8),
           let paths = (try? JSONSerialization.jsonObject(with: data)) as? [String] {
            raw.append(contentsOf: paths)
        }
        if let file = string(row["fileName"]) { raw.append(file) }
        var seen = Set<String>()
        return raw.compactMap { path in
            guard !path.isEmpty else { return nil }
            let resolved: String
            if path.hasPrefix("/") {
                resolved = path
            } else if path.hasPrefix("file://") {
                resolved = path.replacingOccurrences(of: "file://", with: "")
            } else {
                resolved = path
            }
            return seen.insert(resolved).inserted ? resolved : nil
        }
    }

    private static func kind(provider raw: String?) -> AgentKind {
        guard let raw else { return .other }
        let lower = raw.lowercased()
        if lower.hasPrefix("claude") { return .claude }
        if lower.hasPrefix("codex") { return .codex }
        if lower.hasPrefix("gemini") { return .gemini }
        if lower.hasPrefix("cursor") { return .cursor }
        if lower.hasPrefix("copilot") { return .copilot }
        if lower.hasPrefix("opencode") { return .opencode }
        if lower.hasPrefix("antigravity") { return .antigravity }
        if lower.hasPrefix("devin") { return .devin }
        return .other
    }

    private static let finishedRunStatuses: Set<String> = ["completed", "cancelled", "failed", "interrupted", "rolled_back"]
    private static let finishedItemStatuses: Set<String> = ["completed", "cancelled", "failed", "interrupted", "rolled_back"]

    private static func string(_ value: Any?) -> String? {
        value as? String
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private static func date(_ value: Any?) -> Date? {
        SessionLapReader.date(value)
    }
}
