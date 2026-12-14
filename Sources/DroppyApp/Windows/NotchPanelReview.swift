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
        let domain = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyIslandReview-\(UUID().uuidString)").path
        let defaults = UserDefaults(suiteName: domain)!
        let oldArguments = UserDefaults.droppy.volatileDomain(forName: UserDefaults.argumentDomain)
        defer {
            UserDefaults.droppy.setVolatileDomain(oldArguments, forName: UserDefaults.argumentDomain)
            defaults.removePersistentDomain(forName: domain)
            CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            try? FileManager.default.removeItem(atPath: domain + ".plist")
        }
        func previewSize(_ value: String?) {
            var arguments = oldArguments
            if let value { arguments[SettingsKey.shelfSize] = value }
            UserDefaults.droppy.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.droppy)
        }
        let screen = NSScreen.screens.first!
        let panel = NotchPanel(store: DroppyStore(defaults: defaults), screen: screen)

        var last = ""
        let start = Date()
        let log = Timer(timeInterval: 0.02, repeats: true) { _ in
            // The timer is added to the main run loop below, so this is already
            // the main actor; assuming it avoids an asynchronous hop that would
            // capture the mutable line state across executor boundaries.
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

        func after(_ delay: TimeInterval, _ work: @escaping @MainActor @Sendable () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
        }
        after(1.0) {
            panel.setExpanded(true)
            print("programmatic-open nap-held=\(NapGate.shared.isHeld)")
        }
        after(2.5) { panel.setExpanded(false) }
        after(2.6) {
            panel.setExpanded(true)
            print("programmatic-reopen nap-held=\(NapGate.shared.isHeld)")
        } // reopened while still closing
        after(4.0) { previewSize("Large") }
        after(4.8) { previewSize(nil) }
        after(5.6) { panel.island.destination = .page(.clipboard) }
        after(6.4) { panel.setExpanded(false) }
        after(7.6) {
            panel.close()
            log.invalidate()
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(event, atStart: false)
            }
        }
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
