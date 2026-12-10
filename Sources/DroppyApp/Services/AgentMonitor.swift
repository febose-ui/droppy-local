import Darwin
import Foundation

/// One coding agent on this Mac, as its own records describe it.
struct AgentSession: Identifiable, Equatable, Sendable {
    enum Tool: String, Sendable, CaseIterable {
        case claude = "Claude Code"
        case codex = "Codex"
        case t3 = "T3 Code"
        case grok = "Grok Bot"
        case gemini = "Gemini CLI"
        case cursor = "Cursor Agent"
        case copilot = "Copilot CLI"
        case opencode = "OpenCode"
        case antigravity = "Antigravity"
        case devin = "Devin"

        /// Seen from outside only: no hook, so no approve or steer.
        var isObserveOnly: Bool { [.gemini, .cursor, .copilot, .opencode, .antigravity, .devin].contains(self) }

        var idPrefix: String {
            switch self {
            case .claude: "claude"
            case .codex: "codex"
            case .t3: "t3"
            case .grok: "grok"
            case .gemini: "gemini"
            case .cursor: "cursor"
            case .copilot: "copilot"
            case .opencode: "opencode"
            case .antigravity: "antigravity"
            case .devin: "devin"
            }
        }
    }

    let id: String
    let tool: Tool
    let project: String
    /// The latest thing it was asked to do.
    let task: String
    /// What it's doing this moment. Only known while working.
    let activity: String?
    let isWorking: Bool
    let startedAt: Date
    /// When it last started working, or last went idle.
    let statusSince: Date
    var nativeSessionID: String? = nil
    var processID: Int32? = nil
    /// Its last run ended in failure (T3 Code records this).
    var failed: Bool = false
    /// Its last run was interrupted or cancelled rather than finished.
    var stopped: Bool = false
    /// The folder it works in, when its record says.
    var repoPath: String? = nil
    /// The agent doing the work when another app hosts it: T3 Code runs
    /// Claude, Codex, OpenCode or Antigravity underneath.
    var via: Tool? = nil
    /// Its host is waiting on you: "needs your approval", "has a question".
    var waitingFor: String? = nil
    /// When it last did anything (a step, a reply), for telling stuck from busy.
    var lastActivityAt: Date? = nil
    /// Its current turn is a command that is still running. No hook events or
    /// transcript updates arrive while it runs, so it must not read as Stuck.
    var isRunningCommand = false
    /// Recent steps parsed from the agent's transcript or store when unhooked.
    var recentSteps: [ReplayStep] = []
    /// Concise snippet of the agent's newest reply, when available.
    var lastReply: String? = nil
}

/// What the closed pill and the menu bar say: how many are working, and the
/// one that changed most recently.
struct AgentSummary: Equatable {
    let working: Int
    let tool: AgentSession.Tool
    let project: String
    let task: String

    init?(_ sessions: [AgentSession]) {
        let working = sessions.filter(\.isWorking)
        guard let lead = working.first else { return nil }
        self.working = working.count
        tool = lead.tool
        project = lead.project
        task = lead.task.isEmpty ? (lead.activity ?? "Working") : lead.task
    }
}

/// Publishes the running agents. Reading happens on `AgentActivityReader`, off
/// the UI. One loop polls for the whole app: quickly while the Agents page is
/// open or something is working, and less and less often when nothing is.
@MainActor
final class AgentMonitor: ObservableObject {
    static let shared = AgentMonitor()

    @Published private(set) var sessions: [AgentSession] = []
    /// Changes only when the count or the lead task does, so the pill and
    /// menu bar don't redraw on every poll.
    @Published private(set) var summary: AgentSummary?

    /// Set by the Agents page while it is on screen.
    var isPageVisible = false {
        didSet { if isPageVisible, !oldValue { pollNow() } }
    }

    private let defaults: UserDefaults
    private var enabledTools: Set<AgentSession.Tool>
    private let reader: AgentActivityReader
    private var previewMode = false
    private var loop: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var quietPolls = 0
    private var announcer = AgentAnnouncer()
    private var hasLoaded = false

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
    private func pollNow() {
        pause?.cancel()
        if loop == nil { Task { await refresh() } }
    }

    func seedForPreview(_ items: [AgentSession]) {
        previewMode = true
        sessions = items
        summary = AgentSummary(items)
    }
}

