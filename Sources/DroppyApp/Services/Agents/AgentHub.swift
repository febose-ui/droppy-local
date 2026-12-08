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

/// Two agents editing the same file.
struct AgentOverlap: Identifiable, Equatable {
    let file: String
    let agents: [String]
    let date: Date
    /// The agent that edited it last: the one Hold asks to stand off.
    var latest: String? = nil
    /// Found from logs and `git status` rather than the hook.
    var observed = false
    /// Display names by agent id, for agents the hook doesn't know.
    var names: [String: String] = [:]
    var id: String { file }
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
    static let shared: AgentHub = {
        let hub = AgentHub()
        hub.awayLogReader = { since in
            async let logs = SessionLapReader.shared.laps(since: since, hidden: LapPrivacy.hiddenFolders())
            async let hosted = T3LapReader.shared.laps(since: since, hidden: LapPrivacy.hiddenFolders())
            return LapBoard.merge(hook: [], log: await logs, hosted: await hosted)
        }
        return hub
    }()

    @Published private(set) var pending: [PendingApproval] = []
    @Published private(set) var sessions: [String: HookSession] = [:]
    @Published private(set) var receipts: [String: SteerReceipt] = [:]
    @Published private(set) var overlaps: [AgentOverlap] = []
    @Published private(set) var rules: [AlwaysAllowRule]
    @Published private(set) var isListening = false
    /// "While you were gone", after an idle stretch with agent activity.
    @Published var awaySummary: AwaySummary?
    @Published private(set) var confirmation: HubConfirmation?

    /// Hook sessions that have been quiet this long are dropped.
    static let sessionLifetime: TimeInterval = 6 * 3600
    static let overlapWindow: TimeInterval = 30 * 60

    private let store: AlwaysAllowStore
    private let now: () -> Date
    private var server: AgentIPCServer?
    private var connections: [UUID: AgentConnection] = [:]
    private var queuedSteers: [String: [SteerCommand]] = [:]
    private var edits: [String: [(agent: String, date: Date)]] = [:]
    /// Step ids keep increasing across launches, so stored steps never collide.
    private var nextStep = Int(Date().timeIntervalSince1970 * 1000)
    private var recorder: LapRecorder?
    private var dirty: Set<String> = []
    private var flush: Task<Void, Never>?
    private var awayStart: Date?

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
            NSLog("Droppy: agent socket not started at \(path): \(error)")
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

    // MARK: Away

    /// Called with the seconds since the last keyboard or mouse input. Ten
    /// quiet minutes start an absence; input again ends it and, if agents did
    /// anything meanwhile, publishes what happened.
    func noteIdle(_ idle: TimeInterval) {
        let date = now()
        if idle >= AwaySummary.threshold {
            if awayStart == nil { awayStart = date.addingTimeInterval(-idle) }
        } else if idle < 30, let start = awayStart {
            awayStart = nil
            let waiting = pending.map(\.request.agentType.displayName)
            let hooked = AwaySummary.make(sessions: Array(sessions.values), pending: pending.count, since: start, now: date, waitingAgents: waiting)
            if let hooked { publishAway(hooked) }
            guard let readLogs = awayLogReader else { return }
            // Sessions without the hook, from their logs: what ran and shipped.
            let known = Set(sessions.keys.map { $0.lowercased() })
            let pendingCount = pending.count
            Task { @MainActor [weak self] in
                let laps = await readLogs(start).filter { lap in
                    let bare = lap.id.split(separator: "-", maxSplits: 1).last.map(String.init) ?? lap.id
                    let native = lap.nativeSessionID.map { known.contains($0.lowercased()) } ?? false
                    return !known.contains(bare.lowercased()) && !native
                }
                let extra = AwaySummary.lines(fromLaps: laps, since: start, now: date)
                guard let self, !extra.isEmpty,
                      let summary = AwaySummary.merged(hooked, extra: extra, pending: pendingCount, since: start, now: date, waitingAgents: waiting)
                else { return }
                self.publishAway(summary)
            }
        }
    }


