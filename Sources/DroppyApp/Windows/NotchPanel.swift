import AppKit
import Combine
import SwiftUI

/// Per-display island state, so each screen opens and closes independently.
@MainActor
final class IslandState: ObservableObject {
    @Published var isExpanded = false
    /// Stays true through the close, so the open panel can retract into the
    /// notch instead of being cut off when the window shrinks.
    @Published var isPanelMounted = false
    /// The closed pill's size; the window can be larger while it animates.
    @Published var compactSize = CGSize(width: 340, height: 32)
    /// Something other than the hover asked for a particular place to open.
    @Published var destination: NotchHUDView.Destination?
    /// Horizontal trackpad swipes over the shelf: -1 back, +1 forward.
    let swipes = PassthroughSubject<Int, Never>()
    /// Timestamp of the last in-panel interaction. The panel shrinks when you
    /// switch tabs, so hold it open briefly instead of collapsing under the pointer.
    var lastInteraction = Date.distantPast
    /// True while a text field in the island (a note, or the Clips search) has focus.
    /// It keeps the island open while typing.
    var isEditingText = false
    /// Gives the island the keyboard, for a field that focuses itself.
    var makeKey: () -> Void = {}
}

@MainActor
final class NotchPanel: NSPanel {
    let display: NSScreen

