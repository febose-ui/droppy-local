import AppKit
import SwiftUI

/// Normally constrained like any window; review runs may be taller than the
/// display so a whole pane fits in one capture.
final class SettingsWindow: NSWindow {
    var allowsOversize = false

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        allowsOversize ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

/// The app's one ordinary window. The island stays the main surface.
@MainActor
final class SettingsWindowController {
    let model = SettingsModel()
    private let store: DroppyStore
    private let onReplayIntro: () -> Void
    private var window: SettingsWindow?
    private var closeObserver: NSObjectProtocol?

    private func releaseWindow() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window?.contentViewController = nil
        window = nil
    }

    init(store: DroppyStore, onReplayIntro: @escaping () -> Void = {}) {
        self.store = store
        self.onReplayIntro = onReplayIntro
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    @discardableResult
    func prepareWindow() -> SettingsWindow {
        if let window { return window }
        let host = NSHostingController(rootView: SettingsRootView(
            model: model,
            store: store,
            version: Self.version,
            onReplayIntro: onReplayIntro
        ))
        host.sceneBridgingOptions = [.toolbars, .title]

        let window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = host
        window.title = "Droppy Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(srgbRed: 0.094, green: 0.094, blue: 0.094, alpha: 1)
        window.minSize = NSSize(width: 980, height: 560)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1180, height: 780))
        window.center()
        window.setFrameAutosaveName("DroppySettingsWindow")
        self.window = window
        // Closed Settings let go of their window and every pane in it; the
        // next open builds them again. The model (route, search) is kept.
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.releaseWindow() }
        }
        return window
    }

    func show(_ route: SettingsRoute? = nil) {
        let window = prepareWindow()
        if let route { model.go(route) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Opens only the Settings window, with no island or menu bar item and with
/// throwaway preferences, so a pane can be captured without touching the
/// running app: `DROPPY_SETTINGS_REVIEW=shelf .build/release/DroppyApp`.
@MainActor
enum SettingsReview {
    static func runIfRequested() -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard let name = environment["DROPPY_SETTINGS_REVIEW"], let route = SettingsRoute(rawValue: name) else { return false }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let domain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SettingsReview").path ?? "DroppyApp.SettingsReview"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)

        let controller = SettingsWindowController(store: DroppyStore(defaults: defaults))
        let window = controller.prepareWindow()
        window.setFrameAutosaveName("")
        window.allowsOversize = true
        controller.model.go(route)
        controller.model.shortcutSheet = environment["DROPPY_SETTINGS_SHEET"].flatMap(ShortcutGroup.init(rawValue:))
        let size = (environment["DROPPY_SETTINGS_SIZE"] ?? "1470x923").split(separator: "x").compactMap { Double($0) }
        if size.count == 2 {
            window.setFrame(NSRect(x: 0, y: 0, width: size[0], height: size[1]), display: true)
        }
        if environment["DROPPY_SETTINGS_ACTIVE"] != nil {
            // Takes focus, so it's opt-in: sidebar and toggle colours only
            // show their real state on the key window.
            app.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderBack(nil)
        }
        withExtendedLifetime(controller) { app.run() }
        return true
    }
}
