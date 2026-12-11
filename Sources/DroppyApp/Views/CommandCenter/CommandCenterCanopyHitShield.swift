import AppKit
import SwiftUI

/// A transparent dead-zone shield over the pinned chrome. Clicks stop here so
/// a dissolved tile parked underneath cannot be activated through a gap in the
/// chrome, but scroll-wheel events are handed to the real scroll view below.
/// Forwarding the original `NSEvent` — rather than reinterpreting deltas —
/// keeps AppKit's native momentum, precision scrolling and rubber-banding.
struct CommandCenterCanopyHitShield: NSViewRepresentable {
    func makeNSView(context: Context) -> CommandCenterCanopyHitShieldView {
        CommandCenterCanopyHitShieldView()
    }

    func updateNSView(_ view: CommandCenterCanopyHitShieldView, context: Context) {}
}

final class CommandCenterCanopyHitShieldView: NSView {
    /// Resolved per axis: the vertical page scroll view and the Focus layout's
    /// horizontal strip are different views, and caching one for the other made
    /// sideways swipes over the canopy do nothing.
    private weak var verticalTarget: NSScrollView?
    private weak var horizontalTarget: NSScrollView?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func scrollWheel(with event: NSEvent) {
        forwardScroll(event)
    }

    /// Hands the original event to the real scroll view. Returns whether a
    /// scrollable target existed, so panel-level routing does not swallow an
    /// event when the board cannot scroll that way.
    ///
    /// The target follows the gesture's dominant axis: the Focus layout is one
    /// horizontal strip inside a page that does not scroll vertically, so a
    /// sideways swipe over the canopy reaches that strip instead of dying in
    /// the vertical outer scroll view.
    @discardableResult
    func forwardScroll(_ event: NSEvent) -> Bool {
        guard let target = targetScrollView(for: event) else { return false }
        target.scrollWheel(with: event)
        return true
    }

    private func targetScrollView(for event: NSEvent?) -> NSScrollView? {
        let horizontal = event.map { abs($0.scrollingDeltaX) > abs($0.scrollingDeltaY) } ?? false
        if let cached = cachedTarget(horizontally: horizontal),
           cached.window === window,
           Self.isScrollable(cached, horizontally: horizontal) {
            return cached
        }
        guard let root = window?.contentView else { return nil }
        if let found = Self.findScrollView(in: root, horizontally: horizontal) {
            store(found, horizontally: horizontal)
            return found
        }
        // Nothing scrolls along the gesture's main axis; the other axis is a
        // better target than a dead event, and matches AppKit's own routing in
        // a plain scroll view.
        if let fallback = Self.findScrollView(in: root, horizontally: !horizontal) {
            store(fallback, horizontally: !horizontal)
            return fallback
        }
        return nil
    }

    private func cachedTarget(horizontally: Bool) -> NSScrollView? {
        horizontally ? horizontalTarget : verticalTarget
    }

    private func store(_ scrollView: NSScrollView, horizontally: Bool) {
        if horizontally {
            horizontalTarget = scrollView
        } else {
            verticalTarget = scrollView
        }
    }

    private static func findScrollView(in view: NSView, horizontally: Bool) -> NSScrollView? {
        if let scroll = view as? NSScrollView, isScrollable(scroll, horizontally: horizontally) {
            return scroll
        }
        for subview in view.subviews {
            if let found = findScrollView(in: subview, horizontally: horizontally) { return found }
        }
        return nil
    }

    private static func isScrollable(_ scrollView: NSScrollView, horizontally: Bool) -> Bool {
        guard let document = scrollView.documentView else { return false }
        let visible = scrollView.contentView.documentVisibleRect
        if horizontally {
            return document.frame.width - visible.width > 1
        }
        return document.frame.height - visible.height > 1
    }
}
