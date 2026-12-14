import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// The Settings window must not rebuild its whole tree every time the shared
/// clipboard service publishes a capture. The root only needs the clipboard for
/// the Clipboard pane's toolbar toggle, so that toggle observes the service on
/// its own; on any other pane a capture is a no-op for the window.
@MainActor
final class SettingsRedrawTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        // `isReleasedWhenClosed = false` keeps these probe windows alive after
        // close; tearing down their content view is what disconnects SwiftUI's
        // service subscriptions (notably ClipboardService.shared observers).
        windows.forEach { window in
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testClipboardPublishesDoNotRebuildTheSettingsWindowOnAnotherPane() {
        let model = SettingsModel()
        model.go(.general)
        let store = DroppyStore(defaults: TestDefaults.make().defaults)
        let view = SettingsRootView(model: model, store: store, version: "1.0.0", onReplayIntro: {})
            .preferredColorScheme(.dark)
        let size = CGSize(width: 1050, height: 700)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let iterations = 12
        var samples: [Double] = []
        for _ in 0..<iterations {
            let startCPU = PerfBudget.threadCPUMilliseconds()
            // A real capture publishes through objectWillChange; this triggers
            // the same observer path without touching the owner's history.
            ClipboardService.shared.objectWillChange.send()
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            samples.append(PerfBudget.threadCPUMilliseconds() - startCPU)
        }
        let median = samples.sorted()[samples.count / 2]
        print(String(format: "SETTINGS_CLIPBOARD_REDRAW_MS iterations=%d median_ms=%.2f max_ms=%.2f",
                     iterations, median, samples.max() ?? 0))
        XCTAssertLessThan(median, PerfBudget.loadScaledMilliseconds(1), "a clipboard publish must not rebuild the Settings window on the General pane")
    }
}

extension SettingsRedrawTests {
    /// Switching Settings panes should land inside a frame or two even for the
    /// heavy ones (Droplet Store, Live Activities, Clipboard's generated art).
    func testSettingsPaneSwitchLatency() throws {
        let model = SettingsModel()
        let store = DroppyStore(defaults: TestDefaults.make().defaults)
        let view = SettingsRootView(model: model, store: store, version: "1.0.0", onReplayIntro: {})
            .preferredColorScheme(.dark)
        let size = CGSize(width: 1050, height: 700)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        var samples: [(String, Double)] = []
        #if DEBUG
        let firstPassRoutes: [SettingsRoute] = [.general, .about]
        #else
        let firstPassRoutes = SettingsRoute.allCases
        #endif
        for route in firstPassRoutes {
            model.go(route)
            let startCPU = PerfBudget.threadCPUMilliseconds()
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            samples.append((route.rawValue, PerfBudget.threadCPUMilliseconds() - startCPU))
        }
        let line = samples.map { String(format: "%@=%.1f", $0.0, $0.1) }.joined(separator: " ")
        print("SETTINGS_PANE_SWITCH_MS \(line)")
        // The steady state matters most: banner art and shared control classes
        // are cached after the first pane render, so Clipboard/Live Activities
        // must be cheap on every later visit. Measure the minimum of several
        // away-and-back switches; a one-shot sample mostly reports host noise.
        func measureSteadySwitch(to route: SettingsRoute) -> Double {
            model.go(.general)
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            model.go(route)
            let startCPU = PerfBudget.threadCPUMilliseconds()
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            return PerfBudget.threadCPUMilliseconds() - startCPU
        }
        #if DEBUG
        // SwiftPM's debug suite never evaluates the release-only latency
        // assertions below. Keep the one full pass above as the debug smoke
        // measurement, but do not spend seconds repeating switches whose
        // results cannot be asserted in this configuration.
        let second: [(String, Double)] = []
        #else
        let second = [SettingsRoute.clipboard, .liveActivities, .converter].map { route in
            (route.rawValue, (0..<5).map { _ in measureSteadySwitch(to: route) }.min() ?? 0)
        }
        #endif
        print("SETTINGS_PANE_SWITCH_SECOND_MS " + second.map { String(format: "%@=%.1f", $0.0, $0.1) }.joined(separator: " "))
        let worst = samples.max { $0.1 < $1.1 }
        // Debug builds are several times slower than release and are sensitive
        // to host load, so the gate only runs in release (`swift test -c
        // release`); debug runs print the numbers for comparison. The first
        // visit guard remains generous because a pane can pay one-time control
        // class setup; the steady-state guard is the optimization's contract.
        #if !DEBUG
        // The base budgets are quiet-host release budgets. Scale only upward
        // under contention: a fast calibration run must never tighten them.
        func budget(_ base: Double) -> Double { base }
        XCTAssertLessThan(worst?.1 ?? 0, budget(220), "the heaviest Settings pane must not stall the switch")
        XCTAssertLessThan(second.first { $0.0 == SettingsRoute.liveActivities.rawValue }?.1 ?? 0,
                          budget(90), "repeat visits to Live Activities must stay cheap")
        XCTAssertLessThan(second.first { $0.0 == SettingsRoute.clipboard.rawValue }?.1 ?? 0,
                          budget(90), "repeat visits to Clipboard must stay cheap")
        // Converter is printed but not gated yet: its steady number was measured
        // only on a contended host, where the two guards above failed too while
        // the CPU calibration still read 1.00. A budget needs one quiet-host
        // release run first, or it would encode contention as the contract.
        #endif
    }
}
