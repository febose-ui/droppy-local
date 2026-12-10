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
    private let screenModel: IslandScreenModel
    var geometry: NotchGeometry
    var collapseWorkItem: DispatchWorkItem?
    private var heightWorkItem: DispatchWorkItem?
    private var measuredHeight: CGFloat = 320
    private var reportedHeight: CGFloat = 320
    private var unmountWorkItem: DispatchWorkItem?
    var pointerTimer: Timer?
    var pointerInterval: TimeInterval = 0
    var pointerMonitors: [Any] = []
    var lastPointerEvent: TimeInterval = 0
    var hoverStartedAt: Date?
    /// Opened by keyboard or menu, with the pointer elsewhere: wait for it.
    var waitingForPointerUntil: Date?
    private var outsideClickMonitor: Any?
    var guardFrame: NSRect?
    private var holdWorkItem: DispatchWorkItem?
    var isHiddenForApp = false
    private var preferredWidth: CGFloat = 460
    private let compactWingLaunchFloor: CGFloat
    private let compactWingGraceUntil = Date().addingTimeInterval(CompactWingSettling.launchGrace)
    private let compactLaunchAnimationSuppressedUntil = Date().addingTimeInterval(CompactWingSettling.launchAnimationSuppression)
    private var compactWingGraceWorkItem: DispatchWorkItem?
    private var compactFrameAnimationActive = false
    private var compactFrameAnimationGeneration = 0
    private var playerObserver: AnyCancellable?
    private var storeObserver: AnyCancellable?
    private var statsObserver: AnyCancellable?
    private var screenshotObserver: AnyCancellable?
    private var liveObserver: AnyCancellable?
    private var agentsObserver: AnyCancellable?
    private var wingObserver: AnyCancellable?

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
            agentsWorking: AgentMonitor.shared.summary != nil && SettingsKey.bool("settings.live.agents", default: true),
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
        orderFrontRegardless()
        initPhase("order-front")
        updateGeometry(animated: false)
        initPhase("initial-geometry")

        // Fade the pill in on launch so it doesn't pop over the notch.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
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
            }

        playerObserver = NowPlayingService.shared.$isPlaying
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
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
            }

        liveObserver = LiveActivityCenter.shared.$current
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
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
            }
        initPhase("observers")
    }

    /// A rebuilt display layout closes the old panels; their monitors, timer
    /// and App Nap hold go with them.
    override func close() {
        compactWingGraceWorkItem?.cancel()
        pointerTimer?.invalidate()
        pointerTimer = nil
        pointerMonitors.forEach(NSEvent.removeMonitor)
        pointerMonitors = []
        NapGate.shared.hold("notch-\(displayID)", false)
        super.close()
    }

    deinit {
        pointerTimer?.invalidate()
        pointerMonitors.forEach(NSEvent.removeMonitor)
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

    /// `byPointer` is false for the keyboard, the menu and the intro, where the
    /// pointer is somewhere else and mustn't count as having left.
    func setExpanded(_ expanded: Bool, animated: Bool = true, byPointer: Bool = false) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        if expanded {
            let policy = Self.openRevealsHiddenPill(isHiddenByUser: isHiddenByUser, isHiddenForApp: isHiddenForApp)
            if policy.reveal { isHiddenByUser = false }
            guard policy.canOpen else { return }
        }
        guard island.isExpanded != expanded || !isVisible else {
            if expanded { orderFrontRegardless() }
            return
        }

        if expanded { DroppyHaptics.perform(.generic) }

        unmountWorkItem?.cancel()
        unmountWorkItem = nil
        let timing = IslandMotion.panelTiming(baseResponse: SettingsKey.islandSpringResponse, opening: expanded)
        let spring = IslandMotion.panelAnimation(timing: timing, reduceMotion: IslandMotion.systemReduceMotion)
        if expanded {
            // Keyboard/menu opens have no mouse event to wake the idle watch.
            // Hold responsiveness through the morph, then back off on unmount.
            NapGate.shared.hold("notch-\(displayID)", true)
            schedulePointerTimer(every: Self.activePointerInterval)
            NotchFocus.isClosed = false
            waitingForPointerUntil = byPointer ? nil : Date().addingTimeInterval(Self.pointerGrace)
            withAnimation(spring) {
                island.isPanelMounted = true
                island.isExpanded = true
            }
            // Large before the morph starts; the window itself never animates.
            updateGeometry(animated: false)
            orderFrontRegardless()
            installOutsideClickMonitor()
            // Opt-in only: a validation log can now time an open against the
            // preceding shortcut without changing normal-launch behaviour.
            ValidationRecorder.islandOpened(display: displayID)
            // A second stop signal once this turn's Core Animation transaction
            // (the first frame of the open) has been committed. A main-queue block
            // can run before that commit in the same run-loop pass, so use a
            // one-shot beforeWaiting observer ordered after Core Animation's
            // commit observer (order 2,000,000). Gated on the log env: a normal
            // launch adds no observer.
            if ValidationRecorder.isEnabled {
                let display = displayID
                let observer = CFRunLoopObserverCreateWithHandler(
                    kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_000_001
                ) { _, _ in
                    ValidationRecorder.islandOpenCommitted(display: display)
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            }
        } else {
            NotchFocus.isClosed = true
            waitingForPointerUntil = nil
            removeOutsideClickMonitor()
            withAnimation(spring) { island.isExpanded = false }
            guard animated else {
                unmountPanel()
                return
            }
            let item = DispatchWorkItem { [weak self] in
                onMain { self?.unmountPanel() }
            }
            unmountWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + timing.unmountDelay, execute: item)
        }
    }

    /// The notch reopens on the shelf, so start from the shelf's height. A stale
    /// taller value would make the first resize look like a tab shrinking, and
    /// leave an invisible area holding the panel open.
    static func restingHeight(shelfEnabled: Bool, current: CGFloat) -> CGFloat {
        shelfEnabled ? ShelfMetrics.windowHeight : current
    }

    /// Room a card just gave up only counts for a moment after the tab change.
    static func vacatedAreaHolds(lastInteraction: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastInteraction) < 1
    }

    private func unmountPanel() {
        unmountWorkItem = nil
        island.isPanelMounted = false
        measuredHeight = Self.restingHeight(shelfEnabled: SettingsKey.bool(SettingsKey.shelfEnabled, default: true), current: measuredHeight)
        reportedHeight = measuredHeight
        updateGeometry(animated: false)
        pointerMoved()
    }

    /// Without auto-collapse, or before the pointer arrives, a click elsewhere
    /// is the way out.
    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.island.isExpanded,
                      !Self.pointerHolds(NSEvent.mouseLocation, frame: self.frame, margin: 0),
                      !self.island.isEditingText else { return }
                if self.waitingForPointerUntil != nil || !SettingsKey.bool(SettingsKey.autoCollapse, default: true) {
                    self.setExpanded(false)
                }
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    /// Opens at a particular place; used by shortcuts and the menu bar.
    /// Revealing a user-hidden pill is handled by `setExpanded(true)`.
    func open(at destination: NotchHUDView.Destination) {
        island.destination = destination
        setExpanded(true)
    }

    func toggle() {
        setExpanded(!island.isExpanded)
    }

    /// Screenshot and Mission Control choices from the Settings window.
    func applySettings() {
        sharingType = SettingsKey.bool(SettingsKey.hideFromScreenshots, default: false) ? .none : .readOnly
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        behavior.insert(SettingsKey.bool(SettingsKey.hideInMissionControl, default: false) ? .transient : .stationary)
        collectionBehavior = behavior
        frontmostAppChanged()
    }

    /// General pane's Hide in apps: invisible and click-through while one of
    /// those apps is in front.
    @objc private func frontmostAppChanged() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let hide = SettingsKey.bundleIDs(SettingsKey.hideInApps).contains(front)
        guard hide != isHiddenForApp else { return }
        isHiddenForApp = hide
        if hide, island.isExpanded { setExpanded(false, animated: false) }
        ignoresMouseEvents = hide
        applyHiddenAlpha()
    }

    func applyHiddenAlpha() {
        let hiddenOnExternal = isHiddenOnExternal
        let target: CGFloat = isHiddenForApp || hiddenOnExternal ? 0 : isHiddenByUser ? 0.01 : 1
        if alphaValue != target { alphaValue = target }
        // Alpha 0 still takes clicks. On an external display the closed pill
        // sits over the top of other windows, so a hidden one must let them through.
        let passes = Self.passesClicksThrough(hiddenForApp: isHiddenForApp, hiddenOnExternal: hiddenOnExternal)
        if ignoresMouseEvents != passes { ignoresMouseEvents = passes }
    }

    /// Hidden for the app or on an external display: nothing is shown, so
    /// nothing should be clickable. Hidden by the user (right-click reveal)
    /// keeps its window, which is why it is not part of this.
    static func passesClicksThrough(hiddenForApp: Bool, hiddenOnExternal: Bool) -> Bool {
        hiddenForApp || hiddenOnExternal
    }

    /// Live Activities pane's "Show on external displays". The built-in screen
    /// always has its island, and so does a Mac with no built-in screen open.
    private var isHiddenOnExternal: Bool {
        // A display picked in "Show the island on" always shows it.
        guard IslandDisplays.choice == IslandDisplays.every, CGDisplayIsBuiltin(displayID) == 0,
              NSScreen.screens.contains(where: { screen in
                  ((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value).map { CGDisplayIsBuiltin($0) != 0 } ?? false
              })
        else { return false }
        switch UserDefaults.droppy.string(forKey: "settings.live.external") ?? "When active" {
        case "Never": return true
        case "Always": return false
        default:
            // A waiting approval or a working agent counts as busy, so the
            // pill on an external display never hides one.
            let busy = NowPlayingService.shared.isPlaying
                || LiveActivityCenter.shared.isShown(on: display)
                || !AgentHub.shared.pending.isEmpty
                || AgentMonitor.shared.summary != nil
            return !busy && !island.isPanelMounted
                && !NSMouseInRect(NSEvent.mouseLocation, compactHotZone.insetBy(dx: -40, dy: -40), false)
        }
    }

    /// Faded rather than ordered out, so the window can still take the
    /// right-click that brings it back.
    private(set) var isHiddenByUser = false {
        didSet { applyHiddenAlpha() }
    }

    /// Right-clicking the closed notch does what the General pane says.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !island.isExpanded, SettingsKey.bool(SettingsKey.holdToReveal, default: false) {
            startHold()
        } else if event.type == .leftMouseUp {
            holdWorkItem?.cancel()
            holdWorkItem = nil
        }
        if event.type == .rightMouseDown, !island.isExpanded {
            if isHiddenByUser {
                if SettingsKey.bool(SettingsKey.rightClickReveal, default: true) { isHiddenByUser = false }
                return
            }
            if (UserDefaults.droppy.string(forKey: SettingsKey.rightClickNotch) ?? "Open settings") == "Open settings" {
                NotificationCenter.default.post(name: .droppyOpenSettings, object: nil)
            } else {
                isHiddenByUser = true
            }
            return
        }
        super.sendEvent(event)
    }

    /// Hold to reveal: a press that lasts opens the notch, and brings it back
    /// first if it was hidden.
    private func startHold() {
        holdWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, NSEvent.pressedMouseButtons & 1 != 0,
                      Self.pointerHolds(NSEvent.mouseLocation, frame: self.frame, margin: 0) else { return }
                self.setExpanded(true)
            }
        }
        holdWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    // MARK: Layout

    private func preferredWidthChanged(_ width: CGFloat) {
        guard abs(width - preferredWidth) > 1 else { return }
        preferredWidth = width
        if island.isExpanded { updateGeometry(animated: false) }
    }

    private func contentHeightChanged(_ height: CGFloat) {
        guard abs(height - reportedHeight) > 0.5 else { return }
        reportedHeight = height
        heightWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.island.isPanelMounted else { return }
            self.measuredHeight = height
            self.updateGeometry(animated: false)
        }
        heightWorkItem = workItem
        // Growing comes first so the shape has room to spring into. Shrinking
        // waits for it, or the window would cut the shape off mid-animation.
        let delay = height < measuredHeight ? SettingsKey.islandSpringResponse : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func scheduleCompactWingGraceEnd() {
        let delay = max(0, compactWingGraceUntil.timeIntervalSinceNow)
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
            }
        }
        compactWingGraceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func updateGeometry(animated: Bool) {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        func geometryPhase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("notch-geometry-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        let geometry = NotchDetector.geometry(for: display)
        geometryPhase("detector")
        self.geometry = geometry
        if screenModel.screen !== display { screenModel.screen = display }

        let isCompact = !island.isPanelMounted
        var targetFrame = isCompact ? geometry.compactFrame : geometry.expandedFrame

        // Hug the content: height comes from the measured SwiftUI card.
        if !isCompact {
            let width = min(geometry.expandedFrame.width, preferredWidth)
            let height = measuredHeight > 0
                ? min(geometry.expandedFrame.height, measuredHeight + 2)
                : geometry.expandedFrame.height
            targetFrame = NSRect(
                x: geometry.expandedFrame.midX - width / 2,
                y: geometry.expandedFrame.maxY - height,
                width: width,
                height: height
            )
        }

        // The compact pill always reaches past the notch so its content can sit on
        // either side of the camera housing, rather than underneath it.
        let extra = store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: NowPlayingService.shared.isPlaying, isLive: LiveActivityCenter.shared.isShown(on: display), agentsWorking: AgentMonitor.shared.summary != nil && SettingsKey.bool("settings.live.agents", default: true), approvalPending: !AgentHub.shared.pending.isEmpty)
        geometryPhase("service-extra")
        // Once the pill has measured its wings it hugs them; the fixed
        // allowance only covers the first frame.
        let wing = CompactWingSettling.width(
            measured: island.compactWing,
            fallback: extra / 2,
            launchFloor: compactWingLaunchFloor,
            inGrace: Date() < compactWingGraceUntil
        )
        let pillSize = CGSize(width: geometry.compactFrame.width + wing * 2,
                              height: geometry.compactFrame.height)
        if island.compactSize != pillSize { island.compactSize = pillSize }

        if isCompact, ScreenshotMonitorService.shared.isHUDVisible {
            let topInset = geometry.hasPhysicalNotch ? max(30, geometry.compactFrame.height) : 12
            let size = NSSize(width: Self.screenshotHUDSize.width, height: topInset + Self.screenshotHUDSize.height)
            targetFrame = NSRect(
                x: targetFrame.midX - size.width / 2,
                y: targetFrame.maxY - size.height,
                width: size.width,
                height: size.height
            )
        } else if isCompact {
            targetFrame = Self.compactFrame(baseFrame: geometry.compactFrame, wing: wing, isolated: false)
        }

        if AppRuntime.isIsolated { targetFrame.origin = NSPoint(x: -10000, y: -10000) }
        if ValidationRecorder.isEnabled {
            ValidationRecorder.event("notch-geometry-target", fields: [
                "frame": NSStringFromRect(frame),
                "target": NSStringFromRect(targetFrame),
                "compact": isCompact ? "1" : "0",
                "fallbackWing": String(describing: extra / 2),
                "launchFloorWing": String(describing: compactWingLaunchFloor),
                "measuredWing": island.compactWing.map { String(describing: $0) } ?? "none",
                "wing": String(describing: wing),
                "agentsWorking": (AgentMonitor.shared.summary != nil && SettingsKey.bool("settings.live.agents", default: true)) ? "1" : "0",
            ])
        }
        geometryPhase("target-frame")
        guard Self.frameNeedsUpdate(frame, targetFrame) else { return }

        if isCompact {
            guardFrame = nil
        } else if targetFrame.height < frame.height - 1 {
            guardFrame = frame
        } else if targetFrame.height > frame.height + 1 {
            guardFrame = nil
        }

        // Only the pill's own width ever animates. The open and close morph is
        // SwiftUI inside a window already at its final size, so nothing can
        // land late and overwrite a newer frame.
        switch NotchFrameAnimationPolicy.path(animated: animated, isCompact: isCompact, compactAnimationActive: compactFrameAnimationActive, suppressForLaunchSettling: Date() < compactLaunchAnimationSuppressedUntil) {
        case .animateCompact:
            compactFrameAnimationGeneration += 1
            compactFrameAnimationActive = true
            let generation = compactFrameAnimationGeneration
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().setFrame(targetFrame, display: NotchFrameDisplay.synchronously)
            }
            let finishItem = DispatchWorkItem { [weak self] in
                guard let self, self.compactFrameAnimationGeneration == generation else { return }
                self.compactFrameAnimationActive = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.23, execute: finishItem)
        case .cancelCompactAnimation:
            compactFrameAnimationGeneration += 1
            compactFrameAnimationActive = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().setFrame(targetFrame, display: NotchFrameDisplay.synchronously)
            }
        case .direct:
            setFrame(targetFrame, display: NotchFrameDisplay.synchronously)
        }
        geometryPhase("set-frame")
    }

    @objc private func screenParametersDidChange() {
        updateGeometry(animated: false)
    }

    /// Re-reads the display geometry and makes sure the panel is frontmost on
    /// its display; called by the display sync timer.
    func refreshGeometry() {
        updateGeometry(animated: false)
        if !isVisible { orderFrontRegardless() }
    }
}


