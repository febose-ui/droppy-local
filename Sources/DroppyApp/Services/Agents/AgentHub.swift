import Foundation

/// One numbered line in a session's replay: "Read file", "Asked to run X",
/// "You: instruction", "Ran", "Committed".
struct ReplayStep: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case prompt, read, edit, ran, failed, askedToRun, allowed, alwaysAllowed, autoAllowed, denied, steered, committed, other
    }

    let id: Int
    let kind: Kind
    /// Already redacted.
    let text: String
    let date: Date
    var exitCode: Int? = nil

    /// Steps where a person stepped in.
    var isStepIn: Bool { [.allowed, .alwaysAllowed, .denied, .steered].contains(kind) }
}

/// What the hook has told us about one agent session.
struct HookSession: Identifiable, Equatable, Sendable {
    let id: String
    var kind: AgentKind
    var repoPath: String
    var state: AgentWireState
    var startedAt: Date
    var lastEventAt: Date
    var task: String?
    var activity: String?
    var pid: Int32?
    var steps: [ReplayStep] = []
    var editedFiles: Set<String> = []
    /// Snapshots taken before its approved commands, oldest first.
    var checkpoints: [AgentCheckpoint] = []
    /// Edited since the last commit: "Committed · 3 files".
    var filesSinceCommit: Set<String> = []
    var commits = 0
    var commitHashes: [CommitRef] = []
    /// Time spent working, from the gaps between its events while running
    /// (each gap counted up to five minutes).
    var agentSeconds: Double = 0
    /// Time it spent waiting on you for approvals.
    var handsOnSeconds: Double = 0

    struct CommitRef: Equatable, Sendable {
        let hash: String
        let date: Date
    }

    var project: String { URL(fileURLWithPath: repoPath).lastPathComponent }
    var stepIns: Int { steps.filter(\.isStepIn).count }

    static let maxSteps = 400
    /// Longest gap between two events still counted as working time.
    static let longestWorkingGap: TimeInterval = 300
}

/// A tool call waiting on a person, with the hook that is blocked on it.
struct PendingApproval: Identifiable, Equatable {
    let request: ApprovalRequest
    let receivedAt: Date
    let connectionID: UUID
    var id: String { request.requestId }
    /// The rule "Always allow" would save, or nil if it isn't offered.
    var proposedRule: AlwaysAllowRule? {
        AlwaysAllowRule.proposed(repo: request.repoPath, tool: request.tool, command: request.command)
    }
}

/// A short line after a decision: "Approved · Codex resumed".
struct HubConfirmation: Equatable {
    let text: String
    let date: Date
    static let shownFor: TimeInterval = 4
}

/// Shown on a row after a steer: "Instruction sent", "Queued".
struct SteerReceipt: Equatable {
    enum Status: Equatable { case queued, delivered, sentWithDenial }
    let text: String
    var status: Status
    let date: Date
}

/// Everything the hooks report, on the main actor. Approvals wait here for a
/// person; steers wait here for the agent's next hook event.
@MainActor
final class AgentHub: ObservableObject {
    static let shared: AgentHub = AgentHub.makeShared()

    private static func makeShared() -> AgentHub {
        let hub = AgentHub(defaults: .droppy, now: Date.init)
        hub.awayLogReader = { since in
            let hidden = LapPrivacy.hiddenFolders()
            let now = Date()
            async let logs = SessionLapReader.shared.laps(since: since, now: now, hidden: hidden, recordsSteps: true)
            async let hosted = T3LapReader.shared.laps(since: since, now: now, hidden: hidden, recordsSteps: true)
            return LapBoard.merge(hook: [], log: await logs, hosted: await hosted)
        }
        return hub
    }

    @Published var pending: [PendingApproval] = []
    @Published private(set) var sessions: [String: HookSession] = [:]
    @Published var receipts: [String: SteerReceipt] = [:]
    @Published var rules: [AlwaysAllowRule]
    @Published private(set) var isListening = false
    /// "While you were gone", after an idle stretch with agent activity.
    @Published var awaySummary: AwaySummary?
    @Published var confirmation: HubConfirmation?

    /// Hook sessions that have been quiet this long are dropped.
    static let sessionLifetime: TimeInterval = 6 * 3600

    let store: AlwaysAllowStore
    let now: () -> Date
    private var server: AgentIPCServer?
    var connections: [UUID: AgentConnection] = [:]
    var queuedSteers: [String: [SteerCommand]] = [:]
    /// Step ids keep increasing across launches, so stored steps never collide.
    private var nextStep = Int(Date().timeIntervalSince1970 * 1000)
    private var recorder: LapRecorder?
    private var dirty: Set<String> = []
    private var flush: Task<Void, Never>?
    var awayStart: Date?

