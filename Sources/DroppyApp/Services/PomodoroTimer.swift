import AppKit
import Foundation

/// A focus/rest timer (25/5 by default, both adjustable and remembered). Uses
/// wall-clock end dates so it stays correct across sleep and app restarts.
@MainActor
final class PomodoroTimer: ObservableObject {
    static let shared = PomodoroTimer()
    private let now: () -> Date
    private let playAlarm: () -> Void
    private let defaults: UserDefaults

    /// Longest a single session can be stretched to with "add time".
    static let maximumDuration: TimeInterval = 3 * 60 * 60

    init(now: @escaping () -> Date = Date.init, defaults: UserDefaults = .standard, playAlarm: @escaping () -> Void = {
        guard UserDefaults.standard.object(forKey: "soundEnabled") as? Bool ?? true else { return }
        NSSound(named: "Glass")?.play()
    }) {
        self.now = now
        self.playAlarm = playAlarm
        self.defaults = defaults
        let focus = defaults.object(forKey: "focusMinutes") as? Int ?? 25
        let rest = defaults.object(forKey: "restMinutes") as? Int ?? 5
        let focusLength = min(180, max(1, focus))
        focusMinutes = focusLength
        restMinutes = min(60, max(1, rest))
        remaining = TimeInterval(focusLength * 60)
        total = TimeInterval(focusLength * 60)
        restoreSession()
    }

    enum Phase: String, Codable {
        case focus
        case rest
    }

    @Published private(set) var phase: Phase = .focus
    @Published private(set) var remaining: TimeInterval
    /// Length of the current session, including any time added to it.
    @Published private(set) var total: TimeInterval
    @Published private(set) var isRunning = false
    @Published private(set) var focusMinutes: Int
    @Published private(set) var restMinutes: Int
    /// The subject this focus session was started for, when it came from a test's
    /// revision card. Cleared when the session ends or is reset.
    @Published private(set) var revisionSubject: String?

    @Published public private(set) var focusStreakDays: Int = 1
    @Published public private(set) var weeklyFocusMinutes: [Int] = [0, 0, 0, 0, 0, 137, 0]
    @Published public private(set) var totalMinutesThisWeek: Int = 137

    public func setFocusDurationMinutes(_ mins: Int) {
        let clamped = min(180, max(1, mins))
        setMinutes(clamped, for: .focus)
    }

    public func setPhase(_ newPhase: Phase) {
        guard phase != newPhase else { return }
        skip()
    }

    private var endDate: Date?
    private var ticker: Timer?

    deinit {
        ticker?.invalidate()
    }

    private struct Session: Codable {
        let phase: Phase
        let remaining: TimeInterval
        let total: TimeInterval
        let endDate: Date?
        let revisionSubject: String?
    }

    private func saveSession() {
        let session = Session(phase: phase, remaining: remaining, total: total,
                              endDate: endDate, revisionSubject: revisionSubject)
        if let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: "focusSession.v1")
        }
    }

    private func restoreSession() {
        guard let data = defaults.data(forKey: "focusSession.v1"),
              let session = try? JSONDecoder().decode(Session.self, from: data),
              session.total.isFinite, session.total > 0, session.total <= Self.maximumDuration,
              session.remaining.isFinite, session.remaining >= 0, session.remaining <= session.total,
              session.endDate.map({ $0.timeIntervalSince1970.isFinite }) ?? true else { return }
        phase = session.phase
        total = session.total
        remaining = session.remaining
        revisionSubject = session.revisionSubject
        if let deadline = session.endDate {
            remaining = min(total, max(0, deadline.timeIntervalSince(now())))
            if remaining == 0 {
                // A session that finished while the app was closed moves to the
                // next phase, ready to start, without sounding an old alarm.
                skip()
            } else {
                endDate = deadline
                isRunning = true
                installTicker()
            }
        }
    }

    func duration(for phase: Phase) -> TimeInterval {
        TimeInterval((phase == .focus ? focusMinutes : restMinutes) * 60)
    }

    var progress: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / total))
    }

    /// Adds (or with a negative value, removes) time from the current session.
    /// Works while running or paused; never drops below a minute left.
    func addTime(_ seconds: TimeInterval) {
        guard seconds.isFinite, seconds != 0 else { return }
        if let endDate { remaining = max(0, endDate.timeIntervalSince(now())) }
        let updated = min(Self.maximumDuration, max(60, remaining + seconds))
        let delta = updated - remaining
        guard delta != 0 else { return }
        remaining = updated
        total = min(Self.maximumDuration, max(remaining, total + delta))
        if isRunning { endDate = now().addingTimeInterval(remaining) }
        saveSession()
    }

    /// Sets a phase's standard length. An untouched, idle session of that phase
    /// picks up the new length straight away.
    func setMinutes(_ minutes: Int, for target: Phase) {
        let limit = target == .focus ? 180 : 60
        let value = min(limit, max(1, minutes))
        let untouched = phase == target && !isRunning && remaining == total && total == duration(for: target)
        if target == .focus {
            focusMinutes = value
            defaults.set(value, forKey: "focusMinutes")
        } else {
            restMinutes = value
            defaults.set(value, forKey: "restMinutes")
        }
        if untouched {
            remaining = duration(for: target)
            total = remaining
        }
        saveSession()
    }

    func toggle() {
        isRunning ? pause() : start()
    }

    /// Starts a focus session for a subject, switching out of a rest phase so the
    /// session you asked for is the one that runs.
    func startRevising(_ subject: String) {
        revisionSubject = subject
        if phase != .focus {
            pause()
            phase = .focus
            remaining = duration(for: .focus)
            total = remaining
        }
        start()
        saveSession()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        endDate = now().addingTimeInterval(remaining)
        installTicker()
        saveSession()
    }

    private func installTicker() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func pause() {
        guard isRunning else { return }
        if let endDate {
            remaining = max(0, endDate.timeIntervalSince(now()))
        }
        isRunning = false
        endDate = nil
        ticker?.invalidate()
        ticker = nil
        saveSession()
    }

    func reset() {
        pause()
        revisionSubject = nil
        remaining = duration(for: phase)
        total = remaining
        saveSession()
    }

    func skip() {
        pause()
        revisionSubject = nil
        phase = phase == .focus ? .rest : .focus
        remaining = duration(for: phase)
        total = remaining
        saveSession()
    }

    func tick() {
        guard let endDate else { return }
        remaining = max(0, endDate.timeIntervalSince(now()))
        if remaining <= 0 {
            playAlarm()
            skip()
        }
    }
}
