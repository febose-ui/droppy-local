import AppKit
import Combine
import CoreFoundation
import SwiftUI

/// The Help menu's small set of useful destinations. It is deliberately built
/// outside `setupMainMenu` so the dead-end regression is testable without
/// starting the app shell.
enum HelpMenuPlan {
    enum Destination: CaseIterable {
        case shortcuts
        case whatsNew
        case troubleshooting

        var title: String {
            switch self {
            case .shortcuts: L10n.s("Keyboard Shortcuts…")
            case .whatsNew: L10n.s("What’s New")
            case .troubleshooting: L10n.s("Troubleshooting")
            }
        }

        var action: Selector {
            switch self {
            case .shortcuts: #selector(AppDelegate.openKeyboardShortcuts(_:))
            case .whatsNew: #selector(AppDelegate.showWhatsNewFromMenu(_:))
            case .troubleshooting: #selector(AppDelegate.openTroubleshooting(_:))
            }
        }
    }

    static func makeItems(target: AnyObject?) -> [NSMenuItem] {
        Destination.allCases.map { destination in
            let item = NSMenuItem(title: destination.title, action: destination.action, keyEquivalent: "")
            item.target = target
            return item
        }
    }
}

@MainActor
final class OptionalPanelLifecycle<FloatingPanel: AnyObject, MenuPanel: AnyObject> {
    enum MenuRequest {
        case show(MenuPanel)
        case hide(MenuPanel)
    }

    let makeFloatingPanel: @MainActor () -> FloatingPanel
    let makeMenuPanel: @MainActor () -> MenuPanel
    let isMenuVisible: @MainActor (MenuPanel) -> Bool
    var floatingPanel: FloatingPanel?
    var menuPanel: MenuPanel?

    init(
        makeFloatingPanel: @escaping @MainActor () -> FloatingPanel,
        makeMenuPanel: @escaping @MainActor () -> MenuPanel,
        isMenuVisible: @escaping @MainActor (MenuPanel) -> Bool
    ) {
        self.makeFloatingPanel = makeFloatingPanel
        self.makeMenuPanel = makeMenuPanel
        self.isMenuVisible = isMenuVisible
    }

    func floatingPanelForUse() -> FloatingPanel {
        if let floatingPanel { return floatingPanel }
        let panel = makeFloatingPanel()
        floatingPanel = panel
        return panel
    }

    func menuRequest() -> MenuRequest {
        if let menuPanel, isMenuVisible(menuPanel) {
            return .hide(menuPanel)
        }
        return .show(menuPanelForUse())
    }

    func hideMenuIfPresent(_ hide: @MainActor (MenuPanel) -> Void) {
        guard let menuPanel else { return }
        hide(menuPanel)
    }

    func menuPanelForUse() -> MenuPanel {
        if let menuPanel { return menuPanel }
        let panel = makeMenuPanel()
        menuPanel = panel
        return panel
    }
}

/// Whether a mouse-down in this process is on one of Droppy's own windows
/// outside the menu popup. Clicks in other applications arrive through the
/// global monitor. The local check names concrete top-level windows rather than
/// hiding for every unknown window because SwiftUI menus open in separate
/// windows while Command Center's arrange menu is being used.
enum MenuOutsideClick {
    static func shouldHide(eventWindow: AnyObject?, menuWindow: AnyObject) -> Bool {
        guard let eventWindow, eventWindow !== menuWindow else { return false }
        return eventWindow is NotchPanel
            || eventWindow is SettingsWindow
            || eventWindow is FloatingPlayerPanel
            || eventWindow is BasketPanel
    }
}

struct MenuDismissalPlan: Equatable {
    var beginsMorph: Bool
    var schedulesCompletion: Bool

    /// A repeated dismiss while the short exit is already playing must still
    /// replace the pending completion. Otherwise the first completion is
    /// generation-invalidated and the menu can remain visible forever.
    static func make(isVisible: Bool, isDismissing: Bool) -> MenuDismissalPlan {
        MenuDismissalPlan(beginsMorph: isVisible && !isDismissing, schedulesCompletion: isVisible)
    }
}

/// Frame math for Command Center height changes after it is open. The window
/// itself never animates: growing reserves the final transparent area at once,
/// while shrinking waits for SwiftUI's shorter content morph so nothing clips.
enum MenuContentResize {
    static func overhead(windowHeight: CGFloat, boardHeight: CGFloat) -> CGFloat {
        max(0, windowHeight - boardHeight)
    }

    static func targetHeight(overhead: CGFloat, boardHeight: CGFloat) -> CGFloat {
        overhead + boardHeight
    }

    static func resizeDelay(targetHeight: CGFloat, currentHeight: CGFloat, reduceMotion: Bool) -> TimeInterval {
        guard targetHeight < currentHeight - 0.5, !reduceMotion else { return 0 }
        return CommandCenterMetrics.layoutAnimationDuration + (1.0 / 60.0)
    }

