import Foundation
import SQLite3

/// One agent session, kept as a lap: how long the agent worked, how long it
/// waited on you, how often you stepped in, and what it shipped.
struct Lap: Identifiable, Equatable, Sendable {
    struct Step: Equatable, Sendable {
        let kind: ReplayStep.Kind
        /// Redacted before it was stored.
        let text: String
        let date: Date
        var exitCode: Int?

        var isStepIn: Bool { ReplayStep(id: 0, kind: kind, text: "", date: date).isStepIn }
    }

    let id: String
    let kind: AgentKind
    let repoPath: String
    var task: String?
    var startedAt: Date
    var endedAt: Date
    var agentSeconds: Double
    /// Time you spent on it: approval waits, measured by the hook. Nil when
    /// nothing measured it (a lap read from logs), shown as missing.
    var handsOnSeconds: Double?
    var stepIns: Int
    var commits: [String]
    var filesModified: Int
    var steps: [Step]
    var source: Source = .hook
    /// Full paths it edited, with the last time (logs only; for overlaps).
    var editedPaths: [String: Date] = [:]
    /// The underlying agent transcript id when a host such as T3 knows it.
    /// Used only to avoid counting the same session twice; never shown.
    var nativeSessionID: String? = nil

    /// Where the lap came from: the hook's database, or the agent's own log.
    enum Source: String, Sendable { case hook, log }

    var project: String { URL(fileURLWithPath: repoPath).lastPathComponent }
}

