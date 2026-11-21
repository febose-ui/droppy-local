import AppKit
import SwiftUI

/// A Spotlight-shaped, non-activating panel. Content is mounted only while
/// shown so a hidden launcher costs nothing, and the floating level is set
/// *after* `isFloatingPanel` (which resets it to `.floating`).
@MainActor
final class LauncherPanel: LazyContentPanel {
    weak var center: LauncherCenter?

    private static let size = NSSize(width: 640, height: 460)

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
        guard let screen else { orderFrontRegardless(); return }
        let visible = screen.visibleFrame
        let size = Self.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.maxY - size.height - 88
        )
        setFrame(NSRect(origin: origin, size: size), display: true)
        orderFrontRegardless()
        makeKey()
    }
}