    static func framePreservingTop(currentFrame: NSRect, targetHeight: CGFloat, minimumY: CGFloat) -> NSRect {
        let top = currentFrame.maxY
        let available = max(1, top - minimumY)
        let height = min(max(1, targetHeight), available)
        return NSRect(x: currentFrame.minX, y: top - height, width: currentFrame.width, height: height)
    }
}

/// One island per display, a menu bar item, the floating player and a single
/// Settings window. The island is the app; Settings only opens on request.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = DroppyStore(notesDatabase: NotesDatabase.production())
    var statusItem: NSStatusItem?
    var clipboardStatusItem: NSStatusItem?
    var iconObserver: AnyCancellable?
    var notchPanels: [NotchPanel] = []
    lazy var optionalPanels = OptionalPanelLifecycle(
        makeFloatingPanel: { FloatingPlayerPanel() },
        makeMenuPanel: { AppDelegate.makeCommandCenterMenuPanel() },
        isMenuVisible: { $0.isVisible && !$0.presentation.isDismissing }
    )
    var basket: BasketController?
    /// Display IDs and frames the current islands were built for.
    var panelLayout: [DisplayLayout] = []
    var menuOutsideMonitors: [Any] = []
    var menuDismissalGeneration: UInt64 = 0
    var menuContentOverhead: CGFloat?
    var menuContentResizeGeneration: UInt64 = 0
    var displaySyncTimer: Timer?
    var displaySyncStableChecks = 0
    /// The "Show the island on" choice the panels were built for.
    var panelChoice = IslandDisplays.choice
    let displaySummary = DisplaySummary()
    lazy var settingsWindow = SettingsWindowController(store: store) { [weak self] in
        self?.showIntro()
    }
    var settingsObserver: NSObjectProtocol?
    var appliedDockIcon: Bool?
    /// False for a second copy that yielded to the running one at launch.
    var ownsSharedState = false
    /// Sequence on the opt-in open-latency trigger; paired by the log parser.
    var probeSequence = 0

    let agentMenuBarItem = AgentMenuBarItem()

    /// The first busy turn already lays out the island. Menu construction and
    /// status-item insertion are useful only after that first frame; keeping
    /// them out of the launch path slices one long startup turn into small ones.
    nonisolated static let deferredMenuAndStatusDelay: TimeInterval = 0.05

    /// In /Applications or ~/Applications, not a build folder.
    static func isInstalledCopy(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent().standardizedFileURL.path
        return folder == "/Applications" || folder == (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // App Nap stays on while idle; `NapGate` holds it off only while the
        // pointer is near a notch or an island is open.
        MainRunLoopMonitor.shared.start()
        _ = IslandMenuTracking.shared
        // `open "/Applications/Droppy Local.app" --args --register-login-item`:
        // the installer's one-shot way to point Open at Login at this copy.
        // Only an installed copy registers; a build-folder copy never does.
        if CommandLine.arguments.contains("--register-login-item"), Self.isInstalledCopy(Bundle.main.bundleURL) {
            store.launchAtLogin = true
            LaunchAtLoginService.shared.setEnabled(true)
        }
        if ProcessInfo.processInfo.environment["DROPPY_WATCHDOG_PINGS"] == "1" {
            MainThreadWatchdog.shared.start()
        }
        // One island per Mac: a second copy would stack panels on the notch.
        if !AppRuntime.isIsolated, let identifier = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }
        // Only a copy that got past the check owns the clipboard history, notes
        // and agent socket on disk. A copy that quits here must not write them.
        ownsSharedState = true

        NSApp.setActivationPolicy(ReviewTrayRoute.activationPolicy)
        // Re-assert the stored language override (writes AppleLanguages in our
        // defaults domain) before any view draws.
        L10n.applyOverride(UserDefaults.droppy.string(forKey: SettingsKey.language))
        let startupBegan = ProcessInfo.processInfo.systemUptime
        var phaseBegan = startupBegan
        func startupPhase(_ name: String) {
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("startup-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        scheduleDeferredMenuAndStatusItem()
        startupPhase("menu-status-scheduled")
        setupPanels()
        startupPhase("panels")
        // The agents show on the pill and in the menu bar, so they are read
        // for the whole app, not only while their page is open.
        agentMenuBarItem.onOpenAgents = { [weak self] in self?.openAgents() }
        agentMenuBarItem.onOpenDroppyMenu = { [weak self] in self?.statusItemClicked() }
        agentMenuBarItem.onOpenSettings = { [weak self] in self?.openSettings() }
        startupPhase("agent-menu-callbacks")
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(openIsland),
            name: .droppyOpenNotch,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(openSettings(_:)),
            name: .droppyOpenSettings,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(openDropRecipes),
            name: .droppyOpenDropRecipes,
            object: nil
        )
        NotificationCenter.default.addObserver(forName: .droppyOpenPage, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?["tab"] as? String, let tab = NotchHUDView.Tab(rawValue: raw) else { return }
            Task { @MainActor in self?.activeNotchPanel?.open(at: .page(tab)) }
        }
        // The Command Center's Pulse tile asks the launcher to open. Pulse is
        // opt-in, so an off launcher says where to enable it instead of failing
        // silently. Nothing here enables a feature or requests a permission.
        NotificationCenter.default.addObserver(forName: .droppyCommandCenterLaunch, object: nil, queue: .main) { _ in
            Task { @MainActor in
                guard LauncherCenter.shared.isEnabled else {
                    LiveActivityCenter.shared.announce(L10n.s("Pulse is off"), symbol: "bolt.slash", tint: "#FF9F0A")
                    return
                }
                LauncherCenter.shared.open()
            }
        }
        // Debug-only, cross-process open trigger. In a normal or isolated launch
        // this is a no-op; see OpenLatencyProbe for the gate.
        installOpenProbe()
        installPageProbe()
        installRuntimeEnergyProbe()
        startupPhase("observers-probe")
        startupPhase("hotkeys-deferred")
        startDisplaySync()
        showIntroIfNeeded()
        startupPhase("display-intro")
        applySettings(includeServiceSettings: false)
        startupPhase("apply-settings")
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applySettings() }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applySettings() }
        }
        if ProcessInfo.processInfo.environment["DROPPY_OPEN_SETTINGS"] != nil {
            openSettings()
        }
        AppRuntime.recordReviewReady(frames: notchPanels.map(\.frame), startupMilliseconds: (ProcessInfo.processInfo.systemUptime - startupBegan) * 1000)
        ValidationRecorder.event("startup-ready", fields: ["milliseconds": String((ProcessInfo.processInfo.systemUptime - startupBegan) * 1000)])
        scheduleDeferredStartupServices()
        startupPhase("deferred-scheduled")
        // Review only: opens the shelf and holds it open for a capture.
        if ProcessInfo.processInfo.environment["DROPPY_OPEN_SHELF"] != nil, let panel = activeNotchPanel {
            panel.island.lastInteraction = .distantFuture
            panel.setExpanded(true)
        }
    }


}


