import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Presentation state shared by AppKit's panel lifecycle and the SwiftUI
/// content. It survives unmounting so each open starts hidden and a close can
/// play before the panel's content is dropped.
final class CommandCenterPresentation: ObservableObject {
    @Published var presented = false
    @Published var isDismissing = false
}

/// The menu popup panel owns Command Center-specific scroll routing because
/// the pinned chrome is a sibling overlay, not a child of the tile scroll view.
/// Ordinary clicks still hit the buttons/pager first, but scroll-wheel events
/// over any part of the canopy are handed to the board below. That matches the
/// behaviour of controls inside a native scroll view without reimplementing
/// scrolling or weakening the transparent dead-zone click shield.
final class CommandCenterMenuPanel: LazyContentPanel {
    let presentation = CommandCenterPresentation()
    /// AppDelegate owns the animated dismissal; the panel only forwards the
    /// key equivalent so Escape feels like every other transient macOS menu.
    var onEscape: (() -> Void)?
    private weak var cachedCanopyShield: CommandCenterCanopyHitShieldView?

    /// The popup is a borderless non-activating panel, so it has to stay able to
    /// take key focus for Escape and the board's keyboard focus ring to work.
    override var canBecomeKey: Bool { true }

    static func shouldHandleEscape(keyCode: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        keyCode == kVK_Escape && modifierFlags.intersection([.command, .option, .control]).isEmpty
    }

    override func keyDown(with event: NSEvent) {
        if Self.shouldHandleEscape(keyCode: Int(event.keyCode), modifierFlags: event.modifierFlags), let onEscape {
            onEscape()
        } else {
            super.keyDown(with: event)
        }
    }

    /// Escape can also arrive as the standard `cancelOperation` action (for
    /// example from an AppKit control in the responder chain), so the same
    /// dismissal is offered through that path.
    override func cancelOperation(_ sender: Any?) {
        guard let onEscape else {
            super.cancelOperation(sender)
            return
        }
        onEscape()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel,
           forwardCanopyScroll(event, at: windowPoint(for: event)) {
            return
        }
        super.sendEvent(event)
    }

    /// Real window events carry window-relative coordinates. Synthetic or
    /// injected events can lack a window; in that case AppKit exposes global
    /// screen coordinates, so convert them back before testing the canopy.
    private func windowPoint(for event: NSEvent) -> NSPoint {
        guard event.window === self else {
            return convertFromScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
        }
        return event.locationInWindow
    }

    /// Forwards a scroll only when the pointer is inside the mounted canopy
    /// shield. Kept separate from `sendEvent` so tests can exercise the real
    /// routing geometry without needing to inject a window-owned CGEvent.
    @discardableResult
    func forwardCanopyScroll(_ event: NSEvent, at point: NSPoint) -> Bool {
        guard let root = contentView,
              let shield = mountedCanopyShield(in: root) else { return false }
        let canopyFrame = shield.convert(shield.bounds, to: nil)
        guard canopyFrame.contains(point) else { return false }
        return shield.forwardScroll(event)
    }

    /// Scroll gestures arrive at display frequency, so do not walk the SwiftUI
    /// hosting tree for every event. The weak cache clears itself when the
    /// lazy panel unmounts and drops its content.
    private func mountedCanopyShield(in root: NSView) -> CommandCenterCanopyHitShieldView? {
        if let cachedCanopyShield, cachedCanopyShield.window === self {
            return cachedCanopyShield
        }
        let found = Self.findCanopyShield(in: root)
        cachedCanopyShield = found
        return found
    }

    private static func findCanopyShield(in view: NSView?) -> CommandCenterCanopyHitShieldView? {
        guard let view else { return nil }
        if let shield = view as? CommandCenterCanopyHitShieldView { return shield }
        for subview in view.subviews {
            if let found = findCanopyShield(in: subview) { return found }
        }
        return nil
    }
}
