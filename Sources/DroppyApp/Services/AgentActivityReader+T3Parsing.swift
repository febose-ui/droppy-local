import Foundation

extension AgentActivityReader {
    // MARK: T3 Code

    struct T3Run: Decodable {
        let id: String
        let status: String?
        let provider: String?
        let requested: String?
        let completed: String?
        let title: String?
        let created: String?
        let project: String?
        let root: String?
        let prompt: String?
        let nativeID: String?
        /// The live run's current step, packed as JSON by the query.
        let item: String?
        /// "command" or "user_input" while T3 waits on an answer from you.
        let waiting: String?
        /// The newest update to any of the live run's items.
        let last: String?
        /// Newest assistant reply snippet on this run.
        let reply: String?
        /// Up to 6 recent turn items packed as a JSON array.
        let steps: String?
    }

    private static let t3Finished: Set<String> = ["completed", "cancelled", "failed", "interrupted"]

    /// T3 keeps its threads and runs in one SQLite file. A thread counts while
    /// its latest run is unfinished, and for a while after it ends.
    nonisolated func t3Sessions(now: Date) -> [AgentSession] {
        let database = home.appendingPathComponent(".t3/userdata/statev2.sqlite")
        guard let modified = (try? database.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return []
        }
        let wal = URL(fileURLWithPath: database.path + "-wal")
        let walModified = (try? wal.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let runs: [T3Run]
        caches.lock.lock()
        let cached = caches.t3
        caches.lock.unlock()
        if let cached, cached.modified == modified, cached.walModified == walModified {
            runs = cached.runs
        } else {
            runs = Self.readT3(database, since: now.addingTimeInterval(-86400))
            caches.lock.lock()
            caches.t3 = (modified, walModified, runs)
            caches.lock.unlock()
        }

        var seen = Set<String>()
        return runs.compactMap { run -> AgentSession? in
            // Newest first, so the first row for a thread is its latest run.
            guard seen.insert(run.id).inserted else { return nil }
            let finishedAt = Self.date(run.completed)
            let isWorking = finishedAt == nil && !Self.t3Finished.contains(run.status ?? "")
            if !isWorking {
                guard let finishedAt, now.timeIntervalSince(finishedAt) < Self.codexQuietLimit else { return nil }
            }
            let requested = Self.date(run.requested) ?? modified
            let project = run.project ?? run.root.map(Self.projectName) ?? "T3 Code"
            let step = isWorking ? run.item.flatMap(T3Step.init(json:)) : nil
            let recentSteps = T3Step.replaySteps(from: run.steps, fallbackDate: requested)
            let lastReply = run.reply.flatMap { Self.cleanReply($0) }
            let runningCommand = step?.type == "command_execution" && step?.status == "running"
            return AgentSession(
                id: "t3-\(run.id)",
                tool: .t3,
                project: project,
                // The thread's name says what the work is; the last message is
                // often just "continue".
                task: Self.t3Title(run.title, prompt: run.prompt) ?? "Working in \(project)",
                activity: isWorking ? (step?.activity ?? run.provider.map { "Via \(Self.t3Provider($0))" }) : nil,
                isWorking: isWorking,
                startedAt: Self.date(run.created) ?? requested,
                statusSince: isWorking ? requested : (finishedAt ?? requested),
                nativeSessionID: run.nativeID,
                failed: run.status == "failed",
                stopped: run.status == "interrupted" || run.status == "cancelled",
                repoPath: run.root,
                via: run.provider.flatMap(Self.t3Tool),
                waitingFor: isWorking ? run.waiting.map(T3Step.waitingText) : nil,
                // A long build or test run is busy, not stuck. Both clocks go
                // quiet while it runs, so carry the fact through to the board.
                lastActivityAt: runningCommand ? nil : (Self.date(run.last) ?? step?.at ?? requested),
                isRunningCommand: runningCommand,
                recentSteps: recentSteps,
                lastReply: lastReply
            )
        }
    }

    /// The thread title unless it's a placeholder, else the prompt.
    static func t3Title(_ title: String?, prompt: String?) -> String? {
        let placeholders: Set<String> = ["new thread", "untitled", "new chat"]
        if let title = title.flatMap(cleanPrompt), !placeholders.contains(title.lowercased()) { return title }
        return prompt.flatMap(cleanPrompt)
    }

    /// "continue", "ok go", "do that then": a nudge, not a description of the work.
    static func isFollowUp(_ prompt: String) -> Bool {
        let words = prompt.split { $0.isWhitespace }
        return words.count <= 4 && prompt.count < 28
    }

    /// "claudeAgent_cliproxy_exo" reads as "Claude"; "codex" as "Codex".
    static func t3Provider(_ raw: String) -> String {
        let base = raw.split(separator: "_").first.map(String.init) ?? raw
        let lower = base.lowercased()
        if lower.hasPrefix("claude") { return "Claude" }
        if lower.hasPrefix("codex") { return "Codex" }
        if lower.hasPrefix("gemini") { return "Gemini" }
        if lower.hasPrefix("cursor") { return "Cursor" }
        if lower.hasPrefix("opencode") { return "OpenCode" }
        if lower.hasPrefix("antigravity") { return "Antigravity" }
        return base.prefix(1).uppercased() + base.dropFirst()
    }

    /// The agent behind a T3 provider id ("claudeAgent_2", "codex_<uuid>",
    /// "opencode"), or nil for one we don't know, which keeps T3's own icon.
    static func t3Tool(_ raw: String) -> AgentSession.Tool? {
        let lower = raw.lowercased()
        if lower.hasPrefix("claude") { return .claude }
        if lower.hasPrefix("codex") { return .codex }
        if lower.hasPrefix("opencode") { return .opencode }
        if lower.hasPrefix("antigravity") { return .antigravity }
        if lower.hasPrefix("devin") { return .devin }
        if lower.hasPrefix("gemini") { return .gemini }
        if lower.hasPrefix("cursor") { return .cursor }
        return nil
    }

    /// The live run's current step, open request, newest update, assistant reply
    /// and recent turn items. T3 added these tables later than the rest; without
    /// them the plain run read still works.
    private static let t3LiveColumns = """
        CASE WHEN r.completed_at IS NULL THEN (SELECT json_object('type', i.type, 'status', i.status, \
          'title', substr(coalesce(json_extract(i.payload_json, '$.title'), ''), 1, 200), \
          'input', CASE WHEN json_type(i.payload_json, '$.input') = 'text' THEN substr(json_extract(i.payload_json, '$.input'), 1, 300) END, \
          'file', coalesce(json_extract(i.payload_json, '$.changes[0].path'), json_extract(i.payload_json, '$.fileName')), \
          'op', json_extract(i.payload_json, '$.changes[0].operation'), 'at', i.updated_at) \
          FROM orchestration_v2_projection_turn_items i WHERE i.run_id = r.run_id AND i.type NOT IN ('todo_list', 'checkpoint', 'notification', 'system_notice') \
          ORDER BY (i.status = 'running') DESC, i.ordinal DESC LIMIT 1) END AS item, \
        CASE WHEN r.completed_at IS NULL THEN (SELECT q.kind FROM orchestration_v2_projection_runtime_requests q \
          WHERE q.thread_id = r.thread_id AND q.created_at >= r.requested_at AND q.status NOT IN ('resolved', 'cancelled', 'expired', 'rejected', 'completed') \
          ORDER BY q.created_at DESC LIMIT 1) END AS waiting, \
        CASE WHEN r.completed_at IS NULL THEN (SELECT max(i.updated_at) FROM orchestration_v2_projection_turn_items i \
          WHERE i.run_id = r.run_id) END AS last, \
        (SELECT substr(coalesce(json_extract(m.payload_json, '$.text'), ''), 1, 400) FROM orchestration_v2_projection_messages m \
         WHERE m.run_id = r.run_id AND m.role = 'assistant' ORDER BY m.created_at DESC LIMIT 1) AS reply, \
        (SELECT json_group_array(s) FROM (SELECT json_object('type', i.type, 'status', i.status, \
          'title', substr(coalesce(json_extract(i.payload_json, '$.title'), ''), 1, 200), \
          'input', CASE WHEN json_type(i.payload_json, '$.input') = 'text' THEN substr(json_extract(i.payload_json, '$.input'), 1, 300) END, \
          'file', coalesce(json_extract(i.payload_json, '$.changes[0].path'), json_extract(i.payload_json, '$.fileName')), \
          'op', json_extract(i.payload_json, '$.changes[0].operation'), 'at', i.updated_at) AS s \
          FROM orchestration_v2_projection_turn_items i \
          WHERE i.run_id = r.run_id AND i.type NOT IN ('todo_list', 'checkpoint', 'notification', 'system_notice', 'assistant_message', 'reasoning') \
          ORDER BY i.ordinal DESC LIMIT 6)) AS steps
"""

    private static func readT3(_ database: URL, since: Date) -> [T3Run] {
        if let runs = readT3(database, since: since, liveColumns: t3LiveColumns) { return runs }
        return readT3(database, since: since, liveColumns: "NULL AS item, NULL AS waiting, NULL AS last, NULL AS reply, NULL AS steps") ?? []
    }

    /// The 24-hour run feed. The `LIMIT 60` lives inside the `r` subquery so
    /// the nine per-row live columns only evaluate for the rows actually
    /// returned — on a large projection database the old shape ran them for
    /// every run in the window before discarding most of them.
    static func t3Query(since: Date, liveColumns: String) -> String {
        let stamp = FastISO8601.string(from: since, fractionalSeconds: true)
        return """
        SELECT r.thread_id AS id, r.status AS status, r.provider AS provider, r.requested_at AS requested, \
        r.completed_at AS completed, t.title AS title, t.created_at AS created, p.title AS project, p.workspace_root AS root, \
        (SELECT json_extract(m.payload_json, '$.text') FROM orchestration_v2_projection_messages m \
         WHERE m.run_id = r.run_id AND m.role = 'user' ORDER BY m.created_at DESC LIMIT 1) AS prompt, \
        (SELECT json_extract(pt.payload_json, '$.nativeThreadRef.nativeId') FROM orchestration_v2_projection_provider_threads pt \
         WHERE pt.thread_id = r.thread_id AND pt.provider = r.provider ORDER BY pt.updated_at DESC LIMIT 1) AS nativeID, \
        \(liveColumns) \
        FROM (SELECT run_id, thread_id, status, provider, requested_at, completed_at \
          FROM orchestration_v2_projection_runs \
          WHERE requested_at >= '\(stamp)' \
          ORDER BY requested_at DESC LIMIT 60) r \
        JOIN orchestration_v2_projection_threads t ON t.thread_id = r.thread_id AND t.deleted_at IS NULL \
        LEFT JOIN projection_projects p ON p.project_id = t.project_id \
        ORDER BY r.requested_at DESC;
        """
    }

    /// nil when the query itself fails, so the caller can retry with less.
    private static func readT3(_ database: URL, since: Date, liveColumns: String) -> [T3Run]? {
        let query = t3Query(since: since, liveColumns: liveColumns)
        let outcome = SQLiteJSON.queryRows(database, query)
        // Timed out for being slow: don't spend another four seconds on the fallback.
        if outcome.timedOut { return [] }
        guard let rows = outcome.rows else { return nil }
        return rows.compactMap { row -> T3Run? in
            guard let id = row["id"] as? String else { return nil }
            return T3Run(
                id: id,
                status: row["status"] as? String,
                provider: row["provider"] as? String,
                requested: row["requested"] as? String,
                completed: row["completed"] as? String,
                title: row["title"] as? String,
                created: row["created"] as? String,
                project: row["project"] as? String,
                root: row["root"] as? String,
                prompt: row["prompt"] as? String,
                nativeID: row["nativeID"] as? String,
                item: row["item"] as? String,
                waiting: row["waiting"] as? String,
                last: row["last"] as? String,
                reply: row["reply"] as? String,
                steps: row["steps"] as? String
            )
        }
    }


}
