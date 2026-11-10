import AppKit
import os

/// Measures busy main-run-loop turns without a timer. It cannot report an
/// unrecovered deadlock; the existing watchdog and macOS reports cover those.
@MainActor
final class MainRunLoopMonitor {
    static let shared = MainRunLoopMonitor()
    private let log = OSLog(subsystem: AppIdentity.bundleID, category: "MainRunLoop")
    private var observer: CFRunLoopObserver?
    private var began: TimeInterval?
    let threshold: TimeInterval
    private let onStall: (TimeInterval) -> Void

    init(threshold: TimeInterval = 0.1, onStall: @escaping (TimeInterval) -> Void = { elapsed in
        DispatchQueue.global(qos: .utility).async {
            MainThreadWatchdog.shared.write(String(format: "main run-loop turn %.3fs", elapsed))
        }
    }) {
        self.threshold = threshold
        self.onStall = onStall
    }

    func start() {
        guard observer == nil else { return }
        began = ProcessInfo.processInfo.systemUptime
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            onMain { self?.observed(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func stop() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        began = nil
    }

    private func observed(_ activity: CFRunLoopActivity) {
        let now = ProcessInfo.processInfo.systemUptime
        if activity == .afterWaiting { began = now; return }
        guard let began else { return }
        self.began = nil
        let elapsed = now - began
        if elapsed >= threshold {
            os_signpost(.event, log: log, name: "Main thread stall", "%.1f ms", elapsed * 1000)
            onStall(elapsed)
        }
    }
}