    /// Reads laps from session logs for the away summary; nil in tests.
    var awayLogReader: ((Date) async -> [Lap])?

    private func publishAway(_ summary: AwaySummary) {
        awaySummary = summary
        LiveActivityCenter.shared.post("agents-away", symbol: "moon.zzz.fill", tint: "#9DB6FF",
                                       title: L10n.s("While you were gone"), detail: summary.headline, duration: 6)
    }

    // MARK: Incoming

    /// Folders that are never tracked (Settings › Privacy).
    var hiddenFolders: () -> [String] = { LapPrivacy.hiddenFolders() }

    func handle(_ message: AgentMessage, connection: AgentConnection?) {
        // A hidden folder is never tracked: no session, no steps, no laps. Its
        // approvals go back to the agent's own prompt, never allowed silently.
        if let repo = message.repoPath, LapPrivacy.isHidden(repo, hidden: hiddenFolders()) {
            switch message {
            case .approvalRequest(let request):
                connection?.reply(.approvalDecision(ApprovalDecision(requestId: request.requestId, decision: .ask)))
            case .register, .telemetry:
                connection?.reply(.ack(AgentAck(steer: nil)))
            default:
                connection?.close()
            }
            return
        }
        switch message {
        case .register(let registration):
            touch(registration.agentId, kind: registration.agentType, repo: registration.repoPath, pid: registration.pid)
            connection?.reply(.ack(AgentAck(steer: takeSteer(for: registration.agentId))))
        case .telemetry(let telemetry):
            record(telemetry)
            let steer = telemetry.acceptsSteer == false ? nil : takeSteer(for: telemetry.agentId)
            connection?.reply(.ack(AgentAck(steer: steer)))
        case .approvalRequest(let request):
            receive(request, connection: connection)
        case .approvalDecision, .steer, .ack:
            // Only the app sends these.
            connection?.close()
        }
    }

    private func receive(_ request: ApprovalRequest, connection: AgentConnection?) {
        touch(request.agentId, kind: request.agentType, repo: request.repoPath, pid: request.pid)
        let shown = SecretRedactor.redact(request.command)
        if let rule = rules.first(where: { $0.matches(repo: request.repoPath, tool: request.tool, command: request.command) }) {
            appendStep(.autoAllowed, L10n.f("Allowed by rule · %@", SecretRedactor.redact(rule.label)), to: request.agentId)
            let allow = ApprovalDecision(requestId: request.requestId, decision: .allow)
            guard let checkpointer else { connection?.reply(.approvalDecision(allow)); return }
            // Allowed by a rule is still approved: checkpoint first, then answer.
            Task { @MainActor [weak self] in
                let checkpoint = await checkpointer(request.repoPath, L10n.f("Before: %@", shown))
                if let checkpoint { self?.attach(checkpoint, to: request.agentId) }
                connection?.reply(.approvalDecision(allow))
            }
            return
        }
        // A steer waiting for this agent answers the request: deny with the instruction.
        if let steer = takeSteer(for: request.agentId) {
            appendStep(.askedToRun, L10n.f("Asked to run %@", shown), to: request.agentId)
            connection?.reply(.approvalDecision(ApprovalDecision(requestId: request.requestId, decision: .deny, message: steer.text)))
            receipts[request.agentId] = SteerReceipt(text: steer.text, status: .sentWithDenial, date: now())
            return
        }
        appendStep(.askedToRun, L10n.f("Asked to run %@", shown), to: request.agentId)
        update(request.agentId) { $0.state = .waitingApproval; $0.activity = L10n.s("Waiting for approval") }
        let id = connection?.id ?? UUID()
        if let connection { connections[id] = connection }
        pending.append(PendingApproval(request: request, receivedAt: now(), connectionID: id))
        // The snapshot is taken while the card waits, so Allow isn't slowed down.
        if let checkpointer {
            Task { @MainActor [weak self] in
                let checkpoint = await checkpointer(request.repoPath, L10n.f("Before: %@", shown))
                self?.checkpointArrived(checkpoint, request: request)
            }
        }
    }

