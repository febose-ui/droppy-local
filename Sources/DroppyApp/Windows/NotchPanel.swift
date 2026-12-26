import AppKit
import Combine
import SwiftUI

@MainActor
final class NotchPanel: NSPanel {
    let display: NSScreen
    let displayID: CGDirectDisplayID
    let isBuiltinDisplay: Bool
    let napGateKey: String
    let island = IslandState()

    let store: DroppyStore
    let screenModel: IslandScreenModel
    var geometry: NotchGeometry
    var collapseWorkItem: DispatchWorkItem?
    var heightWorkItem: DispatchWorkItem?
    var measuredHeight: CGFloat = 320
    var reportedHeight: CGFloat = 320
    var unmountWorkItem: DispatchWorkItem?
    var pointerTimer: Timer?
    var pointerInterval: TimeInterval = 0
    var pointerMonitors: [Any] = []
    var lastPointerEvent: TimeInterval = 0
    var hoverStartedAt: Date?
    var hoverWorkItem: DispatchWorkItem?
    var pointerGraceWorkItem: DispatchWorkItem?
    var interactionRecheckWorkItem: DispatchWorkItem?
    var defaultsObserver: Any?
    /// Opened by keyboard or menu, with the pointer elsewhere: wait for it.
    var waitingForPointerUntil: Date?
    var outsideClickMonitor: Any?
    var guardFrame: NSRect?
    var holdWorkItem: DispatchWorkItem?
    var isHiddenForApp = false
    var preferredWidth: CGFloat = 460
    let compactWingLaunchFloor: CGFloat
    let compactWingGraceUntil = Date().addingTimeInterval(CompactWingSettling.launchGrace)
    let compactLaunchAnimationSuppressedUntil = Date().addingTimeInterval(CompactWingSettling.launchAnimationSuppression)
    var compactWingGraceWorkItem: DispatchWorkItem?
    var compactFrameAnimationActive = false
    var compactFrameAnimationGeneration = 0
    var playerObserver: AnyCancellable?
    var storeObserver: AnyCancellable?
    var statsObserver: AnyCancellable?
    var screenshotObserver: AnyCancellable?
    var liveObserver: AnyCancellable?
    var agentsObserver: AnyCancellable?
    var wingObserver: AnyCancellable?

    /// Room for `ScreenshotHUDView` (64pt tall plus its shadow) below the notch.
    static let screenshotHUDSize = NSSize(width: 480, height: 86)

    /// AppKit realizes a borderless window on integral pixel coverage: a
    /// target such as x=561.5, width=347 can come back as x=561, width=348.
    /// Compare that realized coverage rather than the raw requested width, or
    /// the first update re-sets an unattainable frame and pays a synchronous
    /// WindowServer round trip during startup.
    nonisolated static func realizedFrameCoverage(_ rect: NSRect) -> NSRect {
        let minX = rect.minX.rounded(.down)
        let minY = rect.minY.rounded(.down)
        let maxX = rect.maxX.rounded(.up)
        let maxY = rect.maxY.rounded(.up)
        return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    nonisolated static func frameNeedsUpdate(_ current: NSRect, _ target: NSRect) -> Bool {
        let currentCoverage = realizedFrameCoverage(current)
        let targetCoverage = realizedFrameCoverage(target)
        return abs(currentCoverage.origin.x - targetCoverage.origin.x) > 0.51
            || abs(currentCoverage.origin.y - targetCoverage.origin.y) > 0.51
            || abs(currentCoverage.width - targetCoverage.width) > 0.51
            || abs(currentCoverage.height - targetCoverage.height) > 0.51
    }

    nonisolated static func compactFrame(baseFrame: NSRect, wing: CGFloat, isolated: Bool) -> NSRect {
        let width = baseFrame.width + wing * 2
        var frame = NSRect(
            x: baseFrame.midX - width / 2,
            y: baseFrame.minY,
            width: width,
            height: baseFrame.height
        )
        if isolated { frame.origin = NSPoint(x: -10000, y: -10000) }
        return frame
    }

    init(store: DroppyStore, screen: NSScreen) {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        let initialGeometry = NotchDetector.geometry(for: screen)
        let initialExtra = store.compactExtraWidth(
            hasPhysicalNotch: initialGeometry.hasPhysicalNotch,
            isPlaying: NowPlayingService.shared.isPlaying,
            isLive: LiveActivityCenter.shared.isShown(on: screen),
            agentsWorking: AgentMonitor.shared.summary != nil && SettingsKey.bool(SettingsKey.liveAgents, default: true),
            approvalPending: !AgentHub.shared.pending.isEmpty
        )
        let initialFrame = Self.compactFrame(
            baseFrame: initialGeometry.compactFrame,
            wing: initialExtra / 2,
            isolated: AppRuntime.isIsolated
        )
        self.compactWingLaunchFloor = initialExtra / 2
        self.store = store
        self.display = screen
        let resolvedDisplayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        self.displayID = resolvedDisplayID
        self.isBuiltinDisplay = CGDisplayIsBuiltin(resolvedDisplayID) != 0
        self.napGateKey = "notch-\(resolvedDisplayID)"
        self.geometry = initialGeometry
        self.screenModel = IslandScreenModel(screen: screen)
        self.measuredHeight = Self.restingHeight(shelfEnabled: true, current: 480)
        self.reportedHeight = measuredHeight

        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )

        func initPhase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("notch-init-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        initPhase("window-init")

        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isFloatingPanel = false
        // Must be set after `isFloatingPanel`: that property forces the window
        // back to .floating (3), which renders underneath the menu bar.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        initPhase("window-config")

        island.makeKey = { [weak self] in self?.makeKey() }
        island.interactionDidChange = { [weak self] in self?.noteIslandInteraction() }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.pointerMoved() }
        }

