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

    /// The display frame a pointer counts as on, picked with the inclusive
    /// `pointerHolds` — `NSMouseInRect` leaves out a display's bottom and right
    /// edges, so a pointer there matched no screen and the island, launcher
    /// and ring fell back to the main display.
    static func frameIndex(containing point: NSPoint, in frames: [NSRect]) -> Int? {
        frames.firstIndex { NotchPanel.pointerHolds(point, frame: $0, margin: 0) }
    }

    static func screen(containing point: NSPoint) -> NSScreen? {
        frameIndex(containing: point, in: NSScreen.screens.map(\.frame)).map { NSScreen.screens[$0] }
    }

    /// True while the pointer is in the notch / menu bar band at the top of a display.
    /// `pillWidth` is the closed pill's measured width (notch + both wings).
    static func isPointerAtTop(of screen: NSScreen, pillWidth: CGFloat? = nil) -> Bool {
        let geometry = geometry(for: screen)
        return isPointerAtTop(
            mouse: NSEvent.mouseLocation,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            hasPhysicalNotch: geometry.hasPhysicalNotch,
            compactFrame: geometry.compactFrame,
            pillWidth: pillWidth
        )
    }

    /// Pure core of the top-band test, so it can be pinned with fixtures. A
    /// pill that hugs wide wings has to stay hoverable right out to its edge,
    /// or the clock and the agent count sit in a dead zone.
    static func isPointerAtTop(
        mouse: NSPoint,
        screenFrame: NSRect,
        visibleFrame: NSRect,
        hasPhysicalNotch: Bool,
        compactFrame: NSRect,
        pillWidth: CGFloat? = nil
    ) -> Bool {
        guard NSMouseInRect(mouse, screenFrame, false) else { return false }
        let tolerance = hoverTolerance(
            hasPhysicalNotch: hasPhysicalNotch,
            notchWidth: compactFrame.width,
            pillWidth: pillWidth ?? compactFrame.width
        )
        let bandTop = screenFrame.maxY
        let bandBottom = hasPhysicalNotch ? bandTop - 56 : visibleFrame.maxY - 26
        return mouse.y >= bandBottom && abs(mouse.x - screenFrame.midX) <= tolerance
    }

    /// How far from the display's centre the hover band reaches. The closed
    /// pill hugs what it shows, so the band follows whichever is wider: the
    /// bare notch or the measured pill. A narrow pill keeps its old reach.
    static func hoverTolerance(hasPhysicalNotch: Bool, notchWidth: CGFloat, pillWidth: CGFloat) -> CGFloat {
        let notchBased = hasPhysicalNotch ? max(130, notchWidth / 2 + 45) : 175
        return max(notchBased, pillWidth / 2 + 45)
    }

    static func geometry(for screen: NSScreen = NotchDetector.currentScreen()) -> NotchGeometry {
        // Snapshot-matrix override: render the no-notch layout on a notched
        // host. Only read in the offscreen snapshot path; the running app
        // always uses the real screen.
        let forceNoNotch = ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_NO_NOTCH"] == "1"
        let leftArea = forceNoNotch ? nil : screen.auxiliaryTopLeftArea
        let rightArea = forceNoNotch ? nil : screen.auxiliaryTopRightArea
        let safeTop = forceNoNotch ? 0 : screen.safeAreaInsets.top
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
