import AppKit
import SwiftUI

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
        if let capturePath = ProcessInfo.processInfo.environment["DROPPY_COMMAND_CENTER_CAPTURE"] {
            for (delay, suffix) in [(1.8, "midscroll"), (5.6, "scrolled")] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    onMain {
                        let url = URL(fileURLWithPath: capturePath)
                        let captureURL = suffix == "midscroll"
                            ? url
                            : url.deletingPathExtension().appendingPathExtension("scrolled.png")
                        Self.capture(hosting, to: captureURL)
                    }
                }
            }
        }
        print("command-center-perf-ready pid=\(ProcessInfo.processInfo.processIdentifier)")
        app.run()
        return true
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