    var displayID: CGDirectDisplayID {
        (display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    let island = IslandState()

    private let store: DroppyStore
    private let screenModel: IslandScreenModel
    private var geometry: NotchGeometry
    private var collapseWorkItem: DispatchWorkItem?
    private var heightWorkItem: DispatchWorkItem?
    private var measuredHeight: CGFloat = 320
    private var reportedHeight: CGFloat = 320
    private var unmountWorkItem: DispatchWorkItem?
    private var pointerTimer: Timer?
    private var pointerInterval: TimeInterval = 0
    private var pointerMonitors: [Any] = []
    private var lastPointerEvent: TimeInterval = 0
    private var hoverStartedAt: Date?
    /// Opened by keyboard or menu, with the pointer elsewhere: wait for it.
    private var waitingForPointerUntil: Date?
    private var outsideClickMonitor: Any?
    private var swipeTravel: CGFloat = 0
    private var swipeFired = false
    private var guardFrame: NSRect?
    private var holdWorkItem: DispatchWorkItem?
    private var isHiddenForApp = false
    private var preferredWidth: CGFloat = 460
    private var playerObserver: AnyCancellable?
    private var storeObserver: AnyCancellable?
    private var statsObserver: AnyCancellable?
    private var screenshotObserver: AnyCancellable?
    private var liveObserver: AnyCancellable?
    private var agentsObserver: AnyCancellable?

    /// Room for `ScreenshotHUDView` (64pt tall plus its shadow) below the notch.
    static let screenshotHUDSize = NSSize(width: 480, height: 86)

    init(store: DroppyStore, screen: NSScreen) {
        self.store = store
        self.display = screen
        self.geometry = NotchDetector.geometry(for: screen)
        self.screenModel = IslandScreenModel(screen: screen)
        self.measuredHeight = Self.restingHeight(shelfEnabled: true, current: 480)
        self.reportedHeight = measuredHeight

        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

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

        island.makeKey = { [weak self] in self?.makeKey() }

        let hostingView = NotchHostingView(rootView: NotchHUDView(
            store: store,
            island: island,
            screenModel: screenModel,
            onExpand: { [weak self] expanded in
                self?.setExpanded(expanded)
            },
            initialTab: SettingsKey.bool(SettingsKey.shelfEnabled, default: true) ? .shelf : .today,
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

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        updateGeometry(animated: false)
        orderFrontRegardless()

        // Fade the pill in on launch so it doesn't pop over the notch.
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }

        installPointerMonitors()
        schedulePointerTimer(every: Self.idlePointerInterval)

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
    }

    /// A rebuilt display layout closes the old panels; their monitors, timer
    /// and App Nap hold go with them.
    override func close() {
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

    /// `byPointer` is false for the keyboard, the menu and the intro, where the
    /// pointer is somewhere else and mustn't count as having left.
    func setExpanded(_ expanded: Bool, animated: Bool = true, byPointer: Bool = false) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        if expanded, isHiddenByUser || isHiddenForApp { return }
        guard island.isExpanded != expanded || !isVisible else {
            if expanded { orderFrontRegardless() }
            return
        }

        if expanded, SettingsKey.bool(SettingsKey.hapticFeedback, default: true) {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }

        unmountWorkItem?.cancel()
        unmountWorkItem = nil
        let spring = Animation.spring(response: SettingsKey.islandSpringResponse, dampingFraction: 0.8)
        if expanded {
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
                MainActor.assumeIsolated { self?.unmountPanel() }
            }
            unmountWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + SettingsKey.islandSpringResponse * 1.2, execute: item)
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
    }

    /// Without auto-collapse, or before the pointer arrives, a click elsewhere
    /// is the way out.
    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.island.isExpanded,
                      !self.frame.contains(NSEvent.mouseLocation),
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
    func open(at destination: NotchHUDView.Destination) {
        if isHiddenByUser { isHiddenByUser = false }
        island.destination = destination
        setExpanded(true)
    }

    func toggle() {
        if isHiddenByUser { isHiddenByUser = false }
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

    private func applyHiddenAlpha() {
        let target: CGFloat = isHiddenForApp || isHiddenOnExternal ? 0 : isHiddenByUser ? 0.01 : 1
        if alphaValue != target { alphaValue = target }
    }

    /// Live Activities pane's "Show on external displays". The built-in screen
    /// always has its island, and so does a Mac with no built-in screen open.
    private var isHiddenOnExternal: Bool {
        guard CGDisplayIsBuiltin(displayID) == 0,
              NSScreen.screens.contains(where: { screen in
                  ((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value).map { CGDisplayIsBuiltin($0) != 0 } ?? false
              })
        else { return false }
        switch UserDefaults.standard.string(forKey: "settings.live.external") ?? "When active" {
        case "Never": return true
        case "Always": return false
        default:
            let busy = NowPlayingService.shared.isPlaying || PomodoroTimer.shared.isRunning
                || LiveActivityCenter.shared.isShown(on: display)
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
        if event.type == .scrollWheel, island.isExpanded { trackSwipe(event) }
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
            if (UserDefaults.standard.string(forKey: SettingsKey.rightClickNotch) ?? "Open settings") == "Open settings" {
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
                      self.frame.contains(NSEvent.mouseLocation) else { return }
                if self.isHiddenByUser { self.isHiddenByUser = false }
                self.setExpanded(true)
            }
        }
        holdWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    /// One page per horizontal trackpad swipe, on the shelf's Gestures setting.
    private func trackSwipe(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase == [],
              SettingsKey.bool("settings.shelf.gestures", default: true) else { return }
        if event.phase == .began {
            swipeTravel = 0
            swipeFired = false
        }
        guard event.phase != .ended, event.phase != .cancelled else { return }
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
        swipeTravel += event.scrollingDeltaX
        guard !swipeFired, abs(swipeTravel) > 48 else { return }
        swipeFired = true
        island.lastInteraction = Date()
        island.swipes.send(swipeTravel < 0 ? 1 : -1)
    }

    // MARK: Pointer

    /// Far from the notch the pointer is followed by its move events; this slow
    /// tick only catches anything they miss. Near it, or with the island open,
    /// the fast tick runs the hover dwell and auto-collapse.
    private static let idlePointerInterval: TimeInterval = 2
    private static let activePointerInterval: TimeInterval = 0.04
    private static let pointerGrace: TimeInterval = 5
    /// A short rest on the notch, so brushing past doesn't flash it open.
    static let hoverDwell: TimeInterval = 0.12

    private func schedulePointerTimer(every interval: TimeInterval) {
        guard interval != pointerInterval else { return }
        pointerInterval = interval
        pointerTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pointerMoved() }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    /// Mouse moves anywhere (global) and over our own windows (local). Neither
    /// needs Accessibility permission, unlike key monitors.
    private func installPointerMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.pointerEvent()
        }) { pointerMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.pointerEvent()
            return event
        }) { pointerMonitors.append(local) }
    }

    /// Moves arrive at the display's refresh rate; one check per frame is plenty.
    private func pointerEvent() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPointerEvent >= 1.0 / 60 else { return }
        lastPointerEvent = now
        pointerMoved()
    }

