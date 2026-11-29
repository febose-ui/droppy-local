import AppKit
import SwiftUI

/// Fixture-only continuous scroller. SwiftUI's `scrollTo` inside
/// `withAnimation` completes almost immediately on macOS — probes showed the
/// board resting at 1.1 s and already at its final offset by 1.3 s of a
/// nominal 1.4 s animation — so it cannot produce the continuous motion a
/// scroll measurement or mid-scroll capture needs. This steps the backing
/// scroll view's clip origin once per frame instead, the same mechanism real
/// user scrolling drives. Only ever called from the perf fixture.
@MainActor
enum CommandCenterPerfScroller {
    enum Direction { case up, down }

    private static var timer: Timer?

    static func pass(direction: Direction, duration: TimeInterval = 1.4) {
        guard let scrollView = findScrollableScrollView(),
              let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        guard document.frame.height - clip.documentVisibleRect.height > 1 else { return }

        // The lazy grid's document height settles while the first rows render
        // (480pt initially, 440pt once laid out), so a fixed end offset computed
        // at pass start overshoots the real maximum and leaves dead space at the
        // end state. Position by fraction of the live maximum instead: continuous
        // across passes, and fraction 1 always lands exactly at the true bottom.
        timer?.invalidate()
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { active in
            let elapsed = Date().timeIntervalSince(start)
            let t = min(1, elapsed / duration)
            let fraction = direction == .down ? t : 1 - t
            onMain {
                let liveMaxY = max(0, document.frame.height - clip.documentVisibleRect.height)
                var origin = clip.bounds.origin
                origin.y = fraction * liveMaxY
                clip.scroll(to: origin)
                scrollView.reflectScrolledClipView(clip)
            }
            if t >= 1 { active.invalidate() }
        }
    }

    private static func findScrollableScrollView() -> NSScrollView? {
        for window in NSApp.windows {
            if let found = search(window.contentView) { return found }
        }
        return nil
    }

    private static func search(_ view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView,
           let document = scroll.documentView,
           document.frame.height - scroll.contentView.bounds.height > 1 {
            return scroll
        }
        for subview in view.subviews {
            if let found = search(subview) { return found }
        }
        return nil
    }
}

/// A real, visible Command Center fixture for Instruments. It runs only when
/// `DROPPY_COMMAND_CENTER_PERF=1` and requires the isolated review root so the
/// "all tiles on one page" board never touches the owner's preferences.
@MainActor
enum CommandCenterPerfReview {
    private static var window: NSWindow?

    static func runIfRequested() -> Bool {
        guard ProcessInfo.processInfo.environment["DROPPY_COMMAND_CENTER_PERF"] != nil else { return false }
        guard AppRuntime.isIsolated else {
            fputs("DROPPY_COMMAND_CENTER_PERF requires DROPPY_ISOLATED_REVIEW_ROOT.\n", stderr)
            exit(2)
        }

        var board = CommandCenterConfiguration.default
        board.layout = .grid
        board.tiles = CommandTileID.allCases.map { CommandCenterPlacement($0, page: .playback) }
        board.save(to: .droppy)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        if ProcessInfo.processInfo.environment["DROPPY_COMMAND_CENTER_GLASS"] == "off" {
            UserDefaults.droppy.set(false, forKey: SettingsKey.commandCenterGlass)
        }
        let reduceTransparency = ProcessInfo.processInfo.environment["DROPPY_COMMAND_CENTER_REDUCE_TRANSPARENCY"] != nil
        let store = DroppyStore(defaults: .droppy)
        let root = MenuBarPopupView(store: store, displays: DisplaySummary(), onShowNotch: {}, onQuit: {})
            .environment(\.colorScheme, .dark)
            .environment(\.commandCenterReduceTransparencyOverride, reduceTransparency ? true : nil)
        let hosting = NSHostingView(rootView: root)
        let size = NSSize(width: 360, height: 520)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 48, y: 180), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.orderFrontRegardless()
        self.window = window
        scheduleScrollPasses()
        if let capturePath = ProcessInfo.processInfo.environment["DROPPY_COMMAND_CENTER_CAPTURE"] {
            for (delay, suffix) in [(0.6, "rest"), (1.8, "midscroll"), (2.7, "scrolled")] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    onMain {
                        let url = URL(fileURLWithPath: capturePath)
                        let captureURL = suffix == "midscroll"
                            ? url
                            : url.deletingPathExtension().appendingPathExtension("\(suffix).png")
                        Self.capture(hosting, to: captureURL)
                    }
                }
            }
        }
        print("command-center-perf-ready pid=\(ProcessInfo.processInfo.processIdentifier)")
        app.run()
        return true
    }

    /// Three continuous passes over the fixture board, timed so the captures
    /// land at rest, mid-scroll and end scroll. Scheduling lives here in the
    /// fixture entry point so the production board carries no fixture state;
    /// `CommandCenterPerfScroller` self-guards if the scroll view is not yet
    /// scrollable when a pass begins.
    private static func scheduleScrollPasses() {
        func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { onMain(work) }
        }
        after(1.0) { CommandCenterPerfScroller.pass(direction: .down) }
        after(2.9) { CommandCenterPerfScroller.pass(direction: .up) }
        after(4.8) { CommandCenterPerfScroller.pass(direction: .down) }
        after(7.2) {
            print("command-center-perf-complete")
            NSApp.terminate(nil)
        }
    }

    private static func capture<V: View>(_ hosting: NSHostingView<V>, to url: URL) {
        hosting.layoutSubtreeIfNeeded()
        hosting.window?.displayIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
        print("command-center-capture \(url.lastPathComponent)")
    }
}
