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
        // Both the global sound switch and Focus's own speaker toggle must be on.
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "soundEnabled") as? Bool ?? true,
              defaults.object(forKey: "focusSoundEnabled") as? Bool ?? true else { return }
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
        focusLog = (defaults.dictionary(forKey: "focusLog.v1") as? [String: Int]) ?? [:]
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
    @Published private(set) var isRunning = false {
        // The alarm should ring on time, so App Nap waits while a session runs.
        didSet { if isRunning != oldValue { NapGate.shared.hold("focus", isRunning) } }
    }
    @Published private(set) var focusMinutes: Int
    @Published private(set) var restMinutes: Int
    /// The subject this focus session was started for, when it came from a test's
    /// revision card. Cleared when the session ends or is reset.
    @Published private(set) var revisionSubject: String?

    /// Minutes of completed focus per day, keyed "yyyy-MM-dd" in local time.
    @Published private var focusLog: [String: Int]

    private static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private var mondayFirstCalendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    /// Focus minutes for Monday…Sunday of the current week.
    var weeklyFocusMinutes: [Int] {
        let calendar = mondayFirstCalendar
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now()) else { return Array(repeating: 0, count: 7) }
        return (0..<7).map { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: week.start) else { return 0 }
            return focusLog[Self.dayKey(day)] ?? 0
        }
    }

    var totalMinutesThisWeek: Int { weeklyFocusMinutes.reduce(0, +) }

    /// Index of today in `weeklyFocusMinutes` (0 = Monday).
    var todayWeekIndex: Int {
        (Calendar.current.component(.weekday, from: now()) + 5) % 7
    }

    /// Consecutive days with any completed focus, ending today (or yesterday,
    /// so the streak doesn't read zero before today's first session).
    var focusStreakDays: Int {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: now())
        if (focusLog[Self.dayKey(day)] ?? 0) == 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var streak = 0
        while (focusLog[Self.dayKey(day)] ?? 0) > 0 {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return streak
    }

    private func logFocus(seconds: TimeInterval) {
        let minutes = Int((seconds / 60).rounded())
        guard minutes > 0 else { return }
        let key = Self.dayKey(now())
        focusLog[key, default: 0] += minutes
        // Keep about two months so the dictionary stays small.
        if focusLog.count > 62 {
            for old in focusLog.keys.sorted().dropLast(62) { focusLog.removeValue(forKey: old) }
        }
        defaults.set(focusLog, forKey: "focusLog.v1")
    }

    func setFocusDurationMinutes(_ mins: Int) {
        setMinutes(mins, for: .focus)
    }

    /// Moves to the other phase. Only acts when the phase actually changes.

    func setPhase(_ newPhase: Phase) {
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
            if phase == .focus { logFocus(seconds: total) }
            playAlarm()
            skip()
        }
    }
}
