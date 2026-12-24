import Foundation

/// AgentHub — the approval pipeline: incoming hook messages, checkpoints and decisions. Split from the monolithic hub; everything here is
/// main-actor state mutation on the same object, nothing leaves the module.
extension AgentHub {
    // MARK: Incoming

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


    private func checkpointArrived(_ checkpoint: AgentCheckpoint?, request: ApprovalRequest) {
        let decision = decisions.removeValue(forKey: request.requestId)
        guard let checkpoint else { return }
        switch decision {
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
            let safety = await StructuredOffMain.immediate(priority: .userInitiated) { restore(checkpoint) }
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

    func connectionClosed(_ id: UUID) {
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

    /// Stops one agent: its waiting approval is denied, else a running
    /// hooked agent is told to stop, else its process gets SIGINT (as Ctrl-C
    /// would). Never Droppy itself. `signal` is injectable for tests.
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

    func removeRule(_ rule: AlwaysAllowRule) {
        rules.removeAll { $0 == rule }
        store.save(rules)
    }
}
