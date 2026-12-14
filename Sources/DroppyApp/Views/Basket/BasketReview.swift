import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Review

@MainActor
enum BasketReview {
    /// `DROPPY_BASKET_REVIEW=empty|files|tucked`, from fixtures, never live files.
    static func runIfRequested() -> Bool {
        guard let mode = ProcessInfo.processInfo.environment["DROPPY_BASKET_REVIEW"] else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let domain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.BasketReview").path ?? "DroppyApp.BasketReview"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let store = ShelfTrayStore(defaults: defaults)
        if mode != "empty" {
            store.add(["/System/Applications/Notes.app", "/System/Applications/Mail.app", "/etc/hosts", "/etc/ssh/ssh_config"].map(URL.init(fileURLWithPath:)))
        }

        let model = BasketModel(store: store)
        model.isTucked = mode == "tucked"
        let panel = BasketPanel(model: model)
        panel.level = .normal
        panel.setFrame(NSRect(origin: NSPoint(x: 40, y: 40), size: mode == "tucked" ? BasketPanel.tuckedSize : BasketPanel.fullSize), display: false)
        panel.orderBack(nil)
        withExtendedLifetime(panel) { app.run() }
        return true
    }
}