/// Laps on disk, in SQLite (the system library). Everything is redacted
/// before it gets here, and the file is readable only by this user.
actor LapRecorder {
    static var defaultURL: URL {
        AppRuntime.home.appendingPathComponent(".notchagent/data.db")
    }

    /// The SQLite handle is opened with FULLMUTEX and is only dereferenced from
    /// this actor. Ownership moves into this box so end-of-life closing is the
    /// box's concern, never a nonisolated actor `deinit` touching raw state.
    private final class SQLiteHandle: @unchecked Sendable {
        let pointer: OpaquePointer
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { sqlite3_close(pointer) }
    }

    private var db: SQLiteHandle?
    let url: URL

    init(url: URL = LapRecorder.defaultURL) {
        self.url = url
    }

    private func open() -> OpaquePointer? {
        if let db { return db.pointer }
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            return nil
        }
        chmod(url.path, 0o600)
        db = SQLiteHandle(handle)
        exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS sessions(
            id TEXT PRIMARY KEY, agent_type TEXT NOT NULL, repo TEXT NOT NULL, task TEXT,
            started_at REAL NOT NULL, ended_at REAL NOT NULL, agent_seconds REAL NOT NULL DEFAULT 0,
            hands_on_seconds REAL NOT NULL DEFAULT 0, step_ins INTEGER NOT NULL DEFAULT 0,
            files_modified INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS steps(
            session_id TEXT NOT NULL, step_id INTEGER NOT NULL, kind TEXT NOT NULL, text TEXT NOT NULL,
            at REAL NOT NULL, exit_code INTEGER, PRIMARY KEY(session_id, step_id));
        CREATE TABLE IF NOT EXISTS commits(
            session_id TEXT NOT NULL, hash TEXT NOT NULL, at REAL NOT NULL, PRIMARY KEY(session_id, hash));
        CREATE INDEX IF NOT EXISTS sessions_ended ON sessions(ended_at);
        """)
        for suffix in ["-wal", "-shm"] { chmod(url.path + suffix, 0o600) }
        return handle
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db.pointer, sql, nil, nil, nil) == SQLITE_OK
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func run(_ sql: String, _ bind: (OpaquePointer) -> Void) {
        guard let db = open() else { return }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        sqlite3_step(statement)
    }

    private func text(_ statement: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(statement, index, value, -1, Self.transient) } else { sqlite3_bind_null(statement, index) }
    }

    /// Writes a session and any steps not stored yet.
    func save(_ session: HookSession) {
        guard open() != nil else { return }
        exec("BEGIN")
        run("""
        INSERT INTO sessions(id, agent_type, repo, task, started_at, ended_at, agent_seconds, hands_on_seconds, step_ins, files_modified)
        VALUES(?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET task=excluded.task, ended_at=excluded.ended_at, agent_seconds=excluded.agent_seconds,
            hands_on_seconds=excluded.hands_on_seconds, step_ins=excluded.step_ins, files_modified=excluded.files_modified
        """) { s in
            text(s, 1, session.id); text(s, 2, session.kind.rawValue); text(s, 3, session.repoPath)
            text(s, 4, session.task.map(SecretRedactor.redact))
            sqlite3_bind_double(s, 5, session.startedAt.timeIntervalSince1970)
            sqlite3_bind_double(s, 6, session.lastEventAt.timeIntervalSince1970)
            sqlite3_bind_double(s, 7, session.agentSeconds)
            sqlite3_bind_double(s, 8, session.handsOnSeconds)
            sqlite3_bind_int(s, 9, Int32(session.stepIns))
            sqlite3_bind_int(s, 10, Int32(session.editedFiles.count))
        }
        for step in session.steps {
            run("INSERT OR IGNORE INTO steps(session_id, step_id, kind, text, at, exit_code) VALUES(?,?,?,?,?,?)") { s in
                text(s, 1, session.id)
                sqlite3_bind_int64(s, 2, Int64(step.id))
                text(s, 3, step.kind.rawValue)
                text(s, 4, SecretRedactor.redact(step.text))
                sqlite3_bind_double(s, 5, step.date.timeIntervalSince1970)
                if let code = step.exitCode { sqlite3_bind_int(s, 6, Int32(code)) } else { sqlite3_bind_null(s, 6) }
            }
        }
        for commit in session.commitHashes {
            run("INSERT OR IGNORE INTO commits(session_id, hash, at) VALUES(?,?,?)") { s in
                text(s, 1, session.id); text(s, 2, commit.hash)
                sqlite3_bind_double(s, 3, commit.date.timeIntervalSince1970)
            }
        }
        exec("COMMIT")
    }

    /// Laps that were active at or after `since`, oldest first.
    func laps(since: Date) -> [Lap] {
        guard let db = open() else { return [] }
        var laps: [Lap] = []
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, """
        SELECT id, agent_type, repo, task, started_at, ended_at, agent_seconds, hands_on_seconds, step_ins, files_modified
        FROM sessions WHERE ended_at >= ? ORDER BY started_at
        """, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        sqlite3_bind_double(statement, 1, since.timeIntervalSince1970)
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = column(statement, 0) ?? ""
            laps.append(Lap(
                id: id,
                kind: AgentKind(lenient: column(statement, 1)),
                repoPath: column(statement, 2) ?? "",
                task: column(statement, 3),
                startedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4)),
                endedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                agentSeconds: sqlite3_column_double(statement, 6),
                handsOnSeconds: sqlite3_column_double(statement, 7),
                stepIns: Int(sqlite3_column_int(statement, 8)),
                commits: [],
                filesModified: Int(sqlite3_column_int(statement, 9)),
                steps: []
            ))
        }
        sqlite3_finalize(statement)
        for index in laps.indices {
            laps[index].steps = steps(for: laps[index].id)
            laps[index].commits = commits(for: laps[index].id)
        }
        return laps
    }

    private func steps(for id: String) -> [Lap.Step] {
        guard let db = open() else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT kind, text, at, exit_code FROM steps WHERE session_id = ? ORDER BY at, step_id", -1, &statement, nil) == SQLITE_OK,
              let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        text(statement, 1, id)
        var result: [Lap.Step] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append(Lap.Step(
                kind: ReplayStep.Kind(rawValue: column(statement, 0) ?? "") ?? .other,
                text: column(statement, 1) ?? "",
                date: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
                exitCode: sqlite3_column_type(statement, 3) == SQLITE_NULL ? nil : Int(sqlite3_column_int(statement, 3))
            ))
        }
        return result
    }

    private func commits(for id: String) -> [String] {
        guard let db = open() else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT hash FROM commits WHERE session_id = ? ORDER BY at", -1, &statement, nil) == SQLITE_OK,
              let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        text(statement, 1, id)
        var result: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW { if let hash = column(statement, 0) { result.append(hash) } }
        return result
    }

    private func column(_ statement: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_text(statement, index).map { String(cString: $0) }
    }

    /// Deletes every lap. The file stays, empty.
    func clear() {
        guard open() != nil else { return }
        exec("DELETE FROM steps; DELETE FROM commits; DELETE FROM sessions;")
    }
}