/// Reads what Claude Code, Codex and T3 Code record about their sessions.
/// Read-only: files are opened for reading, and T3's database is opened
/// read-only so committed WAL updates remain visible without writing the database.
actor AgentActivityReader {
    /// A Codex session has no process record, so one counts as around until
    /// its log has been quiet this long.
    private static let codexQuietLimit: TimeInterval = 15 * 60
    private static let tailBytes = 2_000_000
    private static let longestLine = 512_000

    private struct Digest {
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

    private struct ClaudeRecord: Decodable {
        let pid: Int32
        let sessionId: String
        let cwd: String
        let startedAt: Double
        let status: String?
        let statusUpdatedAt: Double?
        let name: String?
    }

    private var grokReadAt: Date?
    private var grokCache: [AgentSession] = []
    private var processScanner = ProcessAgentScanner()
    private let home: URL
    private let isAlive: @Sendable (Int32) -> Bool
    private var cache: [URL: (modified: Date, digest: Digest)] = [:]
    /// Provider reads run in parallel; their caches still need one owner.
    /// Boxed in a class so `nonisolated` readers can share it under its lock.
    private final class StoreCaches: @unchecked Sendable {
        let lock = NSLock()
        var stores: [AgentSession.Tool: (stamp: Date, rows: [[String: Any]], readAt: Date)] = [:]
        var t3: (modified: Date, walModified: Date?, runs: [T3Run])?
    }
    private let caches = StoreCaches()

    init(
        home: URL = AppRuntime.home,
        isAlive: @escaping @Sendable (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }
    ) {
        self.home = home
        self.isAlive = isAlive
    }

    /// Working first, then whichever changed most recently.
    func sessions(now: Date, pageVisible: Bool = false, tools: Set<AgentSession.Tool> = Set(AgentSession.Tool.allCases)) -> [AgentSession] {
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
    private struct StoreProvider {
        let database: (_ home: URL) -> URL
        /// How long a "working" mark may go stale before the session counts as
        /// quiet; also widens the query horizon so an open turn isn't missed.
        let staleAfter: TimeInterval
        let query: (_ since: Date) -> String
        let sessions: (_ rows: [[String: Any]], _ now: Date, _ doneFor: TimeInterval, _ home: URL, _ isAlive: @Sendable (Int32) -> Bool, _ procStarted: @Sendable (Int32) -> Date?) -> [AgentSession]
    }

    private static let storeProviders: [AgentSession.Tool: StoreProvider] = [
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
    private static let processStarted: @Sendable (Int32) -> Date? = { pid in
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

    private func claudeSessions() -> [AgentSession] {
        ClaudeRoots.all(home: home).flatMap { claudeSessions(root: $0) }
    }

    private func claudeSessions(root: URL) -> [AgentSession] {
        let folder = root.appendingPathComponent("sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { file -> AgentSession? in
                guard let data = try? Data(contentsOf: file),
                      let record = try? decoder.decode(ClaudeRecord.self, from: data),
                      isAlive(record.pid) else { return nil }

                let folderName = String(record.cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" })
                let transcript = root.appendingPathComponent("projects/\(folderName)/\(record.sessionId).jsonl")
                let digest = self.digest(of: transcript, using: Self.readClaudeTail)
                let isWorking = record.status == "busy"
                let startedAt = Date(timeIntervalSince1970: record.startedAt / 1000)

                return AgentSession(
                    id: "claude-\(record.sessionId)",
                    tool: .claude,
                    project: Self.projectName(record.cwd),
                    task: digest.task ?? record.name ?? "Working in \(Self.projectName(record.cwd))",
                    activity: isWorking ? digest.activity : nil,
                    isWorking: isWorking,
                    startedAt: startedAt,
                    statusSince: record.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? startedAt,
                    nativeSessionID: record.sessionId.lowercased(),
                    processID: record.pid,
                    repoPath: record.cwd,
                    recentSteps: digest.recentSteps,
                    lastReply: digest.lastReply
                )
            }
    }

    private static func readClaudeTail(_ tail: TailBuffer) -> Digest {
        var digest = Digest()
        // A short nudge ("continue") is kept only if no real request is found.
        var followUp: String?
        var collected: [(ReplayStep.Kind, String, Date?)] = []
        let stepLimit = 6
        tail.forEachLineReversed { slice in
            if digest.task != nil, digest.activity != nil, digest.lastReply != nil, collected.count >= stepLimit { return false }
            guard let object = json(slice) else { return true }
            let timestamp = date(object["timestamp"])
            switch object["type"] as? String {
            case "last-prompt" where digest.task == nil:
                if let prompt = (object["lastPrompt"] as? String).flatMap(cleanPrompt) {
                    if isFollowUp(prompt) { followUp = followUp ?? prompt } else { digest.task = prompt }
                }
            case "user":
                let text = claudeUserText(object["message"])
                if let prompt = text.flatMap(cleanPrompt) {
                    if digest.task == nil {
                        if isFollowUp(prompt) { followUp = followUp ?? prompt } else { digest.task = prompt }
                    }
                    if collected.count < stepLimit {
                        collected.append((.prompt, "You asked: \(SecretRedactor.redact(String(prompt.prefix(120))))", timestamp))
                    }
                }
            case "assistant":
                let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                for block in content.reversed() {
                    let blockType = block["type"] as? String
                    if blockType == "tool_use", let name = block["name"] as? String {
                        let input = block["input"] as? [String: Any] ?? [:]
                        if digest.activity == nil {
                            digest.activity = describe(tool: name, input: input)
                        }
                        if collected.count < stepLimit, let step = claudeStep(tool: name, input: input) {
                            collected.append((step.0, step.1, timestamp))
                        }
                    } else if blockType == "text", digest.lastReply == nil,
                              let reply = (block["text"] as? String).flatMap({ cleanReply($0) }) {
                        digest.lastReply = reply
                    }
                }
            default:
                break
            }
            return true
        }
        if digest.task == nil { digest.task = followUp }
        digest.recentSteps = Self.finalizeSteps(collected)
        return digest
    }

    private static func claudeUserText(_ rawMessage: Any?) -> String? {
        guard let message = rawMessage as? [String: Any] else { return nil }
        if let text = message["content"] as? String { return text }
        if let blocks = message["content"] as? [[String: Any]] {
            return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
        }
        return nil
    }

    private static func claudeStep(tool: String, input: [String: Any]) -> (ReplayStep.Kind, String)? {
        let file = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Bash":
            if let description = (input["description"] as? String).flatMap({ cleanReply($0, limit: 90) }) {
                return (.ran, description)
            }
            if let command = (input["command"] as? String).flatMap(T3Step.commandWords) {
                return (.ran, "Ran \(command)")
            }
            return (.ran, "Ran a command")
        case "Edit", "Write", "MultiEdit", "NotebookEdit":
            return (.edit, file.map { "Edited \($0)" } ?? "Edited a file")
        case "Read":
            return (.read, file.map { "Read \($0)" } ?? "Read a file")
        case "Grep", "Glob":
            return (.read, "Searched the code")
        case "WebFetch", "WebSearch":
            return (.other, "Looked something up online")
        case "Agent", "Task":
            return (.other, "Ran a helper agent")
        default:
            let short = tool.components(separatedBy: "__").last ?? tool
            return (.other, "Used \(short.replacingOccurrences(of: "_", with: " "))")
        }
    }

    private static func describe(tool: String, input: [String: Any]) -> String {
        let file = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Bash": return (input["description"] as? String) ?? "Running a command"
        case "Edit", "Write", "NotebookEdit": return file.map { "Editing \($0)" } ?? "Editing a file"
        case "Read": return file.map { "Reading \($0)" } ?? "Reading a file"
        case "Grep", "Glob": return "Searching the code"
        case "WebFetch", "WebSearch": return "Looking something up online"
        case "Agent", "Task": return "Running a helper agent"
        default:
            let short = tool.components(separatedBy: "__").last ?? tool
            return "Using \(short.replacingOccurrences(of: "_", with: " "))"
        }
    }

    // MARK: Codex

    private func codexSessions(now: Date) -> [AgentSession] {
        let calendar = Calendar.current
        let days = [now, calendar.date(byAdding: .day, value: -1, to: now) ?? now].map { calendar.dateComponents([.year, .month, .day], from: $0) }
        let folders = days.map { parts in
            home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
        }

        return folders.flatMap { folder -> [AgentSession] in
            let keys: [URLResourceKey] = [.contentModificationDateKey]
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
            return files.compactMap { file -> AgentSession? in
                guard file.pathExtension == "jsonl",
                      let modified = try? file.resourceValues(forKeys: Set(keys)).contentModificationDate,
                      now.timeIntervalSince(modified) < Self.codexQuietLimit else { return nil }

                var digest = self.digest(of: file, knownModified: modified, using: Self.readCodexTail)
                if digest.project == nil || digest.startedAt == nil || digest.cwd == nil { fillCodexHeader(of: file, into: &digest) }
                let project = digest.project ?? "Codex"
                let startedAt = digest.startedAt ?? modified

                return AgentSession(
                    id: "codex-\(file.deletingPathExtension().lastPathComponent)",
                    tool: .codex,
                    project: project,
                    task: digest.task ?? "Working in \(project)",
                    activity: digest.isWorking ? digest.activity : nil,
                    isWorking: digest.isWorking,
                    startedAt: startedAt,
                    statusSince: digest.statusSince ?? modified,
                    nativeSessionID: UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.suffix(36)))?.uuidString.lowercased(),
                    repoPath: digest.cwd,
                    recentSteps: digest.recentSteps,
                    lastReply: digest.lastReply
                )
            }
        }
    }

    private static func readCodexTail(_ tail: TailBuffer) -> Digest {
        var digest = Digest()
        var foundStatus = false
        var collected: [(ReplayStep.Kind, String, Date?)] = []
        let stepLimit = 6
        tail.forEachLineReversed { slice in
            if foundStatus, digest.task != nil, digest.activity != nil, digest.lastReply != nil, collected.count >= stepLimit { return false }
            guard let object = json(slice), let payload = object["payload"] as? [String: Any] else { return true }
            let timestamp = date(object["timestamp"])
            switch (object["type"] as? String, payload["type"] as? String) {
            case ("event_msg", "task_started"?) where !foundStatus:
                foundStatus = true
                digest.isWorking = true
                digest.statusSince = timestamp
            case ("event_msg", "task_complete"?) where !foundStatus, ("event_msg", "turn_aborted"?) where !foundStatus:
                foundStatus = true
                digest.statusSince = timestamp
            case ("event_msg", "agent_message"?):
                if digest.lastReply == nil, let message = (payload["message"] as? String).flatMap({ cleanReply($0) }) {
                    digest.lastReply = message
                }
            case ("response_item", "message"?) where payload["role"] as? String == "user":
                let content = payload["content"] as? [[String: Any]] ?? []
                if let prompt = content.compactMap({ $0["text"] as? String }).compactMap(cleanPrompt).last {
                    if digest.task == nil { digest.task = prompt }
                    if collected.count < stepLimit {
                        collected.append((.prompt, "You asked: \(SecretRedactor.redact(String(prompt.prefix(120))))", timestamp))
                    }
                }
            case ("response_item", "message"?) where payload["role"] as? String == "assistant":
                if digest.lastReply == nil {
                    let content = payload["content"] as? [[String: Any]] ?? []
                    let text = content.compactMap { $0["text"] as? String }.joined(separator: " ")
                    digest.lastReply = cleanReply(text)
                }
            case ("response_item", "custom_tool_call"?), ("response_item", "function_call"?):
                let name = payload["name"] as? String ?? ""
                let args = codexArguments(payload)
                if digest.activity == nil {
                    digest.activity = describeCodex(tool: name, args: args)
                }
                if collected.count < stepLimit, let step = codexStep(tool: name, args: args) {
                    collected.append((step.0, step.1, timestamp))
                }
            default:
                break
            }
            return true
        }
        digest.recentSteps = Self.finalizeSteps(collected)
        return digest
    }

    private static func codexArguments(_ payload: [String: Any]) -> [String: Any] {
        if let dict = payload["arguments"] as? [String: Any] { return dict }
        if let raw = (payload["arguments"] as? String) ?? (payload["input"] as? String),
           let data = raw.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return dict
        }
        return [:]
    }

    private static func codexStep(tool: String, args: [String: Any]) -> (ReplayStep.Kind, String)? {
        if tool.contains("patch") || tool.contains("edit") {
            return (.edit, "Edited files")
        }
        if tool.contains("exec") || tool.contains("shell") {
            let cmd = ((args["cmd"] as? String) ?? (args["command"] as? String)).flatMap(T3Step.commandWords)
            return (.ran, cmd.map { "Ran \($0)" } ?? "Ran a command")
        }
        if tool.isEmpty { return nil }
        return (.other, "Used \(tool.replacingOccurrences(of: "_", with: " "))")
    }

    private static func describeCodex(tool: String, args: [String: Any] = [:]) -> String {
        if tool.contains("patch") || tool.contains("edit") { return "Editing files" }
        if tool.contains("exec") || tool.contains("shell") {
            let cmd = ((args["cmd"] as? String) ?? (args["command"] as? String)).flatMap(T3Step.commandWords)
            return cmd.map { "Running \($0)" } ?? "Running a command"
        }
        return tool.isEmpty ? "Working" : "Using \(tool.replacingOccurrences(of: "_", with: " "))"
    }

    /// The first line says where it runs and when it began. It carries the
    /// tool's whole instructions, so it can be long.
    private func fillCodexHeader(of file: URL, into digest: inout Digest) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1_000_000),
              let first = head.split(separator: UInt8(ascii: "\n"), maxSplits: 1, omittingEmptySubsequences: true).first,
              let object = try? JSONSerialization.jsonObject(with: Data(first)) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }
        if let cwd = payload["cwd"] as? String { digest.project = Self.projectName(cwd); digest.cwd = cwd }
        digest.startedAt = Self.date(payload["timestamp"]) ?? Self.date(object["timestamp"])
    }

    // MARK: T3 Code

    private struct T3Run: Decodable {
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
    private nonisolated func t3Sessions(now: Date) -> [AgentSession] {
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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-readonly", "-cmd", ".timeout 1000", "-json", database.path, query]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        // A healthy read takes milliseconds; never wait on a stuck one.
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        // Killed for being slow: don't spend another four seconds on the fallback.
        if process.terminationReason == .uncaughtSignal { return [] }
        guard process.terminationStatus == 0 else { return nil }
        guard !data.isEmpty else { return [] }
        return (try? JSONDecoder().decode([T3Run].self, from: data)) ?? []
    }

    // MARK: Shared

    private static func finalizeSteps(_ newestFirst: [(ReplayStep.Kind, String, Date?)]) -> [ReplayStep] {
        newestFirst.reversed().enumerated().map { index, item in
            ReplayStep(id: index + 1, kind: item.0, text: item.1, date: item.2 ?? .distantPast)
        }
    }

    /// Collapses markdown clutter and whitespace into one readable, redacted reply line.
    private static let codeFenceRegex = try! NSRegularExpression(pattern: #"```[\s\S]*?```"#)
    private static let markdownNoiseRegex = try! NSRegularExpression(pattern: #"[`*_#>]"#)
    private static let whitespaceRegex = try! NSRegularExpression(pattern: #"\s+"#)
    private static let xmlTagRegex = try! NSRegularExpression(pattern: #"<([A-Za-z_][\w-]*)[^>]*>[\s\S]*?</\1>"#)
    private static let imageAttachmentRegex = try! NSRegularExpression(pattern: #"\[(Attached image|Image)[^\]]*\]"#)

    private static func replacing(_ regex: NSRegularExpression, in text: String, with replacement: String) -> String {
        let nsRange = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: replacement)
    }

    static func cleanReply(_ raw: String, limit: Int = 180) -> String? {
        let noFences = raw.contains("```") ? replacing(codeFenceRegex, in: raw, with: " ") : raw
        let stripped = cleanPrompt(noFences) ?? ""
        let noMarkdown = stripped.contains(where: { $0 == "`" || $0 == "*" || $0 == "_" || $0 == "#" || $0 == ">" })
            ? replacing(markdownNoiseRegex, in: stripped, with: "")
            : stripped
        let trimmed = replacing(whitespaceRegex, in: noMarkdown, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let redacted = SecretRedactor.redact(trimmed)
        if redacted.count <= limit { return redacted }
        return String(redacted.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Zero-copy tail buffer: walks newline-delimited slices backwards without
    /// copying every line of a 2 MB transcript into individual heap `Data`s.
    private struct TailBuffer {
        let data: Data
        let dropFirstLine: Bool

        func forEachLineReversed(_ visit: (Data.SubSequence) -> Bool) {
            guard !data.isEmpty else { return }
            let startBound: Data.Index
            if dropFirstLine, let firstNewline = data.firstIndex(of: 0x0A) {
                startBound = data.index(after: firstNewline)
            } else {
                startBound = data.startIndex
            }
            var end = data.endIndex
            while end > startBound {
                // Trim trailing newlines.
                while end > startBound, data[data.index(before: end)] == 0x0A {
                    end = data.index(before: end)
                }
                guard end > startBound else { break }
                var lineStart = end
                while lineStart > startBound {
                    let prev = data.index(before: lineStart)
                    if data[prev] == 0x0A { break }
                    lineStart = prev
                }
                let slice = data[lineStart..<end]
                if !slice.isEmpty, !visit(slice) { break }
                end = lineStart
            }
        }
    }

    /// Parsed only when the file has changed, since a transcript can be tens of megabytes.
    private func digest(of file: URL, knownModified: Date? = nil, using parse: (TailBuffer) -> Digest) -> Digest {
        guard let modified = knownModified ?? (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return Digest()
        }
        if let cached = cache[file], cached.modified == modified { return cached.digest }
        let result = parse(Self.tailBuffer(of: file))
        cache[file] = (modified, result)
        return result
    }

    private static func tailBuffer(of file: URL) -> TailBuffer {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return TailBuffer(data: Data(), dropFirstLine: false) }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return TailBuffer(data: Data(), dropFirstLine: false) }
        let offset = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd() else {
            return TailBuffer(data: Data(), dropFirstLine: false)
        }
        return TailBuffer(data: data, dropFirstLine: offset > 0)
    }

    private static func json(_ line: Data.SubSequence) -> [String: Any]? {
        guard line.count <= longestLine else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
    }

    /// Drops the tags and attachment notes tools add around what the person typed.
    static func cleanPrompt(_ raw: String) -> String? {
        let noTags = raw.contains("<") ? replacing(xmlTagRegex, in: raw, with: " ") : raw
        let noImages = noTags.contains("[") ? replacing(imageAttachmentRegex, in: noTags, with: " ") : noTags
        let cleaned = replacing(whitespaceRegex, in: noImages, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func projectName(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        return url.deletingLastPathComponent().lastPathComponent == "scratch" ? "Scratch" : url.lastPathComponent
    }

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return FastISO8601.parse(text)
    }
}


/// Which agent changes reach the pill. Grok Bot alone finishes a run every
/// few seconds, and each one read "Grok done": only runs that worked a
/// minute count, "done" shows at most once a minute (the rest folded into
/// "+ 2"), and an agent says it needs you once per five minutes.
struct AgentAnnouncer {
    enum Announcement: Equatable {
        case needsYou(AgentSession)
        case done(AgentSession, others: Int)
    }

    /// A run shorter than this finishing isn't news.
    static let minimumWork: TimeInterval = 60
    /// The least time between two "done" announcements.
    static let doneGap: TimeInterval = 60
    /// How long one agent's "needs you" stays said.
    static let waitingRepeat: TimeInterval = 300

    private(set) var lastDone: Date?
    private var waitedAt: [String: Date] = [:]

    mutating func next(finished: [AgentSession], waiting: [AgentSession], now: Date) -> Announcement? {
        waitedAt = waitedAt.filter { now.timeIntervalSince($0.value) < Self.waitingRepeat }
        if let asking = waiting.first(where: { waitedAt[$0.id] == nil }) {
            // Only the agent actually announced is marked said. Marking every
            // waiter silenced the rest of a same-poll batch: they were never
            // "newly waiting" again, so they never got their turn.
            waitedAt[asking.id] = now
            return .needsYou(asking)
        }
        // How long the run lasted: since it started working (statusSince), not
        // since the session opened, which can be hours before a one-minute turn.
        let worth = finished.filter { now.timeIntervalSince($0.statusSince) >= Self.minimumWork }
        guard let first = worth.first else { return nil }
        if let lastDone, now.timeIntervalSince(lastDone) < Self.doneGap { return nil }
        lastDone = now
        return .done(first, others: worth.count - 1)
    }

    /// Records waiters without announcing them: agents already waiting at
    /// launch are shown by the page and the pill's approval state, not by a
    /// burst of announcements on startup.
    mutating func markWaiting(_ sessions: [AgentSession], now: Date) {
        for session in sessions { waitedAt[session.id] = now }
    }
}
