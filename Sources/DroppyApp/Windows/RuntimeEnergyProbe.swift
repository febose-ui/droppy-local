import AppKit
import os

/// Fail-closed control route and in-process counters for the isolated runtime
/// energy probe. The route exists only in an isolated review launch with both
/// probe environment flags and a validation log; ordinary launches compile the
/// code but never register the observer, action listener or timer registry.
enum RuntimeEnergyProbe {
    static let notificationName = "droppy.probeRuntimeEnergy"
    static let actionFileName = "runtime-energy-action"
    static let transformFixtureFileName = "transform-probe-fixture.txt"
    static let actionEvent = "runtime-perf-action"
    static let resetEvent = "runtime-perf-reset"
    static let sampleEvent = "runtime-perf-sample"

    static func isEnabled(isolated: Bool, environment: [String: String]) -> Bool {
        guard isolated,
              environment["DROPPY_PERF_PROBE"] == "1",
              environment["DROPPY_PERF_PROBE_ISOLATED"] == "1",
              let log = environment["DROPPY_VALIDATION_LOG"], !log.isEmpty else { return false }
        return true
    }

    static var isActive: Bool {
        isEnabled(isolated: AppRuntime.isIsolated, environment: ProcessInfo.processInfo.environment)
    }

    static func actionURL(root: URL) -> URL {
        root.appendingPathComponent(actionFileName, isDirectory: false)
    }

    static func transformFixtureURL(root: URL) -> URL {
        root.appendingPathComponent(transformFixtureFileName, isDirectory: false)
    }

    /// Creates a dedicated, unchanging file inside the isolated review root so
    /// Transform cycling never reads the mutable action command file.
    @discardableResult
    static func ensureTransformFixture(root: URL) -> URL {
        let url = transformFixtureURL(root: root)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data("transform-probe-fixture\n".utf8).write(to: url, options: .atomic)
        }
        return url
    }

    enum Action: Equatable {
        case reset
        case snapshot(String)
        case collapse
        case page(NotchHUDView.Tab)
        case presentBasket
        case dismissBasket
        case openSettings
        case closeSettings
        case openIntro
        case closeIntro
        case openWhatsNew
        case closeWhatsNew
        case openLockPlayer
        case closeLockPlayer
        case openTransform
        case closeTransform
        case openFloatingPlayer
        case closeFloatingPlayer
        case openLauncher
        case closeLauncher
        case openCommandCenter
        case closeCommandCenter

        var logName: String {
            switch self {
            case .reset: "reset"
            case .snapshot(let state): "snapshot:\(state)"
            case .collapse: "collapse"
            case .page(let tab): "page:\(tab.rawValue)"
            case .presentBasket: "basket"
            case .dismissBasket: "basket-close"
            case .openSettings: "settings-open"
            case .closeSettings: "settings-close"
            case .openIntro: "intro-open"
            case .closeIntro: "intro-close"
            case .openWhatsNew: "whatsnew-open"
            case .closeWhatsNew: "whatsnew-close"
            case .openLockPlayer: "lock-open"
            case .closeLockPlayer: "lock-close"
            case .openTransform: "transform-open"
            case .closeTransform: "transform-close"
            case .openFloatingPlayer: "floating-open"
            case .closeFloatingPlayer: "floating-close"
            case .openLauncher: "launcher-open"
            case .closeLauncher: "launcher-close"
            case .openCommandCenter: "command-open"
            case .closeCommandCenter: "command-close"
            }
        }
    }

    /// Parses the small allowlist carried by the action file. A Darwin
    /// notification cannot carry a payload, and this file lives inside the
    /// isolated root; even there, only exact probe verbs and fixed tab names
    /// are accepted.
    static func action(from raw: String) -> Action? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch text {
        case "reset": return .reset
        case "collapse": return .collapse
        case "basket": return .presentBasket
        case "basket-close": return .dismissBasket
        case "settings-open": return .openSettings
        case "settings-close": return .closeSettings
        case "intro-open": return .openIntro
        case "intro-close": return .closeIntro
        case "whatsnew-open": return .openWhatsNew
        case "whatsnew-close": return .closeWhatsNew
        case "lock-open": return .openLockPlayer
        case "lock-close": return .closeLockPlayer
        case "transform-open": return .openTransform
        case "transform-close": return .closeTransform
        case "floating-open": return .openFloatingPlayer
        case "floating-close": return .closeFloatingPlayer
        case "launcher-open": return .openLauncher
        case "launcher-close": return .closeLauncher
        case "command-open": return .openCommandCenter
        case "command-close": return .closeCommandCenter
        default: break
        }
        if let tab = text.stripPrefix("page:"), let page = NotchHUDView.Tab(rawValue: tab) {
            return .page(page)
        }
        if let state = text.stripPrefix("snapshot:"), validState(state) {
            return .snapshot(state)
        }
        return nil
    }

    static func validState(_ state: String) -> Bool {
        guard !state.isEmpty, state.count <= 48 else { return false }
        return state.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || character == "-")
        }
    }
}

