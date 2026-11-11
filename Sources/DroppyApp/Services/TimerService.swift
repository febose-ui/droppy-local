import AppKit
import Foundation
import SwiftUI

@MainActor
public final class TimerService: ObservableObject {
    public static let shared = TimerService()

    public enum Mode: String, CaseIterable, Identifiable {
        case timer = "Timer"
        case stopwatch = "Stopwatch"
        public var id: String { rawValue }
    }

    @Published public var mode: Mode = .timer {
        // Stop the clock that was running before switching, while `mode`
        // still names it; otherwise pause() settles the wrong one.
        willSet { if newValue != mode { pause() } }
    }
    @Published public private(set) var remaining: TimeInterval = 10 * 60
    @Published public private(set) var initialDuration: TimeInterval = 10 * 60
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var stopwatchElapsed: TimeInterval = 0

    private var ticker: Timer?
    private var targetDate: Date?
    private var stopwatchStartDate: Date?
    private var stopwatchAccumulated: TimeInterval = 0

    /// Countdowns are bounded to one day, including programmatic input.
    public static let maximumDuration: TimeInterval = 24 * 60 * 60
    private let now: () -> Date
    private let playAlarm: () -> Void

    public init(now: @escaping () -> Date = Date.init, playAlarm: @escaping () -> Void = {
        if UserDefaults.standard.object(forKey: "soundEnabled") as? Bool ?? true {
            NSSound(named: "Glass")?.play()
        }
    }) {
        self.now = now
        self.playAlarm = playAlarm
    }

    deinit {
        ticker?.invalidate()
    }

    public var formattedTime: String {
        let seconds = mode == .timer ? ceil(max(0, remaining)) : floor(max(0, stopwatchElapsed))
        guard seconds.isFinite else { return "00:00" }
        let totalSecs = Int(min(seconds, Double(Int.max / 2)))
        let hrs = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        let secs = totalSecs % 60

        if hrs > 0 {
            return "\(hrs):" + String(format: "%02d:%02d", mins, secs)
        } else {
            return String(format: "%02d:%02d", mins, secs)
        }
    }

    public func setPreset(minutes: Int) {
        pause()
        let secs = min(Self.maximumDuration, max(0, TimeInterval(minutes) * 60))
        initialDuration = secs
        remaining = secs
    }

    public func adjust(minutes: Int) {
        let delta = TimeInterval(minutes) * 60
        if mode == .timer {
            if isRunning, let targetDate { remaining = max(0, targetDate.timeIntervalSince(now())) }
            remaining = min(Self.maximumDuration, max(0, remaining + delta))
            initialDuration = max(initialDuration, remaining)
            if isRunning {
                targetDate = now().addingTimeInterval(remaining)
            }
        }
    }

    public func toggle() {
        if isRunning {
            pause()
        } else {
            start()
        }
    }

    public func start() {
        guard !isRunning else { return }
        // A finished timer starts over rather than ringing again at once.
        if mode == .timer, remaining <= 0 { remaining = initialDuration }
        guard mode == .stopwatch || remaining > 0 else { return }
        isRunning = true
        if mode == .timer {
            targetDate = now().addingTimeInterval(remaining)
        } else {
            stopwatchStartDate = now()
        }

        ticker?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    public func pause() {
        guard isRunning else { return }
        isRunning = false
        ticker?.invalidate()
        ticker = nil

        if mode == .timer, let targetDate {
            remaining = max(0, targetDate.timeIntervalSince(now()))
        } else if mode == .stopwatch, let startDate = stopwatchStartDate {
            stopwatchAccumulated += max(0, now().timeIntervalSince(startDate))
            stopwatchElapsed = stopwatchAccumulated
            stopwatchStartDate = nil
        }
    }

    public func reset() {
        pause()
        if mode == .timer {
            remaining = initialDuration
        } else {
            stopwatchAccumulated = 0
            stopwatchElapsed = 0
            stopwatchStartDate = nil
        }
    }

    func tick() {
        guard isRunning else { return }
        if mode == .timer {
            guard let targetDate else { return }
            let rem = max(0, targetDate.timeIntervalSince(now()))
            remaining = rem
            if rem <= 0 {
                pause()
                playAlarm()
            }
        } else {
            guard let startDate = stopwatchStartDate else { return }
            stopwatchElapsed = stopwatchAccumulated + max(0, now().timeIntervalSince(startDate))
        }
    }
}