extension Notification.Name {
    static let droppyOpenNotch = Notification.Name("droppy.openNotch")
    static let droppyOpenSettings = Notification.Name("droppy.openSettings")
    static let droppyOpenDropRecipes = Notification.Name("droppy.openDropRecipes")
    /// userInfo["tab"] is a `NotchHUDView.Tab` raw value.
    static let droppyOpenPage = Notification.Name("droppy.openPage")
    /// Local hop from the Darwin notify callback to the main-actor handler.
    static let droppyProbeOpenIsland = Notification.Name("droppy.probeOpenIsland")
    /// Isolated-review-only hop for the page-switch probe.
    static let droppyProbePageSwitch = Notification.Name("droppy.probePageSwitch")
    /// Isolated-review-only hop for the runtime energy probe.
    static let droppyProbeRuntimeEnergy = Notification.Name("droppy.probeRuntimeEnergy")
}

/// Gate and naming for the scripted island-open probe. Kept as a pure helper so
/// the gating rules are unit-testable without launching an app or pressing a key.
enum OpenLatencyProbe {
    /// Darwin notify name posted by `scripts/probe-open-latency-post.c`.
    static let notificationName = "droppy.probeOpenIsland"

    /// The trigger is armed only with both an explicit debug flag and a
    /// validation log. A real launch needs nothing else; an isolated review
    /// launch must also opt into probe measurement explicitly, so snapshots and
    /// ordinary review renders never observe the notification accidentally.
    static func isEnabled(isolated: Bool, environment: [String: String]) -> Bool {
        guard environment["DROPPY_OPEN_PROBE"] == "1",
              let log = environment["DROPPY_VALIDATION_LOG"], !log.isEmpty else { return false }
        return !isolated || environment["DROPPY_OPEN_PROBE_ISOLATED"] == "1"
    }
}

/// One display as the islands see it; a change in either value needs a rebuild.
enum DisplaySyncSchedule {
    /// Twelve 5-second checks cover the first unstable minute after launch or
    /// a layout rebuild. Afterwards screen-parameter notifications carry the
    /// changes, so the fallback timer stops instead of polling forever.
    static func interval(stableChecks: Int) -> TimeInterval? {
        stableChecks >= 12 ? nil : 5
    }

    static func tolerance(forInterval interval: TimeInterval) -> TimeInterval {
        interval >= 30 ? 5 : 1
    }
}

struct DisplayLayout: Equatable {
    let id: CGDirectDisplayID
    let frame: NSRect

    @MainActor
    static func current() -> [DisplayLayout] {
        NSScreen.screens.map { screen in
            DisplayLayout(
                id: (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                frame: screen.frame
            )
        }
    }
}
