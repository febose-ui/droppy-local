import Foundation

struct AntigravityTask: Identifiable, Equatable, Sendable {
    let session: AgentSession
    let updated: Date
    let stepCount: Int?

    var id: String { session.nativeSessionID?.lowercased() ?? session.id }

    static func visible(_ local: [Self], hosted: [AgentSession], hidden: [String]) -> [Self] {
        let hosted = hosted.filter { $0.via == .antigravity }.map {
            Self(session: $0, updated: $0.lastActivityAt ?? $0.statusSince, stepCount: nil)
        }
        let grouped = Dictionary(grouping: local + hosted, by: \.id)
        return grouped.values.compactMap { copies -> Self? in
            guard !copies.contains(where: { task in
                task.session.repoPath.map { LapPrivacy.isHidden($0, hidden: hidden) } ?? false
            }), let latest = copies.max(by: { $0.updated < $1.updated }) else { return nil }
            let host = copies.first { $0.session.via == .antigravity }
            return Self(session: host?.session ?? latest.session, updated: latest.updated,
                        stepCount: copies.compactMap(\.stepCount).max())
        }.sorted { lhs, rhs in
            if lhs.session.isWorking != rhs.session.isWorking { return lhs.session.isWorking }
            if lhs.updated != rhs.updated { return lhs.updated > rhs.updated }
            return lhs.id < rhs.id
        }
    }
}

struct AntigravityUpdate: Identifiable, Equatable, Sendable {
    let id: Int
    let text: String
}

/// The expanded panel reads Antigravity's local task index on demand. The normal
/// Agents poll continues to read only its existing lightweight session data.
actor AntigravityTaskReader {
    static let shared = AntigravityTaskReader()
    private let databases: [URL]
    private var summaries: [URL: (stamp: Date, tasks: [AntigravityTask])] = [:]
    private var detail: (id: String, stamps: [URL: Date], updates: [AntigravityUpdate])?

    init(home: URL = AppRuntime.home) {
        let desktop = AntigravityReader.database(home: home)
        let gemini = desktop.deletingLastPathComponent().deletingLastPathComponent()
        databases = [desktop, gemini.appendingPathComponent("antigravity-acp/conversation_summaries.db"),
                     gemini.appendingPathComponent("antigravity-cli/conversation_summaries.db")]
    }

    func tasks(now: Date) -> [AntigravityTask] {
        databases.flatMap { database -> [AntigravityTask] in
            guard let stamp = SQLiteJSON.stamp(database) else { return [] }
            let tasks: [AntigravityTask]
            if let cached = summaries[database], cached.stamp == stamp {
                tasks = cached.tasks
            } else {
                let query = """
                    SELECT conversation_id AS id, title, preview, status, not_fully_idle AS busy, killed,
                           last_modified_time AS modified, last_user_input_time AS asked,
                           workspace_uris AS workspaces, step_count
                    FROM conversation_summaries
                    WHERE parent_conversation_id = ''
                    ORDER BY last_modified_time DESC LIMIT 60;
                    """
                tasks = SQLiteJSON.rows(database, query).compactMap { row in
                    guard let modified = AntigravityReader.date(row["modified"]),
                          let session = AntigravityReader.sessions(rows: [row], now: modified, doneFor: .infinity).first
                    else { return nil }
                    return AntigravityTask(session: session, updated: modified, stepCount: row["step_count"] as? Int)
                }
                summaries[database] = (stamp, tasks)
            }
            return tasks.map { task in
                guard task.session.isWorking, now.timeIntervalSince(task.updated) >= AntigravityReader.staleAfter
                else { return task }
                let s = task.session
                let idle = AgentSession(id: s.id, tool: s.tool, project: s.project, task: s.task, activity: nil,
                                        isWorking: false, startedAt: s.startedAt, statusSince: task.updated,
                                        nativeSessionID: s.nativeSessionID, repoPath: s.repoPath)
                return AntigravityTask(session: idle, updated: task.updated, stepCount: task.stepCount)
            }
        }
    }

    func updates(for id: String) -> [AntigravityUpdate] {
        // UUIDs are Antigravity's persisted conversation identifiers.
        guard UUID(uuidString: id) != nil else { return [] }
        let stamps = Dictionary(uniqueKeysWithValues: databases.compactMap { database in
            SQLiteJSON.stamp(database).map { (database, $0) }
        })
        if let detail, detail.id == id, detail.stamps == stamps { return detail.updates }
        let query = """
            SELECT agent_body AS body, CAST(agent_step_byte_offsets AS TEXT) AS offsets
            FROM conversations_fts
            WHERE conversation_id = '\(id)' COLLATE NOCASE
              AND length(CAST(agent_body AS BLOB)) BETWEEN 1 AND 131072
            ORDER BY CAST(chunk_last_step AS INTEGER) DESC LIMIT 3;
            """
        var byStep: [Int: AntigravityUpdate] = [:]
        for database in databases where stamps[database] != nil {
            for row in SQLiteJSON.rows(database, query) {
                guard let body = row["body"] as? String, let offsets = row["offsets"] as? String else { continue }
                for update in Self.excerpts(body: body, offsets: offsets) where byStep[update.id] == nil {
                    byStep[update.id] = update
                }
            }
        }
        let updates = Array(byStep.values.sorted { $0.id < $1.id }.suffix(5))
        detail = (id, stamps, updates)
        return updates
    }

    static func excerpts(body: String, offsets: String) -> [AntigravityUpdate] {
        guard let pairs = try? JSONDecoder().decode([[Int]].self, from: Data(offsets.utf8)),
              pairs.allSatisfy({ $0.count == 2 && $0[0] >= 0 && $0[0] < Int.max }) else { return [] }
        let bytes = Data(body.utf8)
        return pairs.indices.compactMap { index in
            let start = pairs[index][1]
            let end = index + 1 < pairs.count ? pairs[index + 1][1] : bytes.count
            guard start >= 0, end > start, end <= bytes.count,
                  let text = String(data: bytes[start..<end], encoding: .utf8),
                  let excerpt = AgentActivityReader.cleanReply(SecretRedactor.redact(text), limit: 450) else { return nil }
            return AntigravityUpdate(id: pairs[index][0] + 1, text: excerpt)
        }
    }
}
