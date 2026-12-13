import Foundation
import SwiftUI

/// Drives one transform for the sheet: the run's phase and live progress are
/// published so both the view and a test can follow them — the test drives
/// this exact path when no window can exist.
@MainActor
final class TransformRun: ObservableObject {
    enum Phase {
        case idle, running
        case done(TransformResult)
        case failed(String)

        var isIdle: Bool {
            if case .idle = self { return true }
            return false
        }
    }

    let urls: [URL]
    @Published var options = TransformRunner.Options()

    @Published private(set) var phase: Phase = .idle
    /// The last progress event; nil before the first report or for an
    /// operation that cannot report fractions.
    @Published private(set) var progress: TransformProgress?
    /// Every progress event in order — proof the callbacks really fire.
    private(set) var progressHistory: [TransformProgress] = []

    init(urls: [URL]) {
        self.urls = urls
    }

    /// Back to the option pickers; a finished or failed run leaves its
    /// outputs where they landed.
    func reset() {
        phase = .idle
        progress = nil
        progressHistory = []
    }

    /// The same call the sheet's Run button makes. Returns the task so a
    /// test can await completion without a window existing; the transform
    /// keeps running even if the sheet is closed mid-way.
    @discardableResult
    func start(_ kind: TransformKind, folder: URL? = nil) -> Task<Void, Never> {
        var resolved = options
        resolved.folder = folder
        phase = .running
        progress = nil
        progressHistory = []
        let urls = self.urls
        let gate = ProgressGate()
        return Task { [weak self] in
            do {
                let result = try await TransformRunner.run(kind, on: urls, options: resolved) { event in
                    gate.enqueue {
                        self?.progress = event
                        self?.progressHistory.append(event)
                    }
                }
                await gate.flush()
                self?.phase = .done(result)
                LiveActivityCenter.shared.announce(
                    L10n.s("Transform finished"), symbol: "wand.and.stars", tint: DroppyUI.successHex
                )
            } catch {
                await gate.flush()
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }
}

/// Serializes progress hops to the main actor: each event runs its own
/// task, in submission order, and `flush()` waits for all of them so a
/// `.done`/`.failed` can never overtake the last in-flight report.
private final class ProgressGate: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [Task<Void, Never>] = []

    func enqueue(_ work: @escaping @MainActor () -> Void) {
        // The closure is executed exactly once, on the main actor, inside
        // the task below; the box only crosses the task creation boundary.
        let workBox = UncheckedSendableBox(work)
        let task = Task { @MainActor in workBox.value() }
        append(task)
    }

    private func append(_ task: Task<Void, Never>) {
        lock.lock()
        pending.append(task)
        lock.unlock()
    }

    private func nextTask() -> Task<Void, Never>? {
        lock.lock()
        defer { lock.unlock() }
        return pending.first
    }

    private func removeFirstPending() {
        lock.lock()
        if !pending.isEmpty { pending.removeFirst() }
        lock.unlock()
    }

    func flush() async {
        while let task = nextTask() {
            await task.value
            removeFirstPending()
        }
    }
}
