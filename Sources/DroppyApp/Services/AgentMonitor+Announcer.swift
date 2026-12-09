import Darwin
import Foundation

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

    var lastDone: Date?
    var waitedAt: [String: Date] = [:]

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
