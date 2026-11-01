import AppKit
import Combine
import SwiftUI

/// Per-display island state, so each screen opens and closes independently.
@MainActor
final class IslandState: ObservableObject {
    @Published var isExpanded = false
    /// Timestamp of the last in-panel interaction. The panel shrinks when you
    /// switch tabs, so hold it open briefly instead of collapsing under the pointer.
    var lastInteraction = Date.distantPast
    var isEditingNotes = false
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
    private var pointerTimer: Timer?
    private var lastPointerCheck = Date.distantPast
    private var hoverStartedAt: Date?
    private var guardFrame: NSRect?
    private var preferredWidth: CGFloat = 460
    private var playerObserver: AnyCancellable?
    private var storeObserver: AnyCancellable?
    private var statsObserver: AnyCancellable?

    init(store: DroppyStore, screen: NSScreen) {
        self.store = store
        self.display = screen
        self.geometry = NotchDetector.geometry(for: screen)
        self.screenModel = IslandScreenModel(screen: screen)
        self.measuredHeight = 480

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

        let hostingView = NotchHostingView(rootView: NotchHUDView(
            store: store,
            island: island,
            screenModel: screenModel,
            onExpand: { [weak self] expanded in
                self?.setExpanded(expanded)
            },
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

        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pointerMoved() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer

        storeObserver = store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isExpanded else { return }
                self.updateGeometry(animated: false)
            }

        playerObserver = NowPlayingService.shared.$isPlaying
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isExpanded else { return }
                self.updateGeometry(animated: true)
            }

        statsObserver = SystemStatsService.shared.$isChargingHUDActive
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.island.isExpanded else { return }
                self.updateGeometry(animated: true)
            }
    }

    deinit {
        pointerTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// macOS normally keeps windows below the menu bar. The island is supposed to
    /// live in the notch, so opt out of that clamping.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    func setExpanded(_ expanded: Bool, animated: Bool = true) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        guard island.isExpanded != expanded || !isVisible else {
            if expanded { orderFrontRegardless() }
            return
        }

        if expanded { store.playFeedback("Pop") }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            island.isExpanded = expanded
        }
        updateGeometry(animated: animated)
        if expanded {
            orderFrontRegardless()
        }
    }

    func toggle() {
        setExpanded(!island.isExpanded)
    }

    // MARK: Pointer

    private func pointerMoved() {
        let now = Date()
        guard now.timeIntervalSince(lastPointerCheck) > 0.18 else { return }
        lastPointerCheck = now

        if island.isExpanded && island.isEditingNotes && isKeyWindow {
            collapseWorkItem?.cancel()
            collapseWorkItem = nil
            return
        }

        let mouse = NSEvent.mouseLocation

        // This panel only reacts while the pointer is on its own display.
        guard NSMouseInRect(mouse, display.frame, false) else {
            hoverStartedAt = nil
            if island.isExpanded { scheduleCollapse() }
            return
        }

        if island.isExpanded {
            // Stay open if the pointer is inside the card, or in the area the card
            // just vacated by shrinking (a tab switch shouldn't close it).
            let inCard = frame.contains(mouse) || (guardFrame?.contains(mouse) ?? false)
            if inCard {
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
            } else if Date().timeIntervalSince(island.lastInteraction) > 0.4 {
                scheduleCollapse()
            }
            return
        }

        // Closed: require a short, deliberate dwell inside the pill before opening,
        // so brushing past the top of the screen doesn't flash the island open.
        let hotZone = frame.insetBy(dx: -6, dy: -5)
        guard hotZone.contains(mouse), NotchDetector.isPointerAtTop(of: display) else {
            hoverStartedAt = nil
            return
        }

        guard store.hoverToExpand else { return }

        let dwellNow = Date()
        if let hoverStartedAt {
            if dwellNow.timeIntervalSince(hoverStartedAt) >= 0.55 {
                self.hoverStartedAt = nil
                setExpanded(true)
            }
        } else {
            hoverStartedAt = dwellNow
        }
    }

    private func scheduleCollapse(after delay: TimeInterval = 0.45) {
        guard collapseWorkItem == nil else { return }
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.collapseWorkItem = nil
                guard !(self.island.isEditingNotes && self.isKeyWindow) else { return }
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
        guard abs(height - measuredHeight) > 0.5 else { return }
        measuredHeight = height
        heightWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.island.isExpanded else { return }
            // Resize without animation: animating the window through the glass
            // material on every tab switch was the source of the lag.
            self.updateGeometry(animated: false)
        }
        heightWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: workItem)
    }

    private func updateGeometry(animated: Bool) {
        let geometry = NotchDetector.geometry(for: display)
        self.geometry = geometry
        if screenModel.screen !== display { screenModel.screen = display }

        var targetFrame = island.isExpanded ? geometry.expandedFrame : geometry.compactFrame

        // Hug the content: width is chosen per tab (the week timetable needs more
        // room), height comes from the measured SwiftUI card.
        if island.isExpanded {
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
        if !island.isExpanded {
            let extra = store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: NowPlayingService.shared.isPlaying)
            targetFrame = NSRect(
                x: targetFrame.midX - (targetFrame.width + extra) / 2,
                y: targetFrame.minY,
                width: targetFrame.width + extra,
                height: targetFrame.height
            )
        }

        guard !NSEqualRects(frame, targetFrame) else { return }

        let oldFrame = frame
        if !island.isExpanded {
            guardFrame = nil
        } else if targetFrame.height < oldFrame.height - 1 {
            guardFrame = oldFrame
        } else if targetFrame.height > oldFrame.height + 1 {
            guardFrame = nil
        }

        contentView?.frame = NSRect(origin: .zero, size: targetFrame.size)
        contentView?.subviews.first?.frame = NSRect(origin: .zero, size: targetFrame.size)

        if animated {
            let expanding = targetFrame.height > oldFrame.height
            NSAnimationContext.runAnimationGroup { context in
                // Expanding springs: fast start, a hint of overshoot so the card
                // lands like the real droppy notch. Collapsing stays a short
                // plain ease so it reads as a snap shut rather than a bounce.
                context.duration = expanding ? 0.42 : 0.26
                context.timingFunction = expanding
                    ? CAMediaTimingFunction(controlPoints: 0.22, 1.08, 0.34, 1)
                    : CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.6, 1)
                context.allowsImplicitAnimation = true
                animator().setFrame(targetFrame, display: true)
            }
        } else {
            setFrame(targetFrame, display: true)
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

/// SwiftUI controls inside a borderless, non-activating panel otherwise swallow
/// the first click (it activates the window instead of pressing the button).
@MainActor
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
