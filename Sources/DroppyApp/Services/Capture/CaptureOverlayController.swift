import AppKit
import CoreGraphics
import Foundation

// MARK: - Pure selection maths

/// What a mouse-up inside the marquee means. Pure so the click-vs-drag rule
/// and the dimming geometry are testable without windows or a screen.
public enum MarqueeSelection {
    /// A drag past `clickThreshold` on either axis produces its normalised
    /// rect clipped to the screen; a click (below the threshold on both)
    /// returns `fullScreen`, so a tap selects the whole display — that is how
    /// Text Capture keeps its whole-display fallback one gesture away. The
    /// input points are in the overlay view's flipped, top-left space, which
    /// is already display-local because each overlay covers exactly one
    /// screen: the confirmed rect feeds `captureArea` directly.
    public static func confirmed(from start: CGPoint, to end: CGPoint,
                                 fullScreen: CGRect,
                                 clickThreshold: CGFloat = 4) -> CGRect {
        let dragged = MarkupGeometry.rectangle(from: start, to: end)
        guard max(dragged.width, dragged.height) >= clickThreshold else { return fullScreen }
        return dragged.intersection(fullScreen)
    }

    /// The dimmed rects surrounding a clear selection hole: the bands above
    /// and below span the full width, the left and right bands fill the
    /// selection's vertical range. Anything outside `bounds` is clipped away.
    public static func dimmingRects(around selection: CGRect, in bounds: CGRect) -> [CGRect] {
        let stdBounds = bounds.standardized
        guard !stdBounds.isEmpty else { return [] }
        let sel = selection.standardized.intersection(stdBounds)
        guard !sel.isNull, !sel.isEmpty else { return [stdBounds] }
        let top = CGRect(x: stdBounds.minX, y: stdBounds.minY,
                         width: stdBounds.width, height: max(0, sel.minY - stdBounds.minY))
        let bottom = CGRect(x: stdBounds.minX, y: sel.maxY,
                            width: stdBounds.width, height: max(0, stdBounds.maxY - sel.maxY))
        let left = CGRect(x: stdBounds.minX, y: sel.minY,
                          width: max(0, sel.minX - stdBounds.minX), height: sel.height)
        let right = CGRect(x: sel.maxX, y: sel.minY,
                           width: max(0, stdBounds.maxX - sel.maxX), height: sel.height)
        return [top, bottom, left, right].filter { !$0.isEmpty }
    }
}

// MARK: - Overlay windows

/// A screen-covering panel. Borderless windows refuse key status by default,
/// but the marquee needs key events for esc and return, so both are overridden.
@MainActor
private final class CaptureOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The tracking view inside each screen's overlay. It is flipped, so view
/// points are already in the Quartz top-left convention the capture filters
/// and `SCWindow` frames use — a dragged rect on a screen *is* the
/// display-local rect `captureArea` wants.
@MainActor
private final class CaptureOverlayView: NSView {
    var overlayMode: CaptureOverlayController.Mode = .region
    /// The Quartz-global frame of the screen this view covers; window frames
    /// are translated into view coords relative to it and hover positions back.
    var screenQuartzFrame: CGRect = .zero
    var displayID: CGDirectDisplayID = 0
    var highlightedWindow: CaptureWindowSource?
    var onRegionConfirm: (@MainActor (CGRect) -> Void)?
    /// Hover position in Quartz-global space, for window hit-testing.
    var onHover: (@MainActor (CGPoint) -> Void)?
    var onWindowClick: (@MainActor () -> Void)?

