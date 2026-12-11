import Darwin
import Foundation

/// Publishes the running agents. Reading happens on `AgentActivityReader`, off
/// the UI. One loop polls for the whole app: quickly while the Agents page is
/// open or something is working, and less and less often when nothing is.
@MainActor
final class AgentMonitor: ObservableObject {
    static let shared = AgentMonitor()

    @Published var sessions: [AgentSession] = []
    /// False only until the first reader pass lands, so the page can say it is
    /// scanning instead of flashing an empty state and then replacing it.
    @Published var hasCompletedInitialScan = false
    /// Changes only when the count or the lead task does, so the pill and
    /// menu bar don't redraw on every poll.
    @Published var summary: AgentSummary?

    /// Set by the Agents page while it is on screen.
    var isPageVisible = false {
        didSet { if isPageVisible, !oldValue { pollNow() } }
    }

    let defaults: UserDefaults
    var enabledTools: Set<AgentSession.Tool>
    let reader: AgentActivityReader
    var previewMode = false
    var loop: Task<Void, Never>?
    var pause: Task<Void, Never>?
    var quietPolls = 0
    var announcer = AgentAnnouncer()
    var hasLoaded = false

    init(reader: AgentActivityReader = AgentActivityReader(), defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        self.enabledTools = AgentVisibility.enabled(in: defaults)
        self.reader = reader
    }

    func refresh() async {
        guard !previewMode else { return }
        let latest = await reader.sessions(now: Date(), pageVisible: isPageVisible, tools: enabledTools)
        guard !Task.isCancelled else { return }
        apply(latest)
    }

    /// Takes a fresh reading, and says so on the pill when an agent finishes.
    func apply(_ incoming: [AgentSession], announce: Bool = true) {
        let latest = incoming.filter { enabledTools.contains($0.tool) }
        let finished = hasLoaded ? Self.finished(from: sessions, to: latest) : []
        // Every waiting session, not only the ones that just started waiting:
        // when two start waiting in one poll, the second gets its turn on the
        // next poll. The announcer's per-agent clock keeps repeats off the pill.
        let waiting = latest.filter { $0.waitingFor != nil }
        if !hasLoaded { announcer.markWaiting(waiting, now: Date()) }
        hasLoaded = true
        if !hasCompletedInitialScan { hasCompletedInitialScan = true }
        if latest != sessions { sessions = latest }
        let newSummary = AgentSummary(latest)
        if newSummary != summary { summary = newSummary }
        quietPolls = latest.isEmpty ? quietPolls + 1 : 0
        guard announce else { return }
        // Needing you outranks finishing; either reads for three seconds with
        // the agent's own icon ("Claude needs you", "Codex done"). The
        // announcer keeps short runs and flapping states off the pill.
        switch announcer.next(finished: finished, waiting: waiting, now: Date()) {
        case .needsYou(let asking):
            let tool = asking.via ?? asking.tool
            LiveActivityCenter.shared.post(
                "agents", symbol: "hand.raised.fill", tint: "#FF9F0A",
                title: "\(AgentNames.short(tool.rawValue)) needs you", detail: asking.project, tool: tool.rawValue, duration: 3
            )
        case .done(let done, let others):
            let tool = done.via ?? done.tool
            let name = AgentNames.short(tool.rawValue)
            LiveActivityCenter.shared.post(
                "agents", symbol: "checkmark.circle.fill", tint: "#34D399",
                title: others == 0 ? "\(name) done" : "\(name) + \(others) done", detail: done.project, tool: tool.rawValue, duration: 3
            )
        case nil:
            break
        }
    }

    /// Sessions that were working and have now stopped, or gone.
    static func finished(from old: [AgentSession], to new: [AgentSession]) -> [AgentSession] {
        let stillWorking = Set(new.filter(\.isWorking).map(\.id))
        return old.filter { $0.isWorking && !stillWorking.contains($0.id) }
    }

    /// Seconds until the next reading. Nothing running backs off to a minute.
    static func pollInterval(working: Int, idle: Int, pageVisible: Bool, quietPolls: Int) -> TimeInterval {
        if pageVisible { return 3 }
        if working > 0 { return 10 }
        if idle > 0 { return 30 }
        return min(60, 20 + 10 * Double(max(0, quietPolls - 1)))
    }

    func startBackgroundPolling() {
        guard loop == nil, !previewMode, !enabledTools.isEmpty else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let working = self.sessions.filter(\.isWorking).count
                let delay = Self.pollInterval(
                    working: working, idle: self.sessions.count - working,
                    pageVisible: self.isPageVisible, quietPolls: self.quietPolls
                )
                let pause = Task<Void, Never> { try? await Task.sleep(for: .seconds(delay)) }
                self.pause = pause
                _ = await pause.value
            }
        }
    }

    func settingsChanged() {
        let next = AgentVisibility.enabled(in: defaults)
        guard next != enabledTools, !previewMode else { return }
        enabledTools = next
        apply(sessions, announce: false)
        if next.isEmpty { stopBackgroundPolling() }
        else if loop == nil { startBackgroundPolling() }
        else { pollNow() }
    }

    func stopBackgroundPolling() {
        loop?.cancel()
        pause?.cancel()
        loop = nil
    }

    /// Cuts the current wait short, for when the page opens.
    func pollNow() {
        pause?.cancel()
        if loop == nil { Task { await refresh() } }
    }

    func seedForPreview(_ items: [AgentSession]) {
        previewMode = true
        sessions = items
        summary = AgentSummary(items)
        hasCompletedInitialScan = true
    }
}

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
        var storeResults = [[AgentSession]](repeating: [], count: storeTools.count + (wantT3 ? 1 : 0))
        DispatchQueue.concurrentPerform(iterations: storeResults.count) { index in
            if index < storeTools.count {
                storeResults[index] = storeSessions(storeTools[index], now: now)
            } else {
                storeResults[index] = t3Sessions(now: now)
            }
        }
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
    struct StoreProvider {
        let database: (_ home: URL) -> URL
        /// How long a "working" mark may go stale before the session counts as
        /// quiet; also widens the query horizon so an open turn isn't missed.
        let staleAfter: TimeInterval
        let query: (_ since: Date) -> String
        let sessions: (_ rows: [[String: Any]], _ now: Date, _ doneFor: TimeInterval, _ home: URL, _ isAlive: @Sendable (Int32) -> Bool, _ procStarted: @Sendable (Int32) -> Date?) -> [AgentSession]
    }

    static let storeProviders: [AgentSession.Tool: StoreProvider] = [
        .opencode: StoreProvider(
            database: OpenCodeReader.database,
            staleAfter: OpenCodeReader.staleAfter,
            query: OpenCodeReader.query,
            sessions: { rows, now, doneFor, _, _, _ in OpenCodeReader.sessions(rows: rows, now: now, doneFor: doneFor) }),
        .antigravity: StoreProvider(
            database: AntigravityReader.database,
            staleAfter: AntigravityReader.staleAfter,
            query: AntigravityReader.query,
            sessions: { rows, now, doneFor, _, _, _ in AntigravityReader.sessions(rows: rows, now: now, doneFor: doneFor) }),
        .devin: StoreProvider(
            database: DevinAgentReader.database,
            // Lock pids and live rows are hard signals; no stale timeout.
            staleAfter: 15 * 60,
            query: DevinAgentReader.query,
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

    // MARK: Claude Code

}


