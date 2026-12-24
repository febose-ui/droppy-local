import Foundation

/// A small in-memory countdown store for the MCP timer tools. There is no
/// `TimerService` in this build, so this is self-contained and its clock is
/// injected to keep the countdown arithmetic testable without real time.
@MainActor
final class IntegrationTimerStore {
    struct Snapshot: Sendable, Equatable {
        let id: String
        let label: String
        let remaining: Double
    }

    private struct Entry {
        let label: String
        let deadline: Date
    }

    private var entries: [String: Entry] = [:]
    private let now: () -> Date
    nonisolated static let maximumTimers = 8

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    @discardableResult
    func start(seconds: Double, label: String?) -> String {
        prune()
        let safeSeconds = seconds.isFinite ? max(0, seconds) : 0
        if entries.count >= Self.maximumTimers,
           let soonest = entries.min(by: { $0.value.deadline < $1.value.deadline })?.key {
            entries.removeValue(forKey: soonest)
        }
        let id = UUID().uuidString
        let text = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[id] = Entry(label: text?.isEmpty == false ? text! : "Timer", deadline: now().addingTimeInterval(safeSeconds))
        return id
    }

    @discardableResult
    func stop(id: String) -> Bool {
        entries.removeValue(forKey: id) != nil
    }

    func status(limit: Int = maximumTimers) -> [Snapshot] {
        prune()
        let current = now()
        return entries.map { id, entry in
            Snapshot(id: id, label: entry.label, remaining: max(0, entry.deadline.timeIntervalSince(current)))
        }
        .sorted { $0.remaining < $1.remaining }
        .prefix(max(0, limit))
        .map { $0 }
    }

    private func prune() {
        let current = now()
        entries = entries.filter { $0.value.deadline > current }
    }
}