    /// "Handed to Codex · Write the migration tests" on the source session's replay.
    func noteHandoff(from agent: String, text: String) {
        guard sessions[agent] != nil else { return }
        appendStep(.other, text, to: agent)
    }

    // MARK: Checkpoints

    /// Takes a checkpoint of a repo; nil outside one. Set on the shared hub
    /// while "Checkpoint before approved commands" is on; tests leave it nil.
    var checkpointer: ((String, String) async -> AgentCheckpoint?)?
    var discardCheckpoint: (AgentCheckpoint) -> Void = { checkpoint in
        Task.detached(priority: .utility) { AgentCheckpoints.discard(checkpoint) }
    }
    private var waitingCheckpoints: [String: AgentCheckpoint] = [:]
    private var decisions: [String: ApprovalDecision.Kind] = [:]

    private func checkpointArrived(_ checkpoint: AgentCheckpoint?, request: ApprovalRequest) {
        guard let checkpoint else { return }
        switch decisions.removeValue(forKey: request.requestId) {
        case .allow?, .alwaysAllow?: attach(checkpoint, to: request.agentId)
        case .deny?, .ask?: discardCheckpoint(checkpoint)
        case nil: waitingCheckpoints[request.requestId] = checkpoint
        }
    }

    private func settleCheckpoint(_ requestID: String, kind: ApprovalDecision.Kind, agent: String) {
        guard let checkpoint = waitingCheckpoints.removeValue(forKey: requestID) else {
            if checkpointer != nil { decisions[requestID] = kind }
            return
        }
        if kind == .allow || kind == .alwaysAllow { attach(checkpoint, to: agent) } else { discardCheckpoint(checkpoint) }
    }

    private func attach(_ checkpoint: AgentCheckpoint, to agent: String) {
        update(agent) { $0.checkpoints.append(checkpoint) }
        appendStep(.other, L10n.f("Checkpoint saved · %@", checkpoint.label), to: agent)
    }

    /// Undo to checkpoint: the working tree goes back to how it was before
    /// that command. What's there now is checkpointed first, so it can be undone too.
    func undo(to checkpoint: AgentCheckpoint, agent: String, restore: @escaping @Sendable (AgentCheckpoint) -> AgentCheckpoint? = { AgentCheckpoints.restore($0) }) {
        Task { @MainActor [weak self] in
            let safety = await Task.detached(priority: .userInitiated) { restore(checkpoint) }.value
            guard let self else { return }
            guard let safety else {
                self.confirmation = HubConfirmation(text: L10n.s("Couldn't undo · the files were left as they are"), date: self.now())
                return
            }
            self.update(agent) { session in
                if let index = session.checkpoints.firstIndex(where: { $0.id == checkpoint.id }) { session.checkpoints[index].undone = true }
                session.checkpoints.append(safety)
            }
            self.appendStep(.other, L10n.f("You undid to the checkpoint · %@", checkpoint.label), to: agent)
            self.confirmation = HubConfirmation(text: L10n.f("Undone · files are back to %@", checkpoint.label.lowercased()), date: self.now())
        }
    }

    private func connectionClosed(_ id: UUID) {
        connections[id] = nil
        // The hook gave up (timed out, or the agent was stopped): drop its card.
        guard let index = pending.firstIndex(where: { $0.connectionID == id }) else { return }
        let item = pending.remove(at: index)
        let request = item.request
        // Nothing was approved, so its checkpoint isn't needed.
        settleCheckpoint(request.requestId, kind: .ask, agent: request.agentId)
        let waited = max(0, now().timeIntervalSince(item.receivedAt))
        // The wait is hands-on time, not agent working time. Restart the
        // heartbeat here or touch() would add the whole wait to agentSeconds
        // on the next event (and the row would read Stuck from an idle card).
        update(request.agentId) { session in
            session.state = .running
            session.activity = nil
            session.handsOnSeconds += waited
            session.lastEventAt = now()
        }
    }

