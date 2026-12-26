import Darwin
import Foundation
import os

/// Reads what Claude Code, Codex and T3 Code record about their sessions.
/// Read-only: files are opened for reading, and T3's database is opened
/// read-only so committed WAL updates remain visible without writing the database.
actor AgentActivityReader {
    /// A Codex session has no process record, so one counts as around until
    /// its log has been quiet this long.
    static let codexQuietLimit: TimeInterval = 15 * 60
    static let tailBytes = 2_000_000
    static let longestLine = 512_000

    struct Digest {
        var task: String?
        var activity: String?
        var isWorking = false
        var statusSince: Date?
        var startedAt: Date?
        var project: String?
        var cwd: String?
        var recentSteps: [ReplayStep] = []
        var lastReply: String?
    }

    struct ClaudeRecord: Decodable {
        let pid: Int32
        let sessionId: String
        let cwd: String
        let startedAt: Double
        let status: String?
        let statusUpdatedAt: Double?
        let name: String?
    }

    var grokReadAt: Date?
    var grokCache: [AgentSession] = []
    var processScanner = ProcessAgentScanner()
    let home: URL
    let isAlive: @Sendable (Int32) -> Bool
    /// Parsed transcript digests, keyed by file. Every entry carries the scan
    /// pass that last read it: a session that ended is no longer scanned, so
    /// its digest is dropped at the end of that pass instead of being kept for
    /// the life of the app. Disk remains the source of truth, so a session
    /// that reappears is simply parsed again.
    var cache: [URL: (modified: Date, digest: Digest, generation: UInt64)] = [:]
    var cacheGeneration: UInt64 = 0
    /// Test/diagnostic read of how many transcripts the digest cache retains.
    var cachedTranscriptCount: Int { cache.count }
    var transcriptParseCountForTesting = 0
    /// Provider reads run in parallel; their caches still need one owner.
    /// Boxed in a class so `nonisolated` readers can share it under its lock.
    final class StoreCaches: @unchecked Sendable {
        let lock = NSLock()
        var stores: [AgentSession.Tool: (stamp: Date, rows: [[String: Any]], readAt: Date)] = [:]
        var t3: (modified: Date, walModified: Date?, runs: [T3Run])?
    }
    let caches = StoreCaches()

    init(
        home: URL = AppRuntime.home,
        isAlive: @escaping @Sendable (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }
    ) {
        self.home = home
        self.isAlive = isAlive
    }

    /// Working first, then whichever changed most recently.
    func sessions(now: Date, pageVisible: Bool = false, tools: Set<AgentSession.Tool> = Set(AgentSession.Tool.allCases)) -> [AgentSession] {
        // One pass, one generation: whatever this scan reads is kept, and
        // transcripts of sessions that ended (or aged out) are released when it
        // returns. A synchronous actor method, so passes never interleave.
        cacheGeneration &+= 1
        defer { pruneTranscriptCache() }
        var grok: [AgentSession] = []
        if !AppRuntime.isIsolated, tools.contains(.grok), home == AppRuntime.home {
            let interval: TimeInterval = grokCache.contains(where: \.isWorking) ? 10 : 60
            if pageVisible || grokReadAt == nil || now.timeIntervalSince(grokReadAt!) >= interval {
                grokCache = GrokAgentReader.sessions()
                grokReadAt = now
            }
            grok = grokCache
        }
        var observed: [AgentSession] = []
        if !AppRuntime.isIsolated, home == AppRuntime.home, !tools.isDisjoint(with: [.gemini, .cursor, .copilot]) {
            observed = processScanner.sessions(from: ProcessAgentScanner.liveProcesses(), now: now, tools: tools)
        }
        // Every store read is its own sqlite3 subprocess; reading them one
        // after another stacks their wall time on a poll that runs every few
        // seconds while agents are visible. Read them in parallel — the
        // subprocess is the slow part, not the row-to-session mapping.
        let storeTools = Self.storeProviders.keys.filter(tools.contains)
        let wantT3 = tools.contains(.t3)
        let storeResultsLock = OSAllocatedUnfairLock(initialState: [[AgentSession]](repeating: [], count: storeTools.count + (wantT3 ? 1 : 0)))
        DispatchQueue.concurrentPerform(iterations: storeTools.count + (wantT3 ? 1 : 0)) { index in
            let result: [AgentSession]
            if index < storeTools.count {
                result = storeSessions(storeTools[index], now: now)
            } else {
                result = t3Sessions(now: now)
            }
            storeResultsLock.withLock { $0[index] = result }
        }
        var storeResults = storeResultsLock.withLock { $0 }
        let t3 = wantT3 ? storeResults.removeLast() : []
        let stores = storeResults.flatMap { $0 }
        let hidden = LapPrivacy.hiddenFolders()
        return Self.uniqueSessions(observed + stores + (tools.contains(.claude) ? claudeSessions() : []) + (tools.contains(.codex) ? codexSessions(now: now) : []) + t3 + grok).filter { session in session.repoPath.map { !LapPrivacy.isHidden($0, hidden: hidden) } ?? true }.sorted {
            if $0.isWorking != $1.isWorking { return $0.isWorking }
            if $0.statusSince != $1.statusSince { return $0.statusSince > $1.statusSince }
            return $0.id < $1.id
        }
    }

    /// A provider that keeps its sessions in SQLite. Recognising a new one is
    /// an `AgentSession.Tool` case, an entry here, a visibility key, an id
    /// prefix and an icon — nothing else in the monitor needs to know.
    struct StoreProvider: Sendable {
        let database: @Sendable (_ home: URL) -> URL
        /// How long a "working" mark may go stale before the session counts as
        /// quiet; also widens the query horizon so an open turn isn't missed.
        let staleAfter: TimeInterval
        let query: @Sendable (_ since: Date) -> String
        let sessions: @Sendable (_ rows: [[String: Any]], _ now: Date, _ doneFor: TimeInterval, _ home: URL, _ isAlive: @Sendable (Int32) -> Bool, _ procStarted: @Sendable (Int32) -> Date?) -> [AgentSession]
    }

    static let storeProviders: [AgentSession.Tool: StoreProvider] = [
        .opencode: StoreProvider(
            database: { home in OpenCodeReader.database(home: home) },
            staleAfter: OpenCodeReader.staleAfter,
            query: { since in OpenCodeReader.query(since: since) },
            sessions: { rows, now, doneFor, _, _, _ in OpenCodeReader.sessions(rows: rows, now: now, doneFor: doneFor) }),
        .antigravity: StoreProvider(
            database: { home in AntigravityReader.database(home: home) },
            staleAfter: AntigravityReader.staleAfter,
            query: { since in AntigravityReader.query(since: since) },
            sessions: { rows, now, doneFor, _, _, _ in AntigravityReader.sessions(rows: rows, now: now, doneFor: doneFor) }),
        .devin: StoreProvider(
            database: { home in DevinAgentReader.database(home: home) },
            // Lock pids and live rows are hard signals; no stale timeout.
            staleAfter: 15 * 60,
            query: { since in DevinAgentReader.query(since: since) },
            sessions: { rows, now, doneFor, home, isAlive, procStarted in
                DevinAgentReader.sessions(rows: rows, now: now, doneFor: doneFor, home: home, isAlive: isAlive, procStarted: procStarted)
            }),
    ]

    /// Re-read only when the store's file (or its WAL) changes, or after a
    /// minute so "done" can expire.
    private nonisolated func storeSessions(_ tool: AgentSession.Tool, now: Date) -> [AgentSession] {
        guard let provider = Self.storeProviders[tool] else { return [] }
        let database = provider.database(home)
        guard let stamp = SQLiteJSON.stamp(database) else { return [] }
        let horizon = Self.storeProviders.values.reduce(Self.codexQuietLimit) { max($0, $1.staleAfter) }
        let since = now.addingTimeInterval(-horizon)
        let rows: [[String: Any]]
        caches.lock.lock()
        let cached = caches.stores[tool]
        caches.lock.unlock()
        if let cached, cached.stamp == stamp, now.timeIntervalSince(cached.readAt) < 60 {
            rows = cached.rows
        } else {
            // Slow part outside the lock, so parallel providers don't queue.
            rows = SQLiteJSON.rows(database, provider.query(since))
            caches.lock.lock()
            caches.stores[tool] = (stamp, rows, now)
            caches.lock.unlock()
        }
        return provider.sessions(rows, now, Self.codexQuietLimit, home, isAlive, Self.processStarted)
    }

    /// When a process began, or nil when it can't be read. A provider with
    /// pid-keyed liveness (Devin's lock files) uses this to tell the session's
    /// real owner from a process that recycled the dead owner's pid number.
    static let processStarted: @Sendable (Int32) -> Date? = { pid in
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    /// A T3 run and its provider rollout are one logical agent. Only dedupe
    /// when the provider's native identity is explicitly recorded by T3.
    static func uniqueSessions(_ sessions: [AgentSession]) -> [AgentSession] {
        let managed = Set(sessions.filter { $0.tool == .t3 }.compactMap(\.nativeSessionID))
        return sessions.filter { $0.tool == .t3 || $0.nativeSessionID.map { !managed.contains($0) } ?? true }
    }

}