enum CompactWingSettling {
    static let launchGrace: TimeInterval = 1.5
    /// Width changes caused by first measurements are correctness settling,
    /// not a user-facing state change. Keep them off the animated window-frame
    /// path; ordinary later changes still animate.
    static let launchAnimationSuppression: TimeInterval = 1.9

    /// The first service-state allowance is a floor while the first SwiftUI
    /// measurements arrive, so a half-populated clock cannot shrink the pill
    /// and immediately grow it again. Later service-state guesses are not a
    /// growth trigger, though: once content is measured, only a genuinely
    /// wider measurement may resize the window during the grace period.
    static func width(measured: CGFloat?, fallback: CGFloat, launchFloor: CGFloat, inGrace: Bool) -> CGFloat {
        guard let measured else { return fallback }
        guard inGrace else { return measured }
        return max(measured, launchFloor)
    }
}


enum NotchFrameAnimationPolicy {
    enum Path {
        case animateCompact
        case cancelCompactAnimation
        case direct
    }

    static func path(animated: Bool, isCompact: Bool, compactAnimationActive: Bool, suppressForLaunchSettling: Bool = false) -> Path {
        if animated && isCompact && !suppressForLaunchSettling { return .animateCompact }
        return compactAnimationActive ? .cancelCompactAnimation : .direct
    }
}


enum NotchFrameDisplay {
    static let synchronously = false
}