    // MARK: Decisions

    /// Answers a waiting request. Deny carries `message` to the agent as its reason.
    func decide(_ requestID: String, _ kind: ApprovalDecision.Kind, message: String? = nil) {
        guard let index = pending.firstIndex(where: { $0.id == requestID }) else { return }
        let item = pending.remove(at: index)
        let request = item.request
        let text = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let steer = (text?.isEmpty ?? true) ? nil : text
        var reply = ApprovalDecision(requestId: requestID, decision: kind == .alwaysAllow ? .allow : kind, message: nil)
        switch kind {
        case .allow:
            appendStep(.allowed, L10n.s("You allowed it"), to: request.agentId)
            confirmation = HubConfirmation(text: L10n.f("Approved · %@ resumed", request.agentType.shortName), date: now())
        case .alwaysAllow:
            if let rule = item.proposedRule, !rules.contains(rule) {
                rules.append(rule)
                store.save(rules)
            }
            appendStep(.alwaysAllowed, L10n.f("You always allowed %@", SecretRedactor.redact(item.proposedRule?.label ?? request.tool)), to: request.agentId)
            confirmation = HubConfirmation(text: L10n.f("Always allowed · %@ resumed", request.agentType.shortName), date: now())
        case .deny:
            reply.message = steer ?? "The user denied this in Droppy."
            if let steer {
                appendStep(.steered, L10n.f("You: %@", SecretRedactor.redact(steer)), to: request.agentId)
                receipts[request.agentId] = SteerReceipt(text: steer, status: .sentWithDenial, date: now())
                confirmation = HubConfirmation(text: L10n.f("Instruction sent · %@ is running again", request.agentType.shortName), date: now())
            } else {
                appendStep(.denied, L10n.s("You denied it"), to: request.agentId)
            }
        case .ask:
            break
        }
        settleCheckpoint(requestID, kind: kind, agent: request.agentId)
        let waited = max(0, now().timeIntervalSince(item.receivedAt))
        // The wait belongs to handsOnSeconds only. Moving lastEventAt to now
        // keeps touch() from banking the same interval as agent working time
        // on the next event, and stops the idle card reading as Stuck.
        update(request.agentId) { session in
            session.state = .running
            session.activity = nil
            session.handsOnSeconds += waited
            session.lastEventAt = now()
        }
        guard let connection = connections.removeValue(forKey: item.connectionID) else { return }
        if kind == .ask { connection.close() } else { connection.reply(.approvalDecision(reply)) }
    }

    /// "Approve all": allows every waiting request, oldest first.
    func approveAll() {
        let count = pending.count
        for item in pending { decide(item.id, .allow) }
        if count > 1 { confirmation = HubConfirmation(text: L10n.f("Approved %lld · agents resumed", count), date: now()) }
    }

    // MARK: Overlaps

    func dismissOverlap(_ file: String) {
        overlaps.removeAll { $0.file == file }
        dismissed.insert(file)
    }

    /// Files whose overlap warning was dismissed; git-found ones stay quiet.
    private var dismissed: Set<String> = []

    /// Whether Hold can reach the agent that edited the file last.
    func canHold(_ overlap: AgentOverlap) -> Bool {
        overlap.latest.map(canSteer) ?? false
    }

    /// Asks the agent that edited last to leave the file alone, and clears the warning.
    func hold(_ overlap: AgentOverlap) {
        guard let agent = overlap.latest, canSteer(agent) else { return }
        let name = URL(fileURLWithPath: overlap.file).lastPathComponent
        steer(agent, text: "Another agent is editing \(name) (\(overlap.file)) at the same time. Stop changing that file and work on something else until the user says to continue.")
        dismissOverlap(overlap.file)
        confirmation = HubConfirmation(text: L10n.f("Hold sent · %@ will leave %@ alone", sessions[agent]?.kind.shortName ?? L10n.s("Agent"), name), date: now())
    }