private extension String {
    func stripPrefix(_ prefix: String) -> String? {
        guard hasPrefix(prefix) else { return nil }
        return String(dropFirst(prefix.count))
    }
}

/// Best-effort inventory of app-created timers. Foundation offers no public
/// way to enumerate timers already registered with a run loop, so timer owners
/// register here when the probe is active. Invalidated and deallocated timers
/// are pruned at snapshot time, giving an honest live count for the timers the
/// app owns without adding any work to a normal launch.
/// Lock-protected inventory shared by timer owners and the energy probe.
/// The unchecked conformance states exactly that `state` is the only mutable
/// ownership boundary and every access goes through it.
final class RuntimeTimerRegistry: Sendable {
    struct Snapshot: Equatable {
        var total: Int
        var labels: [String: Int]
    }

    private final class WeakTimerBox: @unchecked Sendable {
        weak var timer: Timer?
        let label: String

        init(timer: Timer, label: String) {
            self.timer = timer
            self.label = label
        }
    }

    private struct State {
        var timers: [WeakTimerBox] = []
        var background: [UUID: String] = [:]
    }

    static let shared = RuntimeTimerRegistry(enabled: RuntimeEnergyProbe.isActive)

    private let enabled: Bool
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(enabled: Bool) {
        self.enabled = enabled
    }

    func track(_ timer: Timer, label: String) {
        guard enabled else { return }
        let box = WeakTimerBox(timer: timer, label: label)
        state.withLock { state in
            state.timers.append(box)
        }
    }

    @discardableResult
    func trackBackground(label: String) -> UUID? {
        guard enabled else { return nil }
        let token = UUID()
        state.withLock { state in
            state.background[token] = label
        }
        return token
    }

    func untrackBackground(_ token: UUID?) {
        guard enabled, let token else { return }
        state.withLock { state in
            state.background[token] = nil
        }
    }

    func snapshot() -> Snapshot {
        state.withLock { state in
            state.timers = state.timers.filter { $0.timer?.isValid == true }
            var labels: [String: Int] = [:]
            for timer in state.timers { labels[timer.label, default: 0] += 1 }
            for label in state.background.values { labels[label, default: 0] += 1 }
            return Snapshot(total: state.timers.count + state.background.count, labels: labels)
        }
    }
}

/// Main-run-loop activity counters for the runtime energy probe. This follows
/// `MainRunLoopMonitor`'s observer model, but records rates rather than only
/// stalls: one wakeup is one `afterWaiting`, timer/source batches are counted
/// separately, and a commit pass is a `beforeWaiting` boundary where Core
/// Animation could commit work. There are no direct CADisplayLink users in the
/// app; SwiftUI animation cost is therefore observed as timer batches, wakeups
/// and busy time rather than attributed to a private framework mechanism.
@MainActor
final class MainRunLoopActivityProbe {
    static let shared = MainRunLoopActivityProbe()

