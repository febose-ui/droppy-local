import AppKit
import SwiftUI

/// A Spotlight-shaped, non-activating panel. Content is mounted only while
/// shown so a hidden launcher costs nothing, and the floating level is set
/// *after* `isFloatingPanel` (which resets it to `.floating`).
@MainActor
final class LauncherPanel: LazyContentPanel {
    weak var center: LauncherCenter?

    /// The same size `LauncherView` draws, so the window can never be smaller
    /// than its content.
    private static let size = LauncherView.contentSize

    init(center: LauncherCenter) {
        self.center = center
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        makeContent = { [weak center] in
            NotchHostingView(rootView: LauncherView(center: center ?? .shared))
        }
        isReleasedWhenClosed = false
    }

    /// Centred near the top of the display with the pointer, the way a
    /// keyboard launcher should appear.
    func placeAndShow() {
        let screen = NotchDetector.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main
        let size = Self.size
        guard let screen else {
            // No resolvable screen is effectively unreachable; keep the panel's
            // existing placement rather than moving it to the origin.
            orderFrontRegardless()
            makeKey()
            return
        }
        let visible = screen.visibleFrame
        let inset: CGFloat = 16
        // Keep the whole panel on the display even on a short screen; the
        // preferred spot stays 88 pt below the menu bar.
        let x = min(max(visible.midX - size.width / 2, visible.minX + inset),
                    max(visible.minX + inset, visible.maxX - size.width - inset))
        let y = min(max(visible.maxY - size.height - 88, visible.minY + inset),
                    max(visible.minY + inset, visible.maxY - size.height - inset))
        setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        orderFrontRegardless()
        makeKey()
    }
}