    /// Every agent on the file that can be steered.
    func steerableAgents(on overlap: AgentOverlap) -> [String] {
        overlap.agents.filter(canSteer)
    }

    /// You take the file: every steerable agent on it is asked to leave it alone.
    func claim(_ overlap: AgentOverlap) {
        let agents = steerableAgents(on: overlap)
        guard !agents.isEmpty else { return }
        let name = URL(fileURLWithPath: overlap.file).lastPathComponent
        for agent in agents {
            steer(agent, text: "The user is taking over \(name) (\(overlap.file)). Stop changing that file and work on something else until the user says to continue.")
        }
        dismissOverlap(overlap.file)
        confirmation = HubConfirmation(text: L10n.f("Claimed %@ · %@ will leave it alone", name, agents.count == 1 ? L10n.s("1 agent") : L10n.f("%lld agents", agents.count)), date: now())
    }

    // MARK: Stop everything

    /// Every agent Droppy is tracking that can be stopped: waiting approvals
    /// (denied), steerable hook sessions (told to stop) and running agents
    /// with a process (interrupted with SIGINT, as Ctrl-C would).
    struct StopPlan: Equatable {
        var approvals: Int
        var steers: [String]
        var processes: [Int32]
        var unreachable: [String]
        var total: Int { approvals + Set(steers).count + processes.count }
    }

    func stopPlan(sessions monitored: [AgentSession]) -> StopPlan {
        let waitingAgents = Set(pending.map(\.request.agentId))
        let steers = sessions.values
            .filter { $0.kind.canSteer && $0.state == .running && !waitingAgents.contains($0.id) }
            .map(\.id)
        let hookedNative = Set(sessions.keys.map { $0.lowercased() })
        var processes: [Int32] = []
        var unreachable: [String] = []
        for session in monitored where session.isWorking && session.processID != getpid() {
            if let pid = session.processID, pid > 1 {
                processes.append(pid)
            } else if session.nativeSessionID.map({ !hookedNative.contains($0) }) ?? true {
                unreachable.append(L10n.f("%@ in %@", session.tool.rawValue, session.project))
            }
        }
        return StopPlan(approvals: pending.count, steers: steers, processes: Array(Set(processes)).sorted(), unreachable: unreachable)
    }

    /// Carries out `plan`. `signal` is injectable for tests.
    @discardableResult
    func stopEverything(_ plan: StopPlan, signal: (Int32) -> Bool = { kill($0, SIGINT) == 0 }) -> Int {
        let message = "Stopped from Droppy. Stop what you're doing and wait for the user."
        for item in pending { decide(item.id, .deny, message: message) }
        for id in Set(plan.steers) { steer(id, text: message) }
        let interrupted = plan.processes.filter(signal).count
        let stopped = plan.approvals + Set(plan.steers).count + interrupted
        let text = plan.unreachable.isEmpty
            ? L10n.f("Stopped %lld · everything Droppy is tracking", stopped)
            : L10n.f("Stopped %lld · everything Droppy is tracking · %lld can't be reached", stopped, plan.unreachable.count)
        confirmation = HubConfirmation(text: text, date: now())
        return stopped
    }

    /// Stops one agent the way Stop everything does: its waiting approval is
    /// denied, else a running hooked agent is told to stop, else its process
    /// gets SIGINT (as Ctrl-C would). Never Droppy itself. `signal` is
    /// injectable for tests.
    @discardableResult
    func stop(agent hookID: String?, pid: Int32?, signal: (Int32) -> Bool = { kill($0, SIGINT) == 0 }) -> Bool {
        let message = "Stopped from Droppy. Stop what you're doing and wait for the user."
        let key = hookID?.lowercased()
        var stopped = false
        for item in pending where key != nil && item.request.agentId.lowercased() == key {
            decide(item.id, .deny, message: message)
            stopped = true
        }
        if !stopped, let hookID, let session = sessions[hookID], session.kind.canSteer, session.state == .running {
            steer(hookID, text: message)
            stopped = true
        }
        if !stopped, let pid, pid > 1, pid != getpid() {
            stopped = signal(pid)
        }
        confirmation = HubConfirmation(text: stopped ? L10n.s("Stopped") : L10n.s("Couldn't reach it to stop"), date: now())
        return stopped
    }