    private var dragStart: CGPoint?
    private(set) var selection: CGRect?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: overlayMode == .region ? .crosshair : .arrow)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        switch overlayMode {
        case .region: drawRegion()
        case .window: drawWindowHighlight()
        }
    }

    private func drawRegion() {
        NSColor.black.withAlphaComponent(0.25).setFill()
        guard let selection, !selection.isEmpty else {
            NSBezierPath.fill(bounds)
            return
        }
        for rect in MarqueeSelection.dimmingRects(around: selection, in: bounds) {
            NSBezierPath.fill(rect)
        }
        NSColor.white.withAlphaComponent(0.9).setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 1
        border.stroke()
        drawLabel(L10n.f("%lld × %lld", Int(selection.width.rounded(.toNearestOrAwayFromZero)),
                                    Int(selection.height.rounded(.toNearestOrAwayFromZero))),
                  near: selection, below: true)
    }

    private func drawWindowHighlight() {
        NSColor.black.withAlphaComponent(0.18).setFill()
        NSBezierPath.fill(bounds)
        guard let window = highlightedWindow else { return }
        let local = CGRect(
            x: window.frame.minX - screenQuartzFrame.minX,
            y: window.frame.minY - screenQuartzFrame.minY,
            width: window.frame.width,
            height: window.frame.height
        ).intersection(bounds)
        guard !local.isEmpty else { return }
        let accent = NSColor(calibratedRed: 0.43, green: 0.48, blue: 0.95, alpha: 1)
        accent.withAlphaComponent(0.22).setFill()
        NSBezierPath(rect: local).fill()
        accent.setStroke()
        let border = NSBezierPath(rect: local.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        border.stroke()
        drawLabel(window.displayTitle, near: local, below: false)
    }

    /// A small dark plate with centred text, placed just outside `rect`
    /// (below for a marquee, above for a window title) and flipped inside
    /// when it would run off the screen.
    private func drawLabel(_ text: String, near rect: CGRect, below: Bool) {
        guard !text.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let plate = CGRect(x: 0, y: 0, width: size.width + 14, height: size.height + 8)
        var origin = CGPoint(x: rect.midX - plate.width / 2,
                             y: below ? rect.maxY + 8 : rect.minY - plate.height - 8)
        if below, origin.y + plate.height > bounds.maxY - 4 { origin.y = rect.minY - plate.height - 8 }
        if !below, origin.y < bounds.minY + 4 { origin.y = rect.maxY + 8 }
        origin.y = min(max(origin.y, bounds.minY + 4), max(bounds.minY + 4, bounds.maxY - plate.height - 4))
        origin.x = min(max(origin.x, bounds.minX + 8), max(bounds.minX + 8, bounds.maxX - plate.width - 8))
        let frame = plate.offsetBy(dx: origin.x, dy: origin.y)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
        (text as NSString).draw(at: CGPoint(x: origin.x + 7, y: origin.y + 4),
                                withAttributes: attributes)
    }

    // MARK: Mouse

    private func quartzPoint(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: screenQuartzFrame.minX + point.x, y: screenQuartzFrame.minY + point.y)
    }

    override func mouseDown(with event: NSEvent) {
        switch overlayMode {
        case .region:
            dragStart = convert(event.locationInWindow, from: nil)
            selection = nil
            needsDisplay = true
        case .window:
            onHover?(quartzPoint(for: event))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard overlayMode == .region, let start = dragStart else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = MarkupGeometry.rectangle(from: start, to: point).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        switch overlayMode {
        case .region:
            guard let start = dragStart else { return }
            dragStart = nil
            let rect = MarqueeSelection.confirmed(from: start,
                                                  to: convert(event.locationInWindow, from: nil),
                                                  fullScreen: bounds)
            selection = rect
            needsDisplay = true
            onRegionConfirm?(rect)
        case .window:
            onWindowClick?()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard overlayMode == .window else { return }
        onHover?(quartzPoint(for: event))
    }
}

// MARK: - Controller

/// Runs the screen-spanning capture overlay: a borderless transparent panel
/// per screen, a dimmed marquee for region capture, or a click/arrow-key
/// window picker. Esc and ⌃C cancel; release or ↩ confirms; arrows and Tab
/// cycle the window list front-to-back. Everything here is main-actor UI —
/// the testable rules live in `MarqueeSelection`, `CaptureGeometry` and
/// `WindowPickerFilter`.
@MainActor
final class CaptureOverlayController {
    static let shared = CaptureOverlayController()

    enum Mode {
        case region
        case window
    }

    /// A confirmed marquee drag: which display, and the rect in display-local
    /// top-left points — the exact form `captureArea` takes.
    struct RegionSelection {
        let displayID: CGDirectDisplayID
        let rect: CGRect
    }

    private(set) var isActive = false
    private var mode: Mode = .region
    private var panels: [CaptureOverlayPanel] = []
    private var views: [CaptureOverlayView] = []
    private var monitors: [Any] = []
    private var deactivateObserver: NSObjectProtocol?
    private var regionCompletion: ((RegionSelection?) -> Void)?
    private var windowCompletion: ((CaptureWindowSource?) -> Void)?
    private var pickable: [CaptureWindowSource] = []
    private var highlightedID: CGWindowID?

    private init() {}

    /// Marquee over every screen. `completion(nil)` means cancelled.
    func pickRegion(completion: @escaping (RegionSelection?) -> Void) {
        guard begin(mode: .region) else { completion(nil); return }
        regionCompletion = completion
    }

    /// Click-or-arrow window picker over every screen. The shareable-content
    /// catalogue must already be loaded — callers run permission first, which
    /// is also the only moment macOS is asked for it.
    func pickWindow(completion: @escaping (CaptureWindowSource?) -> Void) {
        guard begin(mode: .window) else { completion(nil); return }
        windowCompletion = completion
    }

    /// Dismisses the overlay and reports a cancel to whichever flow is open.
    func cancel() {
        guard isActive else { return }
        let region = regionCompletion
        let window = windowCompletion
        teardown()
        region?(nil)
        window?(nil)
    }

    // MARK: Lifecycle

    private func begin(mode: Mode) -> Bool {
        guard !isActive else { return false }
        guard let main = NSScreen.screens.first else { return false }
        self.mode = mode
        pickable = WindowPickerFilter.pickable(
            CaptureService.shared.catalog.windows,
            excluding: ProcessInfo.processInfo.processIdentifier
        )
        highlightedID = pickable.first?.id
        let mainHeight = main.frame.height
        for screen in NSScreen.screens {
            let panel = CaptureOverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let view = CaptureOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.overlayMode = mode
            view.displayID = Self.displayID(for: screen)
            view.screenQuartzFrame = CaptureGeometry.quartzRect(forScreenFrame: screen.frame,
                                                              mainScreenHeight: mainHeight)
            view.highlightedWindow = highlighted()
            view.onRegionConfirm = { [weak self, weak view] rect in
                guard let view else { return }
                self?.confirmRegion(rect, on: view.displayID)
            }
            view.onHover = { [weak self] point in self?.hover(at: point) }
            view.onWindowClick = { [weak self] in self?.confirmWindow() }
            panel.contentView = view
            panels.append(panel)
            views.append(view)
        }
        isActive = true

        let keyHandler: (NSEvent) -> NSEvent? = { [weak self] event in
            guard let self, Self.isHandledKey(event) else { return event }
            // Whether the event is eaten can't hop to the main actor and back,
            // so keys we act on are consumed unconditionally and the action
            // itself reaches the main actor through onMain.
            onMain { self.handleKey(event) }
            return nil
        }
        if let keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: keyHandler) {
            monitors.append(keyMonitor)
        }
        deactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            onMain { self?.cancel() }
        }

        // The app must be frontmost for the key monitor and for a panel to
        // accept clicks above everything else; the overlay leaves again as
        // soon as the pick is done.
        NSApp.activate()
        for panel in panels { panel.orderFront(nil) }
        let keyPanel = panels.first(where: { NotchPanel.pointerHolds(NSEvent.mouseLocation, frame: $0.frame, margin: 0) }) ?? panels.first
        keyPanel?.makeKeyAndOrderFront(nil)
        return true
    }

    private func teardown() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
            panel.contentView = nil
        }
        panels = []
        views = []
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        if let deactivateObserver { NotificationCenter.default.removeObserver(deactivateObserver) }
        deactivateObserver = nil
        regionCompletion = nil
        windowCompletion = nil
        pickable = []
        highlightedID = nil
        isActive = false
    }

    // MARK: Keys

    /// Pure key check the monitor can run off-actor: esc, return, keypad
    /// enter, tab, the four arrows, and ⌃C.
    nonisolated private static func isHandledKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53, 36, 76, 48, 123, 124, 125, 126:
            return true
        case 8:
            return event.modifierFlags.contains(.control)
        default:
            return false
        }
    }

    private func handleKey(_ event: NSEvent) {
        switch event.keyCode {
        case 53:    // esc
            cancel()
        case 8:     // ⌃C (filtered on the modifier above)
            cancel()
        case 36, 76:    // return / keypad enter
            confirmCurrent()
        case 48, 123, 124, 125, 126:    // tab and the arrow keys cycle windows
            if mode == .window { cycleHighlight() }
        default:
            break
        }
    }

    // MARK: Confirm

    private func confirmRegion(_ rect: CGRect, on displayID: CGDirectDisplayID) {
        guard isActive, let completion = regionCompletion else { return }
        teardown()
        completion(RegionSelection(displayID: displayID, rect: rect))
    }

    private func confirmWindow() {
        guard isActive, let completion = windowCompletion else { return }
        let picked = highlighted() ?? pickable.first
        teardown()
        completion(picked)
    }

    /// ↩ in region mode confirms an in-progress drag; with nothing dragged it
    /// takes the whole screen under the pointer, matching a click.
    private func confirmCurrent() {
        switch mode {
        case .region:
            if let view = views.first(where: { $0.selection != nil }), let selection = view.selection {
                confirmRegion(selection, on: view.displayID)
            } else {
                let view = views.first { view in
                    guard let panel = panels.first(where: { $0.contentView === view }) else { return false }
                    return NotchPanel.pointerHolds(NSEvent.mouseLocation, frame: panel.frame, margin: 0)
                } ?? views.first
                if let view { confirmRegion(view.bounds, on: view.displayID) }
            }
        case .window:
            confirmWindow()
        }
    }

    // MARK: Window mode

    private func hover(at point: CGPoint) {
        highlightedID = WindowPickerFilter.topmost(at: point, in: pickable)?.id
        refreshHighlights()
    }

    private func cycleHighlight() {
        highlightedID = WindowPickerFilter.next(pickable, after: highlightedID)?.id
        refreshHighlights()
    }

    private func highlighted() -> CaptureWindowSource? {
        pickable.first { $0.id == highlightedID }
    }

    private func refreshHighlights() {
        let current = highlighted()
        for view in views {
            view.highlightedWindow = current
            view.needsDisplay = true
        }
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