        let hostingView = NotchHostingView(rootView: NotchHUDView(
            store: store,
            island: island,
            screenModel: screenModel,
            onExpand: { [weak self] expanded in
                self?.setExpanded(expanded)
            },
            initialTab: NotchHUDView.openingTab(shelfEnabled: SettingsKey.bool(SettingsKey.shelfEnabled, default: true)),
            onContentHeight: { [weak self] height in
                self?.contentHeightChanged(height)
            },
            onPreferredWidth: { [weak self] width in
                self?.preferredWidthChanged(width)
            }
        ))
        hostingView.autoresizingMask = [.width, .height]

        let container = NSView()
        container.addSubview(hostingView)
        contentView = container
        initPhase("hosting-view")

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        alphaValue = 0
        if AppRuntime.isIsolated {
            hasShadow = false
            ignoresMouseEvents = true
            orderBack(nil)
        } else {
            orderFrontRegardless()
        }
        initPhase("order-front")
        updateGeometry(animated: false)
        initPhase("initial-geometry")

        if !AppRuntime.isIsolated {
            // Fade the pill in on launch so it doesn't pop over the notch.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.4
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        }
        initPhase("launch-fade")

        installPointerMonitors()
        schedulePointerTimer(every: Self.idlePointerInterval)
        scheduleCompactWingGraceEnd()
        initPhase("pointer-monitors")

        storeObserver = store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: false)
                self.pointerMoved()
            }

        playerObserver = NowPlayingService.shared.$isPlaying
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
                self.pointerMoved()
            }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(frontmostAppChanged),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        frontmostAppChanged()

        statsObserver = SystemStatsService.shared.$isChargingHUDActive
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
                self.pointerMoved()
            }

        liveObserver = LiveActivityCenter.shared.$current
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
                self.pointerMoved()
            }

        agentsObserver = AgentMonitor.shared.$summary
            .map { $0 != nil }
            .combineLatest(AgentHub.shared.$pending.map { !$0.isEmpty })
            .map { [$0, $1] }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
                self.pointerMoved()
            }

        // The pill measured what it shows; hug it.
        wingObserver = island.$compactWing
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
            }

        screenshotObserver = ScreenshotMonitorService.shared.$isHUDVisible
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
                self.pointerMoved()
            }
        initPhase("observers")
    }

    /// A rebuilt display layout closes the old panels; their monitors, timer
    /// and App Nap hold go with them.
    override func close() {
        compactWingGraceWorkItem?.cancel()
        compactWingGraceWorkItem = nil
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        heightWorkItem?.cancel()
        heightWorkItem = nil
        unmountWorkItem?.cancel()
        unmountWorkItem = nil
        holdWorkItem?.cancel()
        holdWorkItem = nil
        cancelPointerFollowups()
        pointerTimer?.invalidate()
        pointerTimer = nil
        pointerMonitors.forEach(NSEvent.removeMonitor)
        pointerMonitors = []
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        playerObserver?.cancel()
        playerObserver = nil
        storeObserver?.cancel()
        storeObserver = nil
        statsObserver?.cancel()
        statsObserver = nil
        screenshotObserver?.cancel()
        screenshotObserver = nil
        liveObserver?.cancel()
        liveObserver = nil
        agentsObserver?.cancel()
        agentsObserver = nil
        wingObserver?.cancel()
        wingObserver = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NapGate.shared.hold("notch-\(displayID)", false)
        contentView = nil
        super.close()
    }

    isolated deinit {
        hoverWorkItem?.cancel()
        pointerGraceWorkItem?.cancel()
        interactionRecheckWorkItem?.cancel()
        pointerTimer?.invalidate()
        pointerMonitors.forEach(NSEvent.removeMonitor)
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// macOS normally keeps windows below the menu bar. The island is supposed to
    /// live in the notch, so opt out of that clamping.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// An explicit open (menu, shortcut, notification, Dock reopen, intro)
    /// reveals a pill the user hid with a right-click; a pill hidden because a
    /// chosen app is frontmost stays hidden. Keeping this decision here means
    /// every open entry point behaves the same.
    static func openRevealsHiddenPill(isHiddenByUser: Bool, isHiddenForApp: Bool)
        -> (reveal: Bool, canOpen: Bool) {
        (reveal: isHiddenByUser && !isHiddenForApp, canOpen: !isHiddenForApp)
    }

    /// Faded rather than ordered out, so the window can still take the
    /// right-click that brings it back.
    var isHiddenByUser = false {
        didSet { applyHiddenAlpha() }
    }

}