    // MARK: Overlaps from git

    /// Overlaps found by reading session logs against `git status`: replaces
    /// the previous batch, keeps the ones the hook saw.
    func noteObservedOverlaps(_ found: [AgentOverlap]) {
        let date = now()
        overlaps.removeAll { $0.observed || date.timeIntervalSince($0.date) >= Self.overlapWindow }
        for overlap in found where !overlaps.contains(where: { $0.file == overlap.file }) && !dismissed.contains(overlap.file) {
            overlaps.append(overlap)
        }
    }

    func removeRule(_ rule: AlwaysAllowRule) {
        rules.removeAll { $0 == rule }
        store.save(rules)
    }

    // MARK: Steering

    /// Whether a steer can reach this session: a hook has spoken for it.
    func canSteer(_ agentID: String) -> Bool {
        sessions[agentID].map { $0.kind.canSteer } ?? false
    }

    /// Queues an instruction. A waiting approval takes it at once as a denial
    /// with the instruction; otherwise it rides on the agent's next hook event.
    func steer(_ agentID: String, text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let waiting = pending.first(where: { $0.request.agentId == agentID }) {
            decide(waiting.id, .deny, message: text)
            return
        }
        queuedSteers[agentID, default: []].append(SteerCommand(id: UUID().uuidString, agentId: agentID, text: text))
        receipts[agentID] = SteerReceipt(text: text, status: .queued, date: now())
    }

    private func takeSteer(for agentID: String) -> SteerCommand? {
        guard var queue = queuedSteers[agentID], !queue.isEmpty else { return nil }
        let first = queue.removeFirst()
        queuedSteers[agentID] = queue.isEmpty ? nil : queue
        if receipts[agentID]?.status == .queued, queue.isEmpty {
            receipts[agentID]?.status = .delivered
        }
        appendStep(.steered, L10n.f("You: %@", SecretRedactor.redact(first.text)), to: agentID)
        return first
    }

    // MARK: Telemetry

    private func record(_ telemetry: AgentTelemetry) {
        let id = telemetry.agentId
        touch(id, kind: telemetry.agentType, repo: telemetry.repoPath, pid: telemetry.pid)
        let tool = telemetry.tool ?? ""
        let command = telemetry.command.map(SecretRedactor.redact)
        let files = telemetry.files ?? []
        let names = files.map { URL(fileURLWithPath: $0).lastPathComponent }
        update(id) { session in
            session.state = telemetry.state
            if let prompt = telemetry.prompt.map(SecretRedactor.redact), !prompt.isEmpty { session.task = prompt }
            switch telemetry.state {
            case .running: session.activity = Self.activity(tool: tool, command: command, files: names)
            default: session.activity = nil
            }
        }
        switch telemetry.event {
        case "UserPromptSubmit":
            if let prompt = telemetry.prompt { appendStep(.prompt, L10n.f("You asked: %@", SecretRedactor.redact(prompt)), to: id) }
        case "PostToolUse", "PostToolUseFailure":
            let failed = telemetry.failed == true || (telemetry.exitCode ?? 0) != 0 || telemetry.event == "PostToolUseFailure"
            if AlwaysAllowRule.isShell(tool), let command {
                if !failed, Self.isCommit(command) {
                    let hash = telemetry.commitHash.flatMap { Self.isValidCommitHash($0) ? $0 : nil }
                    let files = sessions[id]?.filesSinceCommit.count ?? 0
                    update(id) { session in
                        session.commits += 1
                        session.filesSinceCommit.removeAll()
                        if let hash { session.commitHashes.append(HookSession.CommitRef(hash: hash, date: now())) }
                    }
                    appendStep(.committed, files > 0 ? L10n.f(files == 1 ? "Committed · %lld file" : "Committed · %lld files", files) : L10n.s("Committed"), to: id)
                } else {
                    appendStep(failed ? .failed : .ran, L10n.f(failed ? "Failed: %@" : "Ran %@", command), to: id, exitCode: telemetry.exitCode)
                }
            } else if ["Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch"].contains(tool) {
                appendStep(.edit, L10n.f("Edited %@", names.isEmpty ? L10n.s("files") : names.joined(separator: ", ")), to: id)
                update(id) { $0.filesSinceCommit.formUnion(files) }
                noteEdits(files, by: id)
            } else if tool == "Read" {
                appendStep(.read, L10n.f("Read %@", names.first ?? L10n.s("a file")), to: id)
            } else if !tool.isEmpty {
                appendStep(failed ? .failed : .other, command ?? L10n.f("Used %@", tool), to: id)
            }
        default:
            break
        }
    }

