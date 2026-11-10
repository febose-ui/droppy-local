import AppKit
import Combine
import SwiftUI

/// Runs the real panel through open, close and reopen from throwaway
/// preferences, printing every window size: `DROPPY_ISLAND_REVIEW=1`.
@MainActor
enum IslandReview {
    static func runIfRequested() -> Bool {
        guard ProcessInfo.processInfo.environment["DROPPY_ISLAND_REVIEW"] != nil else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let domain = "DroppyApp.IslandReview"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let screen = NSScreen.screens.first!
        let panel = NotchPanel(store: DroppyStore(defaults: defaults), screen: screen)

        var last = ""
        let start = Date()
        let log = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                let line = "\(Int(panel.frame.width))x\(Int(panel.frame.height)) expanded=\(panel.island.isExpanded) mounted=\(panel.island.isPanelMounted)"
                if line != last {
                    print(String(format: "%.2f ", Date().timeIntervalSince(start)) + line)
                    fflush(stdout)
                    last = line
                }
            }
        }
        RunLoop.main.add(log, forMode: .common)

        func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
        }
        after(1.0) { panel.setExpanded(true) }
        after(2.5) { panel.setExpanded(false) }
        after(2.6) { panel.setExpanded(true) } // reopened while still closing
        after(4.0) { UserDefaults.standard.set("Large", forKey: "settings.shelf.size") }
        after(4.8) { UserDefaults.standard.removeObject(forKey: "settings.shelf.size") }
        after(5.6) { panel.island.destination = .shelf(.widgets) }
        after(6.4) { panel.setExpanded(false) }
        after(7.6) { app.terminate(nil) }
        withExtendedLifetime(log) { app.run() }
        return true
    }
}

/// SwiftUI controls inside a borderless, non-activating panel otherwise swallow
/// the first click (it activates the window instead of pressing the button).
@MainActor
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
