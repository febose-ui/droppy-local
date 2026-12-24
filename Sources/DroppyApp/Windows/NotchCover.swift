import AppKit

/// "Hide physical notch": a black strip behind the menu bar of every screen
/// with a notch, so the bar reads as one black band and the notch disappears
/// into it. It sits just under the menu bar, takes no clicks, and stays out of
/// fullscreen spaces, where the menu bar is hidden anyway.
@MainActor
final class NotchCover {
    static let shared = NotchCover()
    static let key = "settings.live.hideNotch"

    private var windows: [NSWindow] = []
    private var shownFor: [NSRect] = []

    func apply() {
        let wanted = SettingsKey.bool(Self.key, default: false)
        let screens = wanted ? NSScreen.screens.filter { $0.safeAreaInsets.top > 0 } : []
        let frames = screens.map(Self.stripFrame)
        guard frames != shownFor else { return }
        windows.forEach {
            $0.orderOut(nil)
            $0.close()
        }
        windows = frames.map(Self.makeWindow)
        windows.forEach { $0.orderFrontRegardless() }
        shownFor = frames
    }

    static func stripFrame(for screen: NSScreen) -> NSRect {
        let height = max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
        return NSRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
    }

    private static func makeWindow(_ frame: NSRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.setFrame(frame, display: false)
        return window
    }
}
