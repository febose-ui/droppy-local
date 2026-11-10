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

    public init() {}

    deinit {
        ticker?.invalidate()
    }

    public var formattedTime: String {
        let seconds = mode == .timer ? max(0, remaining) : stopwatchElapsed
        let totalSecs = Int(seconds)
        let hrs = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        let secs = totalSecs % 60

        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        } else {
            return String(format: "%02d:%02d", mins, secs)
        }
    }

    public func setPreset(minutes: Int) {
        pause()
        let secs = TimeInterval(minutes * 60)
        initialDuration = secs
        remaining = secs
    }

    public func adjust(minutes: Int) {
        let delta = TimeInterval(minutes * 60)
        if mode == .timer {
            if isRunning, let targetDate { remaining = max(0, targetDate.timeIntervalSinceNow) }
            remaining = max(0, remaining + delta)
            initialDuration = max(initialDuration, remaining)
            if isRunning {
                targetDate = Date().addingTimeInterval(remaining)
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
            targetDate = Date().addingTimeInterval(remaining)
        } else {
            stopwatchStartDate = Date()
        }

        ticker?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    public func pause() {
        guard isRunning else { return }
        isRunning = false
        ticker?.invalidate()
        ticker = nil

        if mode == .timer, let targetDate {
            remaining = max(0, targetDate.timeIntervalSinceNow)
        } else if mode == .stopwatch, let startDate = stopwatchStartDate {
            stopwatchAccumulated += Date().timeIntervalSince(startDate)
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

    private func tick() {
        guard isRunning else { return }
        if mode == .timer {
            guard let targetDate else { return }
            let rem = max(0, targetDate.timeIntervalSinceNow)
            remaining = rem
            if rem <= 0 {
                pause()
                if UserDefaults.standard.object(forKey: "soundEnabled") as? Bool ?? true {
                    NSSound(named: "Glass")?.play()
                }
            }
        } else {
            guard let startDate = stopwatchStartDate else { return }
            stopwatchElapsed = stopwatchAccumulated + Date().timeIntervalSince(startDate)
        }
    }
}
