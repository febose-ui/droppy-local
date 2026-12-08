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
    typealias MainWork = @MainActor () -> Void
    typealias MainScheduler = @MainActor (@escaping MainWork) -> Void

    let model = SettingsModel()
    private let store: DroppyStore
    private let onReplayIntro: () -> Void
    private let enqueueOnMain: MainScheduler
    private var window: SettingsWindow?
    private var closeObserver: NSObjectProtocol?

    private func releaseWindow(_ closingWindow: SettingsWindow) {
        guard window === closingWindow else { return }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window = nil
        enqueueOnMain { [closingWindow] in
            closingWindow.contentViewController = nil
        }
    }

    init(store: DroppyStore,
         onReplayIntro: @escaping () -> Void = {},
         enqueueOnMain: @escaping MainScheduler = { work in Task { @MainActor in work() } }) {
        self.store = store
        self.onReplayIntro = onReplayIntro
        self.enqueueOnMain = enqueueOnMain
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
            forName: NSWindow.willCloseNotification, object: window, queue: nil
        ) { [weak self, weak window] _ in
            guard let window else { return }
            onMain { self?.releaseWindow(window) }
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
        if let directory = environment["DROPPY_SETTINGS_SNAPSHOT_DIR"] {
            renderEveryRoute(to: URL(fileURLWithPath: directory, isDirectory: true))
            exit(0)
        }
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

    /// Offscreen captures of every route, for checking layout (notably pt-PT
    /// compounds against fixed row widths) without touching the running app.
    /// `DROPPY_SETTINGS_SNAPSHOT_DIR=<dir> .build/release/DroppyApp
    /// -settings.language pt-PT` writes `settings-<route>.png` and exits.
    private static func renderEveryRoute(to url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let isLight = ProcessInfo.processInfo.environment["DROPPY_SETTINGS_SCHEME"] == "light"
        let colorScheme: ColorScheme = isLight ? .light : .dark
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        let domain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SettingsReview").path ?? "DroppyApp.SettingsReview"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let store = DroppyStore(defaults: defaults)
        let model = SettingsModel()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let size = CGSize(width: SettingsMetrics.contentWidth, height: 2000)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: size),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        window.setFrame(NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: size), display: true)

        for route in SettingsRoute.allCases {
            let root = SettingsRootView.pane(route, model: model, store: store,
                                             version: version, onReplayIntro: {})
                .environmentObject(model)
                .preferredColorScheme(colorScheme)
                .background(isLight ? DroppyUI.lightPageSurface : SettingsMetrics.background)
                .frame(width: size.width, height: size.height)
            let host = NSHostingController(rootView: root)
            window.contentView = host.view
            host.view.frame = NSRect(origin: .zero, size: size)
            window.orderFrontRegardless()
            for _ in 0..<6 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.08))
                host.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            guard let rep = host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds) else { continue }
            host.view.cacheDisplay(in: host.view.bounds, to: rep)
            if let data = rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]) {
                try? data.write(to: url.appendingPathComponent("settings-\(route.rawValue).png"))
                print("wrote settings-\(route.rawValue).png")
            }
        }
        window.orderOut(nil)
    }
}
