import AppKit
import Foundation

struct NotchGeometry {
    let screen: NSScreen
    let hasPhysicalNotch: Bool
    let compactFrame: NSRect
    let expandedFrame: NSRect

    var compactCornerRadius: CGFloat { hasPhysicalNotch ? 10 : 16 }
    var expandedCornerRadius: CGFloat { hasPhysicalNotch ? 24 : 26 }
}

enum NotchDetector {
    static func currentScreen() -> NSScreen {
        screen(containing: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens[0]
    }

    static func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    /// True while the pointer is in the notch / menu bar band at the top of a display.
    static func isPointerAtTop(of screen: NSScreen) -> Bool {
        let mouse = NSEvent.mouseLocation
        guard NSMouseInRect(mouse, screen.frame, false) else { return false }
        let geometry = geometry(for: screen)
        let tolerance = geometry.hasPhysicalNotch
            ? max(130, geometry.compactFrame.width / 2 + 45)
            : 175
        let bandTop = screen.frame.maxY
        let bandBottom = geometry.hasPhysicalNotch ? bandTop - 56 : screen.visibleFrame.maxY - 26
        return mouse.y >= bandBottom && abs(mouse.x - screen.frame.midX) <= tolerance
    }

    static func geometry(for screen: NSScreen = NotchDetector.currentScreen()) -> NotchGeometry {
        let leftArea = screen.auxiliaryTopLeftArea
        let rightArea = screen.auxiliaryTopRightArea
        let safeTop = screen.safeAreaInsets.top
        let hasPhysicalNotch = safeTop > 0 && leftArea != nil && rightArea != nil

        let notchWidth: CGFloat
        if let leftArea, let rightArea {
            notchWidth = max(174, screen.frame.width - leftArea.width - rightArea.width)
        } else {
            notchWidth = 190
        }

        let compactSize = NSSize(width: notchWidth, height: hasPhysicalNotch ? max(32, safeTop) : 34)
        let expandedSize = NSSize(
            width: min(700, screen.visibleFrame.width - 40),
            height: min(540, screen.visibleFrame.height - 60)
        )

        let compactTop = hasPhysicalNotch ? screen.frame.maxY : screen.visibleFrame.maxY - 2
        let expandedTop = hasPhysicalNotch ? screen.frame.maxY : screen.visibleFrame.maxY - 2

        let compactFrame = NSRect(
            x: screen.frame.midX - compactSize.width / 2,
            y: compactTop - compactSize.height,
            width: compactSize.width,
            height: compactSize.height
        )
        let expandedFrame = NSRect(
            x: screen.frame.midX - expandedSize.width / 2,
            y: expandedTop - expandedSize.height,
            width: expandedSize.width,
            height: expandedSize.height
        )

        return NotchGeometry(
            screen: screen,
            hasPhysicalNotch: hasPhysicalNotch,
            compactFrame: compactFrame,
            expandedFrame: expandedFrame
        )
    }
}