    /// The closed pill on this display, whatever size the window is right now.
    private var compactHotZone: NSRect {
        let geometry = NotchDetector.geometry(for: display)
        let size = island.compactSize
        return NSRect(x: geometry.compactFrame.midX - size.width / 2, y: geometry.compactFrame.maxY - size.height,
                      width: size.width, height: size.height).insetBy(dx: -6, dy: -5)
    }

    private func pointerMoved() {
        guard !isHiddenByUser, !isHiddenForApp else {
            schedulePointerTimer(every: Self.idlePointerInterval)
            NapGate.shared.hold("notch-\(displayID)", false)
            return
        }
        if CGDisplayIsBuiltin(displayID) == 0 { applyHiddenAlpha() }
        let mouseNow = NSEvent.mouseLocation
        let isNear = island.isPanelMounted || compactHotZone.insetBy(dx: -20, dy: -20).contains(mouseNow)
        schedulePointerTimer(every: isNear ? Self.activePointerInterval : Self.idlePointerInterval)
        NapGate.shared.hold("notch-\(displayID)", isNear)

        if island.isExpanded && island.isEditingText && isKeyWindow {
            collapseWorkItem?.cancel()
            collapseWorkItem = nil
            return
        }

        let mouse = NSEvent.mouseLocation

        if island.isExpanded {
            // Stay open if the pointer is inside the card, or in the area the card
            // just vacated by shrinking (a tab switch shouldn't close it).
            let inVacatedArea = (guardFrame?.contains(mouse) ?? false)
                && Self.vacatedAreaHolds(lastInteraction: island.lastInteraction, now: Date())
            if frame.contains(mouse) || inVacatedArea {
                waitingForPointerUntil = nil
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                return
            }
            if let until = waitingForPointerUntil {
                if Date() < until { return }
                waitingForPointerUntil = nil
            }
            if Date().timeIntervalSince(island.lastInteraction) > 0.4,
               SettingsKey.bool(SettingsKey.autoCollapse, default: true) {
                scheduleCollapse()
            }
            return
        }

        // Closed. The window can still be large while it finishes closing, so
        // only the pill's own area counts.
        guard NSMouseInRect(mouse, display.frame, false), compactHotZone.contains(mouse),
              NotchDetector.isPointerAtTop(of: display) else {
            hoverStartedAt = nil
            return
        }

        // The screenshot HUD sits where the pill was; resting on its buttons
        // must not open the island underneath them.
        guard store.hoverToExpand, !ScreenshotMonitorService.shared.isHUDVisible else { return }

        if let hoverStartedAt {
            if Date().timeIntervalSince(hoverStartedAt) >= Self.hoverDwell {
                self.hoverStartedAt = nil
                setExpanded(true, byPointer: true)
            }
        } else {
            hoverStartedAt = Date()
        }
    }

    private func scheduleCollapse() {
        guard collapseWorkItem == nil else { return }
        let delay = SettingsKey.double(SettingsKey.collapseDelay, default: 0.1)
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.collapseWorkItem = nil
                guard !(self.island.isEditingText && self.isKeyWindow) else { return }
                self.setExpanded(false)
            }
        }
        collapseWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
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

    private func updateGeometry(animated: Bool) {
        let geometry = NotchDetector.geometry(for: display)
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
        let extra = store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: NowPlayingService.shared.isPlaying, isLive: LiveActivityCenter.shared.isShown(on: display), agentsWorking: AgentMonitor.shared.summary != nil && SettingsKey.bool("settings.live.agents", default: true))
        let pillSize = CGSize(width: geometry.compactFrame.width + extra, height: geometry.compactFrame.height)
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
            targetFrame = NSRect(
                x: targetFrame.midX - pillSize.width / 2,
                y: targetFrame.minY,
                width: pillSize.width,
                height: pillSize.height
            )
        }

        guard !NSEqualRects(frame, targetFrame) else { return }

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
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated && isCompact ? 0.22 : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().setFrame(targetFrame, display: true)
        }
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
