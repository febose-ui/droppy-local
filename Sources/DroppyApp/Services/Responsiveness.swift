import AppKit
import Foundation
import os

/// A repeating timer that fires on a background queue, so sampling (pasteboard
/// change counts, key flags, system stats) never wakes the main thread unless
/// something actually changed.
final class BackgroundTicker: Sendable {
    private struct State: Sendable {
        var interval: TimeInterval
        var isCancelled = false
        var perfToken: UUID?
    }
    private let timer: DispatchSourceTimer
    private let state: OSAllocatedUnfairLock<State>

    init(label: String, interval: TimeInterval, leeway: TimeInterval? = nil, qos: DispatchQoS = .utility,
         handler: @escaping @Sendable () -> Void) {
        state = OSAllocatedUnfairLock(initialState: State(interval: interval))
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: label, qos: qos))
        timer.setEventHandler(handler: handler)
        timer.schedule(deadline: .now() + interval, repeating: interval,
                       leeway: .milliseconds(Int((leeway ?? interval * 0.25) * 1000)))
        timer.resume()
        state.withLock { $0.perfToken = RuntimeTimerRegistry.shared.trackBackground(label: label) }
    }

    /// Changes the cadence; the next tick comes one new interval from now.
    func setInterval(_ newValue: TimeInterval, leeway: TimeInterval? = nil) {
        state.withLock { state in
            guard !state.isCancelled, abs(newValue - state.interval) > 0.0001 else { return }
            state.interval = newValue
            timer.schedule(deadline: .now() + newValue, repeating: newValue,
                           leeway: .milliseconds(Int((leeway ?? newValue * 0.25) * 1000)))
        }
    }

    func cancel() {
        state.withLock { state in
            guard !state.isCancelled else { return }
            state.isCancelled = true
            timer.cancel()
            RuntimeTimerRegistry.shared.untrackBackground(state.perfToken)
            state.perfToken = nil
        }
    }

    deinit { cancel() }
}

/// App Nap throttles a background app's timers, which made hovering the notch
/// feel dead. Rather than turning it off for the whole run, the app holds it
/// off only while something needs prompt timers: the pointer near a notch, an
/// open island. When nothing does, App Nap is back.
@MainActor
final class NapGate {
    static let shared = NapGate()

    private var holders: Set<String> = []
    private var activity: NSObjectProtocol?

    var isHeld: Bool { activity != nil }

    func hold(_ key: String, _ needed: Bool) {
        if needed { holders.insert(key) } else { holders.remove(key) }
        if holders.isEmpty, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        } else if !holders.isEmpty, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "Island in use"
            )
        }
    }
}

/// Logs main-thread stalls over a threshold to ~/Library/Logs/DroppyLocal/.
/// A background thread pings the main queue; a ping that is not answered in
/// time is a stall, and its full length is written once the main thread is back.
final class MainThreadWatchdog: @unchecked Sendable {
    static let shared = MainThreadWatchdog()


    let threshold: TimeInterval
    let logURL: URL
    private let eventProbe: (@Sendable (String) -> Void)?
    private let queue = DispatchQueue(label: "droppy.watchdog", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var pendingSince: Date?
    private var reported = false

    init(threshold: TimeInterval = 2,
         logURL: URL = AppRuntime.home
             .appendingPathComponent("Library/Logs/DroppyLocal/hangs.log"),
         eventProbe: (@Sendable (String) -> Void)? = nil) {
        self.threshold = threshold
        self.logURL = logURL
        self.eventProbe = eventProbe
    }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Sends one probe cycle without starting the repeating timer. Tests use
    /// this to place a ping exactly inside a deliberate main-thread block.
    func pingNow() {
        queue.sync { tick() }
    }

    /// Explicit owner-controlled teardown. Tests and shutdown use this rather
    /// than relying on deinit timing while a dispatch timer still references
    /// the watchdog's queue.
    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            pendingSince = nil
        }
    }

    private func tick() {
        if let since = pendingSince {
            let waited = Date().timeIntervalSince(since)
            if waited >= threshold, !reported {
                reported = true
                write("main thread stalled for at least \(String(format: "%.1f", waited))s (still blocked)")
            }
            return
        }
        let sent = Date()
        pendingSince = sent
        reported = false
        eventProbe?("ping")
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let answered = Date()
            self.queue.async { [self] in
                let stall = answered.timeIntervalSince(sent)
                self.eventProbe?("answered")
                if stall >= self.threshold {
                    self.write("main thread stalled for \(String(format: "%.1f", stall))s")
                    self.eventProbe?("wrote")
                }
                self.pendingSince = nil
            }
        }
    }

    /// Appends one timestamped line; the folder is created on first use.
    func write(_ message: String) {
        let line = "\(Date().ISO8601Format()) \(message)\n"
        let folder = logURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }
}

/// The last value a `BackgroundTicker` saw. The lock makes ownership explicit
/// instead of relying on the ticker queue as an unverifiable convention.
final class TickerMemory<Value: Sendable>: Sendable {
    private let storage: OSAllocatedUnfairLock<Value>
    init(_ value: Value) { storage = OSAllocatedUnfairLock(initialState: value) }
    var value: Value {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }
}

/// Runs `work` on the main actor from a callback whose thread is not
/// guaranteed (Core Audio listeners, Carbon hot keys, dispatch sources,
/// notification blocks). On the main thread it runs at once, so timing and
/// cancellation of main-queue work items stay as they were; anywhere else it
/// hops with a Task instead of trapping the way `MainActor.assumeIsolated` would.
func onMain(_ work: @escaping @MainActor () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated(work)
    } else {
        let box = UncheckedSendableBox(work)
        Task { @MainActor in box.value() }
    }
}


/// Runs a synchronous system call (Core Audio enumeration, `CGWindowList`, a
/// SQLite read) on a utility task instead of on the main actor. A view can be
/// created or re-rendered while a load is still in flight, so every load takes
/// a ticket: a result is published only while its ticket is still current and
/// a newer load has not superseded it.
///
/// The work and the current-ticket check are injected; the tests drive a
/// suspended loader to prove the caller's actor stays free and that a late
/// result is discarded.
final class OffMainValueLoader<Value: Sendable>: Sendable {
    private let load: @Sendable () -> Value
    private let generation = OSAllocatedUnfairLock(initialState: UInt64(0))

    init(load: @escaping @Sendable () -> Value) { self.load = load }

    /// Starts a load and returns its ticket. Call `resolved(_:)` with it.
    @discardableResult
    func loadFresh() -> UInt64 {
        generation.withLock { generation in
            generation &+= 1
            return generation
        }
    }

    /// Waits for the value requested by `ticket` and returns it. Returns nil
    /// when a newer load has begun, so the caller must not overwrite its state
    /// with a stale result. The caller resumes on whichever actor awaited it.
    func resolved(_ ticket: UInt64) async -> Value? {
        let work = load
        let value = await StructuredOffMain.immediate(priority: .utility) { work() }
        let current = generation.withLock { $0 == ticket }
        return current ? value : nil
    }

    /// Runs a synchronous side effect off main (for example switching the
    /// default output device), then starts a fresh load for the updated value.
    func performAndReload(_ work: @escaping @Sendable () -> Void) async -> Value? {
        await StructuredOffMain.immediate(priority: .utility) { work() }
        return await resolved(loadFresh())
    }
}
