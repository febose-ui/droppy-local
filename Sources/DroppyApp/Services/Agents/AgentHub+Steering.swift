import Foundation

/// AgentHub — steering: queued instructions waiting for the agent's next hook event. Split from the monolithic hub; everything here is
/// main-actor state mutation on the same object, nothing leaves the module.
extension AgentHub {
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

    func takeSteer(for agentID: String) -> SteerCommand? {
        guard var queue = queuedSteers[agentID], !queue.isEmpty else { return nil }
        let first = queue.removeFirst()
        queuedSteers[agentID] = queue.isEmpty ? nil : queue
        if receipts[agentID]?.status == .queued, queue.isEmpty {
            receipts[agentID]?.status = .delivered
        }
        appendStep(.steered, L10n.f("You: %@", SecretRedactor.redact(first.text)), to: agentID)
        return first
    }
}
