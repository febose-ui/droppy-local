import AppKit
import SwiftUI

/// Opt-in offscreen fixture for the menu-bar popup's launcher/utility chrome.
/// It exits before `AppDelegate`, so no status item, panel, hot key, permission
/// prompt or foreground activation is involved. Every injected preference,
/// shortcut, statistic and note is synthetic; the command itself is meant to be
/// run with `DROPPY_ISOLATED_REVIEW_ROOT` so even `AppStorage` reads land in the
/// throwaway review domain.
@MainActor
enum MenuBarPopupReview {
    static func runIfRequested() -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["DROPPY_MENU_POPUP_REVIEW_DIR"] else { return false }
        guard let review = AppRuntime.review else {
            fputs("DROPPY_MENU_POPUP_REVIEW_DIR requires DROPPY_ISOLATED_REVIEW_ROOT\n", stderr)
            exit(2)
        }
        renderAll(to: URL(fileURLWithPath: directory, isDirectory: true), reviewRoot: review.root)
        return true
    }

    private enum Variant: String, CaseIterable {
        case standard
        case long
    }

    private struct Fixture {
        let store: DroppyStore
        let displays: DisplaySummary
        let recipeStore: DropRecipeStore
        let recipeSession: DropRecipeSession
        let shortcuts: ShortcutCenter
        let stats: SystemStatsService
        let board: CommandCenterModel
    }

    private static func renderAll(to directory: URL, reviewRoot: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var manifest: [[String: Any]] = []
        for variant in Variant.allCases {
            for scheme in [ColorScheme.dark, .light] {
                let fixture = makeFixture(variant, reviewRoot: reviewRoot)
                let presentation = CommandCenterPresentation()
                let view = MenuBarPopupView(
                    store: fixture.store,
                    displays: fixture.displays,
                    recipeStore: fixture.recipeStore,
                    recipeSession: fixture.recipeSession,
                    shortcuts: fixture.shortcuts,
                    stats: fixture.stats,
                    commandCenterModel: fixture.board,
                    presentation: presentation,
                    onShowNotch: {},
                    onQuit: {},
                    onOpenSettings: {},
                    onOpenDropRecipes: {}
                )
                let name = "menu-popup-\(variant.rawValue)-\(scheme == .dark ? "dark" : "light").png"
                let size = capture(view, scheme: scheme, to: directory.appendingPathComponent(name))
                manifest.append([
                    "file": name,
                    "variant": variant.rawValue,
                    "appearance": scheme == .dark ? "dark" : "light",
                    "width": Double(size.width),
                    "height": Double(size.height),
                ])
                print("wrote \(name)")
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["captures": manifest], options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        }
    }

    private static func makeFixture(_ variant: Variant, reviewRoot: URL) -> Fixture {
        let label = variant.rawValue
        let domain = reviewRoot.appendingPathComponent("MenuPopupReview-\(label)-Preferences").path
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)

        if variant == .long {
            defaults.set(ShortcutCenter.none, forKey: ShortcutAction.toggleIsland.storageKey)
        }

        let store = DroppyStore(defaults: defaults)
        let noteText: String
        switch variant {
        case .standard:
            noteText = "Review the geography case study"
        case .long:
            noteText = "Finish the extended geography case-study revision plan, package the final fieldwork notes, and bring the printed comparison tables before tomorrow morning"
        }
        let note = IslandNote(text: noteText, isImportant: true, sortIndex: 0)
        store.notes = [note]
        store.pinnedNoteID = note.id

        let displays = DisplaySummary()
        displays.count = variant == .long ? 3 : 1

        let stats = SystemStatsService(
            batteryReader: {
                variant == .long
                    ? BatterySnapshot(hasBattery: true, level: 63, isCharging: false, isPluggedIn: false, timeRemainingMinutes: 187)
                    : BatterySnapshot(hasBattery: true, level: 82, isCharging: true, isPluggedIn: true, timeRemainingMinutes: 34)
            },
            cpuReader: { variant == .long ? 0.37 : 0.12 },
            memoryReader: {
                variant == .long
                    ? MemorySnapshot(usedBytes: 23_690_000_000, totalBytes: 68_719_476_736)
                    : MemorySnapshot(usedBytes: 11_180_000_000, totalBytes: 17_179_869_184)
            },
            startPolling: false
        )

        let recipeStore = DropRecipeStore(defaults: defaults)
        let historyURL = reviewRoot.appendingPathComponent("MenuPopupReview-\(label)-recent-batches.json")
        let historyStore = DropRecipeHistoryStore(fileURL: historyURL)
        let recipeSession = DropRecipeSession(
            store: recipeStore,
            historyStore: historyStore,
            pickDestination: { _ in nil },
            pickInputFiles: { [] },
            revealOutputs: { _ in }
        )

        return Fixture(
            store: store,
            displays: displays,
            recipeStore: recipeStore,
            recipeSession: recipeSession,
            shortcuts: ShortcutCenter(defaults: defaults),
            stats: stats,
            board: CommandCenterModel(defaults: defaults)
        )
    }

    /// Capture in an invisible borderless window far offscreen. The window is
    /// ordered only so Core Animation lays out exactly as it does for the real
    /// panel; it is transparent, ignores mouse events and is never activated.
    @discardableResult
    private static func capture<V: View>(_ view: V, scheme: ColorScheme, to url: URL) -> CGSize {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 360, height: 640)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: 360, height: 640),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        window.orderFrontRegardless()

        settle(hosting, in: window, passes: 2)
        let fitting = hosting.fittingSize
        let height = ceil(fitting.height.isFinite && fitting.height > 1 ? fitting.height : 640)
        let finalSize = CGSize(width: 360, height: height)
        hosting.frame = NSRect(origin: .zero, size: finalSize)
        window.setFrame(NSRect(x: -30000, y: -30000, width: finalSize.width, height: finalSize.height), display: false)
        settle(hosting, in: window, passes: 7)

        guard let representation = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            window.orderOut(nil)
            return finalSize
        }
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        if let png = representation.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
        window.orderOut(nil)
        window.contentView = nil
        return finalSize
    }

    private static func settle(_ hosting: NSView, in window: NSWindow, passes: Int) {
        for _ in 0..<passes {
            RunLoop.current.run(until: Date().addingTimeInterval(0.07))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }
}
