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
    private weak var forwardedScrollView: NSScrollView?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func scrollWheel(with event: NSEvent) {
        forwardScroll(event)
    }

    /// Hands the original event to the real scroll view. Returns whether a
    /// vertically scrollable target existed, so panel-level routing does not
    /// swallow an event when the board is already unable to scroll.
    @discardableResult
    func forwardScroll(_ event: NSEvent) -> Bool {
        guard let target = targetScrollView() else { return false }
        target.scrollWheel(with: event)
        return true
    }

    private func targetScrollView() -> NSScrollView? {
        if let forwardedScrollView,
           forwardedScrollView.window === window,
           Self.isVerticallyScrollable(forwardedScrollView) {
            return forwardedScrollView
        }
        guard let root = window?.contentView else { return nil }
        let found = Self.findVerticalScrollView(in: root)
        forwardedScrollView = found
        return found
    }

    private static func findVerticalScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, isVerticallyScrollable(scroll) {
            return scroll
        }
        for subview in view.subviews {
            if let found = findVerticalScrollView(in: subview) { return found }
        }
        return nil
    }

    private static func isVerticallyScrollable(_ scrollView: NSScrollView) -> Bool {
        guard let document = scrollView.documentView else { return false }
        return document.frame.height - scrollView.contentView.documentVisibleRect.height > 1
    }
}