    private var observer: CFRunLoopObserver?
    private var startedAt: TimeInterval = 0
    private var turnBegan: TimeInterval?
    private var wakeups: UInt64 = 0
    private var timerBatches: UInt64 = 0
    private var sourceBatches: UInt64 = 0
    private var commitPasses: UInt64 = 0
    private var busyTurns: UInt64 = 0
    private var busyMilliseconds = 0.0
    private var maximumBusyMilliseconds = 0.0

    func start() {
        guard observer == nil else { return }
        resetCounters()
        let activities = CFRunLoopActivity.beforeTimers.rawValue
            | CFRunLoopActivity.beforeSources.rawValue
            | CFRunLoopActivity.beforeWaiting.rawValue
            | CFRunLoopActivity.afterWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            onMain { self?.observe(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func stop() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        resetCounters()
    }

    func reset() {
        resetCounters()
        ValidationRecorder.event(RuntimeEnergyProbe.resetEvent)
    }

    private func resetCounters() {
        startedAt = ProcessInfo.processInfo.systemUptime
        turnBegan = nil
        wakeups = 0
        timerBatches = 0
        sourceBatches = 0
        commitPasses = 0
        busyTurns = 0
        busyMilliseconds = 0
        maximumBusyMilliseconds = 0
    }

    private func observe(_ activity: CFRunLoopActivity) {
        let now = ProcessInfo.processInfo.systemUptime
        if activity == .afterWaiting {
            wakeups += 1
            turnBegan = now
            return
        }
        if activity == .beforeTimers {
            timerBatches += 1
            return
        }
        if activity == .beforeSources {
            sourceBatches += 1
            return
        }
        guard activity == .beforeWaiting else { return }
        commitPasses += 1
        guard let turnBegan else { return }
        self.turnBegan = nil
        let elapsedMilliseconds = max(0, (now - turnBegan) * 1000)
        busyTurns += 1
        busyMilliseconds += elapsedMilliseconds
        maximumBusyMilliseconds = max(maximumBusyMilliseconds, elapsedMilliseconds)
    }

    func snapshot(state: String, timers: RuntimeTimerRegistry.Snapshot = RuntimeTimerRegistry.shared.snapshot()) {
        let now = ProcessInfo.processInfo.systemUptime
        let duration = max(0.001, now - startedAt)
        ValidationRecorder.event(RuntimeEnergyProbe.sampleEvent, fields: Self.fields(
            state: state,
            duration: duration,
            wakeups: wakeups,
            timerBatches: timerBatches,
            sourceBatches: sourceBatches,
            commitPasses: commitPasses,
            busyTurns: busyTurns,
            busyMilliseconds: busyMilliseconds,
            maximumBusyMilliseconds: maximumBusyMilliseconds,
            timers: timers
        ))
        resetCounters()
    }

    nonisolated static func fields(
        state: String,
        duration: TimeInterval,
        wakeups: UInt64,
        timerBatches: UInt64,
        sourceBatches: UInt64,
        commitPasses: UInt64,
        busyTurns: UInt64,
        busyMilliseconds: Double,
        maximumBusyMilliseconds: Double,
        timers: RuntimeTimerRegistry.Snapshot
    ) -> [String: String] {
        let labelData = (try? JSONSerialization.data(withJSONObject: timers.labels, options: [.sortedKeys])) ?? Data("{}".utf8)
        return [
            "state": state,
            "duration_s": decimal(duration, places: 3),
            "main_wakeups_per_s": decimal(Double(wakeups) / duration, places: 4),
            "timer_batches_per_s": decimal(Double(timerBatches) / duration, places: 4),
            "source_batches_per_s": decimal(Double(sourceBatches) / duration, places: 4),
            "commit_passes_per_s": decimal(Double(commitPasses) / duration, places: 4),
            "busy_turns_per_s": decimal(Double(busyTurns) / duration, places: 4),
            "busy_ms_total": decimal(busyMilliseconds, places: 3),
            "busy_ms_max": decimal(maximumBusyMilliseconds, places: 3),
            "timers_registered": String(timers.total),
            "timer_labels": String(decoding: labelData, as: UTF8.self),
            "direct_display_links": "0",
        ]
    }

    nonisolated static func decimal(_ value: Double, places: Int) -> String {
        String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