    /// Folders that are never tracked (Settings › Privacy).
    var hiddenFolders: () -> [String] = { LapPrivacy.hiddenFolders() }

    /// Takes a checkpoint of a repo; nil outside one. Set on the shared hub
    /// while "Checkpoint before approved commands" is on; tests leave it nil.
    var checkpointer: ((String, String) async -> AgentCheckpoint?)?
    var discardCheckpoint: (AgentCheckpoint) -> Void = { checkpoint in
        // Deliberately detached janitorial work: checkpoint cleanup must finish even if the approving task is cancelled; it has no owner publication.
        Task.detached(priority: .utility) { AgentCheckpoints.discard(checkpoint) }
    }
    var waitingCheckpoints: [String: AgentCheckpoint] = [:]
    var decisions: [String: ApprovalDecision.Kind] = [:]

    /// Reads laps from session logs for the away summary; nil in tests.
    var awayLogReader: ((Date) async -> [Lap])?

    init(defaults: UserDefaults = .droppy, now: @escaping () -> Date = Date.init) {
        store = AlwaysAllowStore(defaults: defaults)
        rules = store.load()
        self.now = now
    }

    // MARK: Server

    @discardableResult
    func startServer(path: String = AgentIPCServer.defaultPath) -> Bool {
        guard server == nil else { return true }
        let server = AgentIPCServer(path: path, handler: { [weak self] message, connection in
            self?.handle(message, connection: connection)
        }, onDisconnect: { [weak self] connection in
            self?.connectionClosed(connection.id)
        })
        do {
            try server.start()
            self.server = server
            isListening = true
            return true
        } catch {
            DroppyLog.redactedError(DroppyLog.agents, "Agent socket not started at \(path): \(error.localizedDescription)")
            return false
        }
    }

    func stopServer() {
        server?.stop()
        server = nil
        isListening = false
        flushNow()
    }

    // MARK: Laps

    /// Saves sessions to `recorder` a second after they change.
    func attach(_ recorder: LapRecorder) { self.recorder = recorder }

    var lapRecorder: LapRecorder? { recorder }

    private func markDirty(_ id: String) {
        guard recorder != nil else { return }
        dirty.insert(id)
        guard flush == nil else { return }
        flush = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.flushNow()
        }
    }

    func flushNow() {
        flush?.cancel()
        flush = nil
        guard let recorder, !dirty.isEmpty else { return }
        let changed = dirty.compactMap { sessions[$0] }
        dirty.removeAll()
        Task { for session in changed { await recorder.save(session) } }
    }

    // MARK: Sessions

    func touch(_ id: String, kind: AgentKind, repo: String, pid: Int32?) {
        let date = now()
        if sessions[id] == nil {
            sessions[id] = HookSession(id: id, kind: kind, repoPath: repo, state: .running, startedAt: date, lastEventAt: date, pid: pid)
        } else if var session = sessions[id] {
            if session.state == .running {
                session.agentSeconds += min(HookSession.longestWorkingGap, max(0, date.timeIntervalSince(session.lastEventAt)))
            }
            session.lastEventAt = date
            if let pid { session.pid = pid }
            sessions[id] = session
        }
        markDirty(id)
        let cutoff = date.addingTimeInterval(-Self.sessionLifetime)
        let waiting = Set(pending.map(\.request.agentId))
        let stale = sessions.values.filter { $0.lastEventAt < cutoff && !waiting.contains($0.id) }
        for session in stale {
            sessions[session.id] = nil
            receipts[session.id] = nil
            queuedSteers[session.id] = nil
            dirty.remove(session.id)
        }
    }

    func update(_ id: String, _ change: (inout HookSession) -> Void) {
        guard var session = sessions[id] else { return }
        change(&session)
        if session != sessions[id] { sessions[id] = session; markDirty(id) }
    }

    func appendStep(_ kind: ReplayStep.Kind, _ text: String, to id: String, exitCode: Int? = nil) {
        nextStep += 1
        update(id) { session in
            session.steps.append(ReplayStep(id: nextStep, kind: kind, text: text, date: now(), exitCode: exitCode))
            if session.steps.count > HookSession.maxSteps { session.steps.removeFirst(session.steps.count - HookSession.maxSteps) }
        }
    }

    // MARK: Previews

    func seedForPreview(sessions: [HookSession], pending: [ApprovalRequest], receipts: [String: SteerReceipt] = [:]) {
        self.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        self.pending = pending.map { PendingApproval(request: $0, receivedAt: now(), connectionID: UUID()) }
        self.receipts = receipts
    }
}
