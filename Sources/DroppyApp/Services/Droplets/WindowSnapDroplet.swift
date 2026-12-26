@preconcurrency import ApplicationServices
import AppKit
import Foundation

// MARK: - Pure snap geometry

enum SnapRegion: String, CaseIterable, Hashable, Sendable {
    case left, right, topLeft, topRight, bottomLeft, bottomRight

    var label: String {
        switch self {
        case .left: L10n.s("Left half")
        case .right: L10n.s("Right half")
        case .topLeft: L10n.s("Top left")
        case .topRight: L10n.s("Top right")
        case .bottomLeft: L10n.s("Bottom left")
        case .bottomRight: L10n.s("Bottom right")
        }
    }
}

enum SnapEdge: String, Hashable, Sendable {
    case left, right, top, bottom
}

/// Frame maths for the six snap regions. Testable with an ordinary NSRect; no
/// Accessibility, no windows, no screen required. "Top" is the smaller Y so a
/// caller using SwiftUI-style coordinates gets the expected result.
enum SnapGeometry {
    static func frame(for region: SnapRegion, in screen: CGRect, gap: CGFloat = 8) -> CGRect {
        let safeGap = gap.isFinite ? gap : 0
        let usable = screen.insetBy(dx: safeGap, dy: safeGap)
        let halfWidth = max(0, usable.width / 2)
        let halfHeight = max(0, (usable.height - safeGap) / 2)
        let rightX = usable.minX + halfWidth
        let bottomY = usable.minY + halfHeight + safeGap
        switch region {
        case .left:
            return CGRect(x: usable.minX, y: usable.minY, width: halfWidth, height: usable.height)
        case .right:
            return CGRect(x: rightX, y: usable.minY, width: halfWidth, height: usable.height)
        case .topLeft:
            return CGRect(x: usable.minX, y: usable.minY, width: halfWidth, height: halfHeight)
        case .topRight:
            return CGRect(x: rightX, y: usable.minY, width: halfWidth, height: halfHeight)
        case .bottomLeft:
            return CGRect(x: usable.minX, y: bottomY, width: halfWidth, height: halfHeight)
        case .bottomRight:
            return CGRect(x: rightX, y: bottomY, width: halfWidth, height: halfHeight)
        }
    }

    static func fullFrame(in screen: CGRect, gap: CGFloat = 8) -> CGRect {
        let safeGap = gap.isFinite ? gap : 0
        return screen.insetBy(dx: safeGap, dy: safeGap)
    }

    /// Which region an edge-drag resolves to. Returns nil when the pointer is
    /// near an edge that has no matching two-way region (e.g. middle of top).
    static func region(draggingTo edge: SnapEdge, at point: CGPoint, in screen: CGRect, threshold: CGFloat = 40) -> SnapRegion? {
        let nearLeft = point.x - screen.minX <= threshold
        let nearRight = screen.maxX - point.x <= threshold
        let nearTop = point.y - screen.minY <= threshold
        let nearBottom = screen.maxY - point.y <= threshold
        switch edge {
        case .left:
            if nearTop { return .topLeft }
            if nearBottom { return .bottomLeft }
            return nearLeft || nearRight ? .left : nil
        case .right:
            if nearTop { return .topRight }
            if nearBottom { return .bottomRight }
            return nearLeft || nearRight ? .right : nil
        case .top:
            if nearLeft { return .topLeft }
            if nearRight { return .topRight }
            return nil
        case .bottom:
            if nearLeft { return .bottomLeft }
            if nearRight { return .bottomRight }
            return nil
        }
    }

    static func edge(of point: CGPoint, in screen: CGRect, threshold: CGFloat = 40) -> SnapEdge? {
        let distances: [(SnapEdge, CGFloat)] = [
            (.left, point.x - screen.minX),
            (.right, screen.maxX - point.x),
            (.top, point.y - screen.minY),
            (.bottom, screen.maxY - point.y),
        ]
        guard let closest = distances.min(by: { $0.1 < $1.1 }), closest.1 <= threshold else { return nil }
        return closest.0
    }
}

// MARK: - Running service

/// Moves and resizes the frontmost window through the Accessibility API.
/// Permission is requested only from `requestPermission()`, which the lead
/// calls from the store's enable action after showing the explanation.
@MainActor
final class WindowSnapDropletService: ObservableObject, DropletStartable {
    static let shared = WindowSnapDropletService()

    @Published private(set) var lastRegion: SnapRegion?
    @Published private(set) var statusText = ""

    let defaults: UserDefaults
    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.windowSnap) }
    static var isTrusted: Bool { AXIsProcessTrusted() }

    func start() {
        refreshStatus()
        WindowSnapTrigger.shared.refresh()
    }

    func stop() { WindowSnapTrigger.shared.stop() }

    func settingsChanged() {
        refreshStatus()
        WindowSnapTrigger.shared.refresh()
    }

    private func refreshStatus() {
        statusText = Self.isTrusted ? "" : L10n.s("Window Snap needs Accessibility, which is asked for when you turn it on.")
    }

    /// Call only from the owner's enable action.
    static func requestPermission() {
        let options = NSDictionary(dictionary: [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true,
        ])
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Apply a region to the frontmost window. Returns false if the droplet is
    /// off, permission is missing, or there is no frontmost window.
    @discardableResult
    func snap(_ region: SnapRegion, screen: CGRect? = nil) -> Bool {
        guard isEnabled, Self.isTrusted else {
            refreshStatus()
            return false
        }
        guard let targetScreen = screen ?? NSScreen.main?.visibleFrame else { return false }
        let frame = SnapGeometry.frame(for: region, in: targetScreen)
        guard let window = frontWindow() else { return false }
        let placed = place(window, at: frame)
        if placed { lastRegion = region }
        return placed
    }

    @discardableResult
    func maximize(screen: CGRect? = nil) -> Bool {
        guard isEnabled, Self.isTrusted,
              let targetScreen = screen ?? NSScreen.main?.visibleFrame,
              let window = frontWindow() else { return false }
        return place(window, at: SnapGeometry.fullFrame(in: targetScreen))
    }

    /// Convenience for a global drag monitor the lead wires: resolve an edge
    /// drag to a region, then snap it.
    @discardableResult
    func handleDrag(edge: SnapEdge, point: CGPoint, screen: CGRect) -> Bool {
        guard let region = SnapGeometry.region(draggingTo: edge, at: point, in: screen) else { return false }
        return snap(region, screen: screen)
    }

    nonisolated static func isValidPlacementFrame(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite
            && frame.origin.x.isFinite && frame.origin.y.isFinite
            && frame.size.width.isFinite && frame.size.height.isFinite
            && frame.size.width > 0 && frame.size.height > 0
    }

    private func frontWindow() -> AXUIElement? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private func place(_ window: AXUIElement, at frame: CGRect) -> Bool {
        guard Self.isValidPlacementFrame(frame) else { return false }
        var position = CGPoint(x: frame.minX, y: frame.minY)
        var size = CGSize(width: frame.width, height: frame.height)
        guard let positionValue = (withUnsafePointer(to: &position) { AXValueCreate(.cgPoint, $0) }),
              let sizeValue = (withUnsafePointer(to: &size) { AXValueCreate(.cgSize, $0) }) else { return false }
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue) == .success
        let resized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue) == .success
        return moved && resized
    }
}
