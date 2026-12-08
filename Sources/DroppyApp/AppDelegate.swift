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

    private let makeFloatingPanel: @MainActor () -> FloatingPanel
    private let makeMenuPanel: @MainActor () -> MenuPanel
    private let isMenuVisible: @MainActor (MenuPanel) -> Bool
    private var floatingPanel: FloatingPanel?
    private var menuPanel: MenuPanel?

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

    private func menuPanelForUse() -> MenuPanel {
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
    private let store = DroppyStore(notesDatabase: NotesDatabase.production())
    private var statusItem: NSStatusItem?
    private var clipboardStatusItem: NSStatusItem?
    private var iconObserver: AnyCancellable?
    private var notchPanels: [NotchPanel] = []
    private lazy var optionalPanels = OptionalPanelLifecycle(
        makeFloatingPanel: { FloatingPlayerPanel() },
        makeMenuPanel: { AppDelegate.makeCommandCenterMenuPanel() },
        isMenuVisible: { $0.isVisible && !$0.presentation.isDismissing }
    )
    private var basket: BasketController?
    /// Display IDs and frames the current islands were built for.
    private var panelLayout: [DisplayLayout] = []
    private var menuOutsideMonitors: [Any] = []
    private var menuDismissalGeneration: UInt64 = 0
    private var menuContentOverhead: CGFloat?
    private var menuContentResizeGeneration: UInt64 = 0
    private var displaySyncTimer: Timer?
    private var displaySyncStableChecks = 0
    private let displaySummary = DisplaySummary()
    private lazy var settingsWindow = SettingsWindowController(store: store) { [weak self] in
        self?.showIntro()
    }
    private var settingsObserver: NSObjectProtocol?
    private var appliedDockIcon: Bool?
    /// False for a second copy that yielded to the running one at launch.
    private var ownsSharedState = false
    /// Sequence on the opt-in open-latency trigger; paired by the log parser.
    private var probeSequence = 0

    private let agentMenuBarItem = AgentMenuBarItem()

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

    private func scheduleDeferredMenuAndStatusItem() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.deferredMenuAndStatusDelay) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                var phaseBegan = ProcessInfo.processInfo.systemUptime
                self.setupMainMenu()
                ValidationRecorder.event("deferred-startup-phase", fields: [
                    "phase": "main-menu",
                    "milliseconds": String((ProcessInfo.processInfo.systemUptime - phaseBegan) * 1000),
                ])
                phaseBegan = ProcessInfo.processInfo.systemUptime
                if !AppRuntime.isIsolated { self.setupStatusItem() }
                self.agentMenuBarItem.start(hostItem: self.statusItem)
                ValidationRecorder.event("deferred-startup-phase", fields: [
                    "phase": "status-item",
                    "milliseconds": String((ProcessInfo.processInfo.systemUptime - phaseBegan) * 1000),
                ])
            }
        }
    }

    private func scheduleDeferredStartupServices() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            Task { @MainActor in await self?.startDeferredStartupServices() }
        }
    }

    private func startDeferredStartupServices() async {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        // Global chords and folder/watch services are important, but none of
        // them lays out the first island frame. Registering them after the
        // launch path keeps their IO and event-tap setup out of startup-ready;
        // a quarter-second deferral is not user-visible for a global shortcut.
        setupHotkeys()
        applyServiceSettings()
        func deferredPhase(_ name: String) {
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("deferred-startup-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        AgentMonitor.shared.startBackgroundPolling()
        // bin/agent-hook talks to the notch here: approvals for the Agents page.
        // Hooked sessions are kept as laps in ~/.notchagent/data.db again (no
        // Laps page): the session sheet, checkpoints and hand-offs read them.
        // The overlap watch stays off with its card.
        if !AppRuntime.isIsolated {
            AgentHub.shared.attach(LapRecorder())
            // A git snapshot before each approved command, for "Undo to checkpoint".
            AgentHub.shared.checkpointer = { repo, label in
                guard SettingsKey.bool("settings.agents.checkpoints", default: true) else { return nil }
                return await Task.detached(priority: .userInitiated) { AgentCheckpoints.take(in: repo, label: label) }.value
            }
            AgentHub.shared.startServer()
            startAwayWatch()
            NoteReminders.shared.openNotes = { [weak self] in self?.activeNotchPanel?.open(at: .page(.notes)) }
            NoteReminders.shared.start(store: store)
        }
        deferredPhase("agents")
        LyricsService.shared.start()
        await Task.yield()
        deferredPhase("lyrics")
        basket = BasketController()
        await Task.yield()
        deferredPhase("basket-controller")
        LiveActivityCenter.shared.start()
        await Task.yield()
        deferredPhase("basket-live-activity")
        // The isolated tray route runs nothing that watches other apps or
        // listens for other processes; see `ReviewTrayRoute`.
        let reviewTray = ReviewTrayRoute.active != nil
        if !reviewTray {
            // Meetings only watches public window titles; it requests no permission.
            CallMonitor.shared.start()
            await Task.yield()
            deferredPhase("call-monitor")
            // All parity droplets are local; their enable keys decide what starts.
            DropletRegistry.shared.startAll()
            DropletsParityB.startAll()
            deferredPhase("droplets")
            // Finder's "Send to Droppy Local Basket" service and the opt-in local
            // MCP server. The server is off by default and every write asks here.
            // An isolated copy must not answer Finder for the installed app.
            if !AppRuntime.isIsolated {
                NSRegisterServicesProvider(DroppyServiceProvider(), DroppyServiceProvider.portName)
            }
            MCPServer.shared.onWriteApproval = { completion in
                onMain {
                    MCPApprovalController.shared.ask(
                        L10n.s("A connected tool wants to change your basket, clipboard or timers."),
                        completion: completion
                    )
                }
            }
            await Task.yield()
            deferredPhase("services-provider")
            MCPServer.shared.startIfEnabled()
            // A client driving the app over pipes opts in once, at launch:
            // `--mcp-stdio` or `DROPPY_MCP_STDIO=1`. The flag itself is the opt-in,
            // so this starts even while the Settings switch is off.
            if MCPServer.stdioRequested(arguments: CommandLine.arguments,
                                        environment: ProcessInfo.processInfo.environment) {
                MCPServer.shared.startStdioSession()
            }
            deferredPhase("mcp")
            await Task.yield()
            // Pulse is opt-in: start() only registers its global key when the owner
            // has turned it on in Settings. It never prompts for Accessibility.
            LauncherCenter.shared.start()
        }
        basket?.applySettings()
        if !AppRuntime.isIsolated { WhatsNewWindowController.shared.showIfNeeded() }
        deferredPhase("launcher-settings")
        if let basket { ReviewTrayRoute.run(store: basket.store(forSlot: 0)) }
    }

    /// Pushes the Settings window's choices onto the live app.
    private func applySettings(includeServiceSettings: Bool = true) {
        if IslandDisplays.choice != panelChoice, !notchPanels.isEmpty { setupNotchPanels() }
        AgentMonitor.shared.settingsChanged()
        basket?.applySettings()
        NotchCover.shared.apply()
        LyricsService.shared.settingsChanged()
        if includeServiceSettings { applyServiceSettings() }
        applyClipboardStatusItem()
        // Setting isVisible writes to defaults itself, which would land back here.
        let visibility = AppVisibilityGuard.resolved(
            menuBar: SettingsKey.bool(SettingsKey.menuBarIcon, default: true),
            dock: SettingsKey.bool(SettingsKey.dockIcon, default: AppVisibilityGuard.dockIconVisibleByDefault)
        )
        if visibility.repaired {
            UserDefaults.droppy.set(true, forKey: SettingsKey.menuBarIcon)
        }
        if statusItem?.isVisible != visibility.menuBar {
            statusItem?.isVisible = visibility.menuBar
            agentMenuBarItem.refreshPresentation()
        }
        if appliedDockIcon != visibility.dock,
           ReviewTrayRoute.active == nil,
           !FilePreviewWindow.shared.isFullScreen {
            appliedDockIcon = visibility.dock
            NSApp.setActivationPolicy(visibility.dock ? .regular : .accessory)
        }
        notchPanels.forEach { $0.applySettings() }
    }

    /// Settings for services that are not needed to construct the first
    /// island frame. Preference changes still apply them immediately; only
    /// the initial launch defers this once.
    private func applyServiceSettings() {
        ClipboardSync.shared.apply()
        ScreenshotMonitorService.shared.applySettings()
        TrackedFolders.shared.applySettings()
        ShortcutCenter.shared.reloadIfChanged()
    }

    @objc private func openSettings(_ sender: Any? = nil) {
        hideMenu()
        settingsWindow.show((sender as? Notification)?.object as? SettingsRoute)
    }

    @objc private func openDropRecipes() {
        hideMenu()
        DropRecipesWindowController.shared.show()
    }

    /// Key equivalents for the Settings window, including paste in its search
    /// fields; an accessory app has none of these by default.
    private func setupMainMenu() {
        let main = NSMenu()
        if #available(macOS 15.2, *) { main.automaticallyInsertsWritingToolsItems = false }
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            if #available(macOS 15.2, *) { menu.automaticallyInsertsWritingToolsItems = false }
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        let settings = NSMenuItem(title: L10n.s("Settings…"), action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.target = self
        submenu(AppIdentity.displayName, [settings, .separator(), NSMenuItem(title: L10n.f("Quit %@", AppIdentity.displayName), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")])
        submenu(L10n.s("File"), [NSMenuItem(title: L10n.s("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")])
        submenu(L10n.s("Edit"), [
            NSMenuItem(title: L10n.s("Undo"), action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: L10n.s("Redo"), action: Selector(("redo:")), keyEquivalent: "Z"),
            .separator(),
            NSMenuItem(title: L10n.s("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: L10n.s("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: L10n.s("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: L10n.s("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        let fullScreen = NSMenuItem(title: L10n.s("Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        submenu(L10n.s("View"), [
            NSMenuItem(title: L10n.s("Toggle Sidebar"), action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s"),
            fullScreen,
        ])
        submenu(L10n.s("Window"), [NSMenuItem(title: L10n.s("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"), NSMenuItem(title: L10n.s("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")])
        submenu(L10n.s("Help"), HelpMenuPlan.makeItems(target: self))
        NSApp.mainMenu = main
    }

    @objc func openKeyboardShortcuts(_ sender: Any? = nil) {
        openSettingsRoute(.shortcuts)
    }

    @objc func openTroubleshooting(_ sender: Any? = nil) {
        openSettingsRoute(.about)
    }

    @objc func showWhatsNewFromMenu(_ sender: Any? = nil) {
        WhatsNewWindowController.shared.showCurrentVersion()
    }

    private func openSettingsRoute(_ route: SettingsRoute) {
        hideMenu()
        settingsWindow.show(route)
    }

    private func showIntroIfNeeded() {
        guard IntroCenter.shouldShow() else { return }
        IntroCenter.markShown()
        showIntro()
    }

    private func showIntro() {
        IntroWindowController.shared.show(
            openIsland: { [weak self] in self?.activeNotchPanel?.setExpanded(true) },
            openSettings: { [weak self] in self?.openSettingsRoute(.general) }
        )
    }

    /// Displays can arrive late or be rearranged without a notification we see.
    /// Reconcile the island set every few seconds so every screen always has one.
    private func startDisplaySync() {
        displaySyncStableChecks = 0
        scheduleDisplaySync()
    }

    /// macOS already posts `didChangeScreenParametersNotification`; the timer
    /// is only a bounded recovery pass for displays still settling after launch
    /// or a rebuild. Once the layout has stayed stable for a minute it stops,
    /// leaving no permanent display polling timer in the idle app.
    private func scheduleDisplaySync() {
        guard let interval = DisplaySyncSchedule.interval(stableChecks: displaySyncStableChecks) else {
            displaySyncTimer?.invalidate()
            displaySyncTimer = nil
            return
        }
        if let displaySyncTimer, abs(displaySyncTimer.timeInterval - interval) < 0.01 { return }
        displaySyncTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncDisplays() }
        }
        timer.tolerance = DisplaySyncSchedule.tolerance(forInterval: interval)
        RunLoop.main.add(timer, forMode: .common)
        displaySyncTimer = timer
    }

    private func syncDisplays() {
        NotchCover.shared.apply()
        displaySummary.count = NSScreen.screens.count
        // Screen-parameter notifications also fire for changes that don't move
        // any display; rebuilding then would close an open island mid-use.
        if DisplayLayout.current() != panelLayout {
            setupNotchPanels()
            displaySyncStableChecks = 0
        } else {
            displaySyncStableChecks += 1
        }
        scheduleDisplaySync()
    }

    /// "While you were gone": once a minute, how long since the last keyboard
    /// or mouse input. Reads a system counter; needs no permission.
    private func startAwayWatch() {
        let timer = Timer(timeInterval: 60, repeats: true) { _ in
            let any = CGEventType(rawValue: ~0) ?? .null
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
            onMain { AgentHub.shared.noteIdle(idle) }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
    }

    /// "Clear history on quit" empties the history file the running copy uses,
    /// so only the copy that owns it may do that.
    static func clearsClipboardOnQuit(ownsSharedState: Bool, clearOnQuit: Bool) -> Bool {
        ownsSharedState && clearOnQuit
    }

    func applicationWillTerminate(_ notification: Notification) {
        if ownsSharedState {
            AgentHub.shared.stopServer()
            store.flushNotes()
        }
        AwakeService.shared.setActive(false)
        AwakeService.shared.setLidClosedActive(false)
        ShortcutCenter.shared.stop()
        LauncherCenter.shared.stop()
        CallMonitor.shared.stop()
        DropletRegistry.shared.stopAll()
        DropletsParityB.stopAll()
        MCPServer.shared.stop()
        if Self.clearsClipboardOnQuit(
            ownsSharedState: ownsSharedState,
            clearOnQuit: SettingsKey.bool(SettingsKey.clearOnQuit, default: false)
        ) {
            ClipboardService.shared.clearAll()
        }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        for monitor in menuOutsideMonitors { NSEvent.removeMonitor(monitor) }
        menuOutsideMonitors.removeAll()
        displaySyncTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        activeNotchPanel?.setExpanded(true)
        return false
    }

    /// The island on the display the pointer is using, or the main display.
    private var activeNotchPanel: NotchPanel? {
        let mouse = NSEvent.mouseLocation
        return notchPanels.first { NotchPanel.pointerHolds(mouse, frame: $0.display.frame, margin: 0) }
            ?? notchPanels.first { $0.display == NSScreen.main }
            ?? notchPanels.first
    }

    @objc private func openIsland() {
        activeNotchPanel?.setExpanded(true)
    }

    private func openAgents() {
        activeNotchPanel?.open(at: .agents)
    }

    /// The "Show the island on" choice the panels were built for.
    private var panelChoice = IslandDisplays.choice

    @objc private func screensChanged() {
        displaySyncStableChecks = 0
        scheduleDisplaySync()
        syncDisplays()
    }

    /// One island per display, rebuilt when displays are added or removed.
    private func setupNotchPanels() {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        func panelPhase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("panel-startup-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        for panel in notchPanels {
            panel.orderOut(nil)
            panel.close()
        }
        notchPanels = IslandDisplays.screens().map { NotchPanel(store: store, screen: $0) }
        panelPhase("notch-panel-init")
        panelChoice = IslandDisplays.choice
        notchPanels.forEach { $0.applySettings() }
        panelPhase("notch-apply-settings")
        panelLayout = DisplayLayout.current()
        displaySummary.count = NSScreen.screens.count
        panelPhase("display-layout")
    }

    private func setupPanels() {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        func panelPhase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("panel-startup-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        setupNotchPanels()
        panelPhase("notch-panels-total")
    }

    private static func makeCommandCenterMenuPanel() -> CommandCenterMenuPanel {
        let panel = CommandCenterMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 510),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isFloatingPanel = true
        // isFloatingPanel resets the level, so set it afterwards.
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private func installMenuContentIfNeeded(_ panel: CommandCenterMenuPanel) {
        guard panel.makeContent == nil else { return }
        let store = self.store
        let displays = displaySummary
        let presentation = panel.presentation
        panel.onEscape = { [weak self] in self?.hideMenu() }
        // Built when the menu opens and dropped when it closes.
        panel.makeContent = { [weak self, weak panel] in NSHostingView(rootView: MenuBarPopupView(
            store: store,
            displays: displays,
            recipeStore: .shared,
            recipeSession: .shared,
            presentation: presentation,
            onShowNotch: { [weak self] in
                self?.hideMenu()
                self?.activeNotchPanel?.setExpanded(true)
            },
            onQuit: {
                NSApp.terminate(nil)
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onBoardHeightChange: { [weak self, weak panel] height in
                guard let self, let panel else { return }
                self.menuBoardHeightChanged(height, panel: panel)
            },
            onOpenDropRecipes: { [weak self] in
                self?.openDropRecipes()
            }
        )) }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: 30)
        item.autosaveName = "DroppyLocalMain"
        item.button?.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: AppIdentity.displayName)
        item.button?.image?.isTemplate = true
        item.button?.toolTip = L10n.s("Droppy Local")
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        statusItem = item
        iconObserver = store.$menuIcon.sink { [weak item] icon in
            item?.button?.image = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: AppIdentity.displayName)
            item?.button?.image?.isTemplate = true
        }
    }

    private func setupHotkeys() {
        ShortcutCenter.shared.perform = { [weak self] in self?.performShortcut($0) }
        ShortcutCenter.shared.registerAll()
        if let path = ProcessInfo.processInfo.environment["DROPPY_VALIDATION_LOG"] {
            let center = ShortcutCenter.shared
            let report: [String: Any] = ["bundleID": Bundle.main.bundleIdentifier ?? "", "bundlePath": Bundle.main.bundlePath,
                "loginEnabled": LaunchAtLoginService.shared.isEnabled,
                "hotkeys": center.combos.map { ["action": $0.key.rawValue, "combo": $0.value.display, "refused": center.refused.contains($0.key)] }]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
        }
    }

    /// Arms the scripted open trigger only for an opted-in, non-isolated launch
    /// with a validation log. The Darwin notify callback hops to the main actor
    /// and re-posts locally, so the handler runs on the same thread as a real
    /// Carbon hotkey and calls the exact same `performShortcut` callback.
    private func installOpenProbe() {
        guard OpenLatencyProbe.isEnabled(
            isolated: AppRuntime.isIsolated,
            environment: ProcessInfo.processInfo.environment
        ) else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                onMain { NotificationCenter.default.post(name: .droppyProbeOpenIsland, object: nil) }
            },
            OpenLatencyProbe.notificationName as CFString,
            nil,
            .deliverImmediately
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(probeOpenIsland),
            name: .droppyProbeOpenIsland,
            object: nil
        )
    }

    @objc private func probeOpenIsland() {
        ValidationRecorder.openTrigger(sequence: probeSequence)
        probeSequence += 1
        // The same callback the ⇧⌘D hotkey uses; no shortcut key is pressed.
        performShortcut(.toggleIsland)
    }

    /// `droppy-local:` URLs from Shortcuts, Alfred or the command line. The
    /// router validates every command; nothing here opens arbitrary files or
    /// runs arbitrary code.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch DroppyURLRouter.parse(url) {
            case .success(let command):
                onMain { DroppyURLActionHandler.shared.handle(command) }
            case .failure:
                break
            }
        }
    }

    private func performShortcut(_ action: ShortcutAction) {
        ValidationRecorder.event("shortcut", fields: ["action": action.rawValue])
        switch action {
        case .toggleIsland: activeNotchPanel?.toggle()
        case .shelfNowPlaying: activeNotchPanel?.open(at: .shelf(.nowPlaying))
        case .floatingPlayer: optionalPanels.floatingPanelForUse().toggle()
        case .lockNowPlaying: NowPlayingLockWindowController.shared.toggle()
        case .callBasket: basket?.callToPointer()
        case .closeBaskets: basket?.putAway()
        case .newBasket: basket?.newAtPointer()
        case .gatherBaskets: basket?.gatherAtPointer()
        case .openClipboard: activeNotchPanel?.open(at: .clipboard)
        case .pauseClipboard: ClipboardService.shared.isPaused.toggle()
        case .clearClipboard: ClipboardService.shared.clearAll()
        case .newNote: activeNotchPanel?.open(at: .newNote)
        }
    }

    /// Clipboard pane's "Menu bar" location.
    private func applyClipboardStatusItem() {
        let wanted = SettingsKey.bool(SettingsKey.clipboardMenuBar, default: false)
        if wanted, clipboardStatusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: L10n.s("Clipboard"))
            item.button?.image?.isTemplate = true
            item.button?.target = self
            item.button?.action = #selector(clipboardItemClicked)
            clipboardStatusItem = item
        } else if !wanted, let item = clipboardStatusItem {
            NSStatusBar.system.removeStatusItem(item)
            clipboardStatusItem = nil
        }
    }

    @objc private func clipboardItemClicked() {
        activeNotchPanel?.open(at: .clipboard)
    }

    @objc private func statusItemClicked() {
        switch optionalPanels.menuRequest() {
        case .hide:
            hideMenu()
        case .show(let panel):
            showMenu(panel)
        }
    }

    private func showMenu(_ menuPanel: CommandCenterMenuPanel) {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return }
        installMenuContentIfNeeded(menuPanel)
        menuDismissalGeneration &+= 1
        menuPanel.presentation.isDismissing = false
        let wasMounted = menuPanel.isContentMounted
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        menuPanel.mountContent()
        let size = NSSize(width: 360, height: ceil(menuPanel.contentView?.fittingSize.height ?? 510))
        menuContentResizeGeneration &+= 1
        if !wasMounted {
            let configuration = CommandCenterConfiguration.load()
            let initialBoardHeight = CommandCenterMetrics.boardHeight(
                tileCount: configuration.tiles(on: .playback).count,
                layout: configuration.layout
            )
            menuContentOverhead = MenuContentResize.overhead(windowHeight: size.height, boardHeight: initialBoardHeight)
        }
        let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let x = min(max(buttonRect.midX - size.width / 2, screen.visibleFrame.minX + 10), screen.visibleFrame.maxX - size.width - 10)
        let y = max(screen.visibleFrame.minY + 10, buttonRect.minY - size.height - 8)
        let finalFrame = NSRect(origin: NSPoint(x: x, y: y), size: size)
        // The window is final-sized before it appears. MenuBarPopupView scales
        // and fades its SwiftUI content inside it, so presentation never forces
        // a full-window layout pass on every frame the way the old animated
        // window resize did.
        menuPanel.alphaValue = 1
        menuPanel.setFrame(finalFrame, display: false)
        menuPanel.makeKeyAndOrderFront(nil)
        if wasMounted {
            // A mid-dismissal reopen already has a view tree, so there is no
            // `onAppear` to drive it. Start the reversal only once the panel is
            // visible again; otherwise the first frames are spent offscreen.
            withAnimation(IslandMotion.menuPresentationAnimation(reduceMotion: IslandMotion.systemReduceMotion)) {
                menuPanel.presentation.presented = true
            }
        }

        if menuOutsideMonitors.isEmpty {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            var monitors: [Any] = []
            if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
                Task { @MainActor in self?.hideMenu() }
            }) {
                monitors.append(global)
            }
            // A global monitor never sees clicks inside Droppy itself. The
            // local one closes the menu when the owner clicks the island or
            // Settings, while preserving clicks on the menu panel.
            if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self, weak menuPanel] event in
                if let menuPanel, MenuOutsideClick.shouldHide(eventWindow: event.window, menuWindow: menuPanel) {
                    Task { @MainActor in self?.hideMenu() }
                }
                return event
            }) {
                monitors.append(local)
            }
            menuOutsideMonitors = monitors
        }
    }

    private func menuBoardHeightChanged(_ boardHeight: CGFloat, panel: CommandCenterMenuPanel) {
        guard panel.isVisible else { return }
        if menuContentOverhead == nil {
            menuContentOverhead = MenuContentResize.overhead(windowHeight: panel.frame.height, boardHeight: boardHeight)
        }
        guard let overhead = menuContentOverhead else { return }
        let targetHeight = MenuContentResize.targetHeight(overhead: overhead, boardHeight: boardHeight)
        guard abs(targetHeight - panel.frame.height) > 0.5 else { return }

        let reduceMotion = IslandMotion.systemReduceMotion
        let delay = MenuContentResize.resizeDelay(
            targetHeight: targetHeight,
            currentHeight: panel.frame.height,
            reduceMotion: reduceMotion
        )
        let screenMinimumY = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.minY
        let minimumY = (screenMinimumY ?? 0) + 10
        // A real board-height change supersedes any pending shrink even when the
        // new target already matches the window (for example large → small →
        // large again before the first delayed shrink lands).
        menuContentResizeGeneration &+= 1
        let generation = menuContentResizeGeneration

        let targetFrame = MenuContentResize.framePreservingTop(
            currentFrame: panel.frame,
            targetHeight: targetHeight,
            minimumY: minimumY
        )
        guard targetFrame.height != panel.frame.height else { return }

        if delay == 0 {
            panel.setFrame(targetFrame, display: false)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak panel] in
                guard let self, let panel, panel.isVisible,
                      self.menuContentResizeGeneration == generation else { return }
                panel.setFrame(targetFrame, display: false)
            }
        }
    }

    private func hideMenu() {
        menuContentResizeGeneration &+= 1
        for monitor in menuOutsideMonitors { NSEvent.removeMonitor(monitor) }
        menuOutsideMonitors.removeAll()
        menuDismissalGeneration &+= 1
        let generation = menuDismissalGeneration
        optionalPanels.hideMenuIfPresent { panel in
            let plan = MenuDismissalPlan.make(isVisible: panel.isVisible, isDismissing: panel.presentation.isDismissing)
            guard plan.schedulesCompletion else { return }
            let reduceMotion = IslandMotion.systemReduceMotion
            let duration = IslandMotion.menuDismissalUnmountDelay(reduceMotion: reduceMotion)
            if plan.beginsMorph {
                panel.presentation.isDismissing = true
                withAnimation(IslandMotion.menuDismissalAnimation(reduceMotion: reduceMotion)) {
                    panel.presentation.presented = false
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak panel] in
                guard let self, let panel, self.menuDismissalGeneration == generation else { return }
                panel.orderOut(nil)
                panel.presentation.isDismissing = false
            }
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
}

/// Gate and naming for the scripted island-open probe. Kept as a pure helper so
/// the gating rules are unit-testable without launching an app or pressing a key.
enum OpenLatencyProbe {
    /// Darwin notify name posted by `scripts/probe-open-latency-post.c`.
    static let notificationName = "droppy.probeOpenIsland"

    /// The trigger is armed only when a real (non-isolated) copy is launched
    /// with both an explicit debug flag and a validation log. Normal launches,
    /// review runs and isolated runs never observe the notification.
    static func isEnabled(isolated: Bool, environment: [String: String]) -> Bool {
        guard !isolated,
              environment["DROPPY_OPEN_PROBE"] == "1",
              let log = environment["DROPPY_VALIDATION_LOG"], !log.isEmpty else { return false }
        return true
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
