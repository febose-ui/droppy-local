import Foundation

// MARK: - Pure timer logic

enum TimerPhase: String, CaseIterable, Hashable, Sendable {
    case focus, shortBreak, longBreak

    var label: String {
        switch self {
        case .focus: L10n.s("Focus")
        case .shortBreak: L10n.s("Short break")
        case .longBreak: L10n.s("Long break")
        }
    }
}

/// Pure, testable time maths. No timers, no UI, no preferences.
enum TimerDropletLogic {
    static let maxSeconds: Double = 24 * 60 * 60

    /// Reuse the launcher/TimerInput discipline: clamp to 0–24h, no overflow.
    static func clamp(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return seconds > 0 ? maxSeconds : 0 }
        return min(maxSeconds, max(0, seconds))
    }

    static func minutesToSeconds(_ minutes: Int) -> Double {
        clamp(Double(max(0, minutes)) * 60)
    }

    /// `mm:ss` under an hour, `h:mm:ss` from an hour up. The countdown rounds
    /// *up* so a remaining 0.4s still shows a whole second, never a jumped 0.
    static func format(_ seconds: Double) -> String {
        let total = Int(clamp(seconds).rounded(.up))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    /// A focus block is followed by a long break every `longBreakEvery` blocks,
    /// otherwise a short one. Every break is followed by focus.
    static func nextPhase(after phase: TimerPhase, completedFocusBlocks: Int, longBreakEvery: Int = 4) -> TimerPhase {
        switch phase {
        case .focus:
            let every = max(1, longBreakEvery)
            return completedFocusBlocks > 0 && completedFocusBlocks % every == 0 ? .longBreak : .shortBreak
        case .shortBreak, .longBreak:
            return .focus
        }
    }

    static func duration(for phase: TimerPhase, focusMinutes: Int, shortMinutes: Int, longMinutes: Int) -> Double {
        switch phase {
        case .focus: minutesToSeconds(focusMinutes)
        case .shortBreak: minutesToSeconds(shortMinutes)
        case .longBreak: minutesToSeconds(longMinutes)
        }
    }
}

// MARK: - Running service

/// A focus/break countdown. The lead owns LiveActivityCenter; this service
/// publishes the state and calls `onPhaseComplete` / `onTick` so the pill can
/// mirror the countdown without this droplet importing the island shell.
@MainActor
final class TimerDropletService: ObservableObject, DropletStartable {
    static let shared = TimerDropletService()

    @Published private(set) var phase: TimerPhase = .focus
    @Published private(set) var remaining: Double = TimerDropletLogic.duration(
        for: .focus, focusMinutes: 25, shortMinutes: 5, longMinutes: 15)
    @Published private(set) var isRunning = false
    @Published private(set) var completedFocusBlocks = 0

    /// Called when a phase ends, with the phase that just finished.
    var onPhaseComplete: ((TimerPhase) -> Void)?
    /// Called on each tick with the island countdown string.
    var onTick: ((String) -> Void)?

    let defaults: UserDefaults
    private var endDate: Date?
    private var ticker: Timer?

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        remaining = Self.duration(for: .focus, defaults: defaults)
    }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.timer) }

    private var focusMinutes: Int {
        let value = defaults.object(forKey: DropletKeys.timerFocusMinutes) as? Int ?? 25
        return min(1440, max(1, value))
    }
    private var shortMinutes: Int {
        let value = defaults.object(forKey: DropletKeys.timerShortMinutes) as? Int ?? 5
        return min(1440, max(1, value))
    }
    private var longMinutes: Int {
        let value = defaults.object(forKey: DropletKeys.timerLongMinutes) as? Int ?? 15
        return min(1440, max(1, value))
    }

    private static func duration(for phase: TimerPhase, defaults: UserDefaults) -> Double {
        func minutes(_ key: String, _ fallback: Int) -> Int {
            min(1440, max(1, defaults.object(forKey: key) as? Int ?? fallback))
        }
        return TimerDropletLogic.duration(
            for: phase,
            focusMinutes: minutes(DropletKeys.timerFocusMinutes, 25),
            shortMinutes: minutes(DropletKeys.timerShortMinutes, 5),
            longMinutes: minutes(DropletKeys.timerLongMinutes, 15))
    }

    var countdownText: String { TimerDropletLogic.format(remaining) }

    // MARK: Lifecycle

    func start() {
        // Starting the droplet does not start the countdown. The owner presses
        // Start; `start()` only makes the service aware of a preference change.
        settingsChanged()
    }

    func stop() {
        pause()
    }

    func settingsChanged() {
        if !isEnabled {
            pause()
            return
        }
        if !isRunning {
            remaining = Self.duration(for: phase, defaults: defaults)
            onTick?(countdownText)
        }
    }

    // MARK: Controls

    func toggle() { isRunning ? pause() : resume() }

    func resume() {
        guard isEnabled, !isRunning else { return }
        if remaining <= 0 { remaining = Self.duration(for: phase, defaults: defaults) }
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        installTicker()
        onTick?(countdownText)
    }

    func pause() {
        guard isRunning else { return }
        tickInvalidate()
        if let endDate { remaining = TimerDropletLogic.clamp(endDate.timeIntervalSinceNow) }
        endDate = nil
        isRunning = false
        onTick?(countdownText)
    }

    func reset() {
        pause()
        phase = .focus
        completedFocusBlocks = 0
        remaining = Self.duration(for: .focus, defaults: defaults)
        onTick?(countdownText)
    }

    /// Jump to a phase from the chips. Keeps `@Published` state private to the
    /// service so only it changes the countdown.
    @discardableResult
    func selectPhase(_ newPhase: TimerPhase) -> TimerPhase {
        pause()
        phase = newPhase
        remaining = Self.duration(for: newPhase, defaults: defaults)
        onTick?(countdownText)
        return newPhase
    }

    /// Moves to the next phase without waiting for the countdown, used by the
    /// phase chips and by tests. Returns the phase now active.
    func advance() -> TimerPhase {
        let finished = phase
        if finished == .focus { completedFocusBlocks += 1 }
        phase = TimerDropletLogic.nextPhase(after: finished, completedFocusBlocks: completedFocusBlocks)
        remaining = Self.duration(for: phase, defaults: defaults)
        endDate = isRunning ? Date().addingTimeInterval(remaining) : nil
        onPhaseComplete?(finished)
        onTick?(countdownText)
        return phase
    }

    // MARK: Ticking

    private func installTicker() {
        tickInvalidate()
        // The pill and page render whole seconds, so four updates a second only
        // redrew the same countdown. One tolerant tick a second is exact enough:
        // `endDate` remains the source of truth, never accumulated timer drift.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            onMain { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.droplet.timer")
        ticker = timer
    }

    private func tickInvalidate() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard isRunning, let endDate else { return }
        remaining = TimerDropletLogic.clamp(endDate.timeIntervalSinceNow)
        onTick?(countdownText)
        guard remaining <= 0 else { return }
        tickInvalidate()
        isRunning = false
        self.endDate = nil
        _ = advance()
    }

}
