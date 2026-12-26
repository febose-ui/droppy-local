import Foundation

/// Pure break schedule. A Focus pauses reminders (honest, not a dead switch),
/// and the next reminder is derived from `now` so a test never waits.
enum BreatherSchedule {
    static let defaultInterval = 30
    static let minimumInterval = 1
    static let maximumInterval = 240

    static func clampedInterval(_ minutes: Int) -> Int {
        min(maximumInterval, max(minimumInterval, minutes))
    }

    static func next(from now: Date, intervalMinutes: Int, focusActive: Bool) -> Date? {
        guard !focusActive else { return nil }
        let minutes = clampedInterval(intervalMinutes)
        return now.addingTimeInterval(Double(minutes) * 60)
    }

    static func statusText(intervalMinutes: Int, focusActive: Bool, nextDate: Date?, now: Date) -> String {
        if focusActive { return L10n.s("Paused while a Focus is on.") }
        guard let nextDate else { return L10n.s("Breather is off.") }
        let raw = nextDate.timeIntervalSince(now)
        let safe = (raw.isFinite && raw > 0) ? min(raw, Double(Int32.max - 1) * 60) : 0
        let minutes = max(0, Int((safe / 60).rounded(.up)))
        if minutes <= 0 { return L10n.s("Time for a break.") }
        return L10n.f("Next break in %lld min · every %lld min.", minutes, clampedInterval(intervalMinutes))
    }
}

@MainActor
final class BreatherService: ObservableObject, DropletStartable {
    static let shared = BreatherService()

    @Published private(set) var nextReminder: Date?
    @Published private(set) var statusText = L10n.s("Breather is off.")

    /// The lead mirrors a fired reminder on the closed notch / Live Activity.
    var onReminder: (() -> Void)?

    let defaults: UserDefaults
    private var timer: Timer?

    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.breather) }

    var intervalMinutes: Int {
        get { BreatherSchedule.clampedInterval(defaults.object(forKey: DropletKeys.breatherInterval) as? Int ?? BreatherSchedule.defaultInterval) }
        set {
            defaults.set(BreatherSchedule.clampedInterval(newValue), forKey: DropletKeys.breatherInterval)
            settingsChanged()
        }
    }

    isolated deinit { invalidate() }

    func start() { settingsChanged() }
    func stop() { invalidate() }

    func settingsChanged() {
        invalidate()
        guard isEnabled else {
            nextReminder = nil
            statusText = L10n.s("Breather is off.")
            return
        }
        schedule()
    }

    private func schedule() {
        let focusActive = NoteReminders.isFocusActive()
        let now = Date()
        nextReminder = BreatherSchedule.next(from: now, intervalMinutes: intervalMinutes, focusActive: focusActive)
        statusText = BreatherSchedule.statusText(intervalMinutes: intervalMinutes,
                                                 focusActive: focusActive,
                                                 nextDate: nextReminder, now: now)
        guard let nextReminder else { return }
        let delay = max(1, nextReminder.timeIntervalSinceNow)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            onMain { self?.fire() }
        }
    }

    private func fire() {
        guard isEnabled else { return }
        onReminder?()
        schedule()
    }

    private func invalidate() {
        timer?.invalidate()
        timer = nil
    }
}