    private static let isCommitRegex = try! NSRegularExpression(pattern: #"(^|[\s;&|])git\s+(-C\s+\S+\s+)?commit\b"#)

    private static func isValidCommitHash(_ text: String) -> Bool {
        let utf8 = text.utf8
        guard (7...40).contains(utf8.count) else { return false }
        return utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    static func isCommit(_ command: String) -> Bool {
        guard command.contains("git"), command.contains("commit") else { return false }
        let range = NSRange(location: 0, length: (command as NSString).length)
        return isCommitRegex.firstMatch(in: command, range: range) != nil
    }

    static func activity(tool: String, command: String?, files: [String]) -> String? {
        switch tool {
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch":
            return files.first.map { L10n.f("editing %@", $0) } ?? L10n.s("editing files")
        case "Read": return files.first.map { L10n.f("reading %@", $0) } ?? L10n.s("reading")
        case "Grep", "Glob": return L10n.s("searching")
        case "": return nil
        default:
            if isShell(tool), let command { return L10n.f("running %@", String(command.prefix(60))) }
            return L10n.f("using %@", tool)
        }
    }

    private static func isShell(_ tool: String) -> Bool { AlwaysAllowRule.isShell(tool) }

    private func noteEdits(_ files: [String], by agent: String) {
        let date = now()
        for file in files {
            var touches = (edits[file] ?? []).filter { date.timeIntervalSince($0.date) < Self.overlapWindow && $0.agent != agent }
            touches.append((agent, date))
            edits[file] = touches
            let agents = Array(Set(touches.map(\.agent))).sorted()
            overlaps.removeAll { $0.file == file || date.timeIntervalSince($0.date) >= Self.overlapWindow }
            if agents.count > 1 { overlaps.append(AgentOverlap(file: file, agents: agents, date: date, latest: agent)) }
        }
    }

    // MARK: Sessions

    private func touch(_ id: String, kind: AgentKind, repo: String, pid: Int32?) {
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
        for session in stale { sessions[session.id] = nil; receipts[session.id] = nil }
    }

    private func update(_ id: String, _ change: (inout HookSession) -> Void) {
        guard var session = sessions[id] else { return }
        change(&session)
        if session != sessions[id] { sessions[id] = session; markDirty(id) }
    }

    private func appendStep(_ kind: ReplayStep.Kind, _ text: String, to id: String, exitCode: Int? = nil) {
        nextStep += 1
        update(id) { session in
            session.steps.append(ReplayStep(id: nextStep, kind: kind, text: text, date: now(), exitCode: exitCode))
            if session.steps.count > HookSession.maxSteps { session.steps.removeFirst(session.steps.count - HookSession.maxSteps) }
        }
    }

    // MARK: Previews

    func seedForPreview(sessions: [HookSession], pending: [ApprovalRequest], overlaps: [AgentOverlap] = [], receipts: [String: SteerReceipt] = [:]) {
        self.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        self.pending = pending.map { PendingApproval(request: $0, receivedAt: now(), connectionID: UUID()) }
        self.overlaps = overlaps
        self.receipts = receipts
    }
}
