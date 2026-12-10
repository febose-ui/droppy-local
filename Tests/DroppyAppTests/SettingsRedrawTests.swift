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
        windows.forEach { $0.orderOut(nil); $0.close() }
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
            let start = Date()
            // A real capture publishes through objectWillChange; this triggers
            // the same observer path without touching the owner's history.
            ClipboardService.shared.objectWillChange.send()
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            samples.append(Date().timeIntervalSince(start) * 1000)
        }
        let median = samples.sorted()[samples.count / 2]
        print(String(format: "SETTINGS_CLIPBOARD_REDRAW_MS iterations=%d median_ms=%.2f max_ms=%.2f",
                     iterations, median, samples.max() ?? 0))
        XCTAssertLessThan(median, 6, "a clipboard publish must not rebuild the Settings window on the General pane")
    }
}
