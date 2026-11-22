import AppKit
import XCTest
@testable import DroppyApp

/// Regressions from the 2026-11-20 island-shell source audit. Pure fixtures
/// only: no live app, no global input and no preference domains are touched.
@MainActor
final class Hunt1120ShellTests: XCTestCase {

    // H-SHELL-1: the closed pill hugs its wings, so the hover band has to
    // follow the measured pill width. The old notch-only tolerance left the
    // clock and agent-count wings dead to hover.
    func testHoverBandCoversTheMeasuredPillWings() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = NSRect(x: 0, y: 38, width: 1512, height: 944)
        let compact = NSRect(x: 650, y: 944, width: 212, height: 38) // centred on 756
        // A 332pt pill's trailing wing ends ~156pt right of the display centre.
        let wing = NSPoint(x: 756 + 156, y: 960)
        XCTAssertFalse(
            NotchDetector.isPointerAtTop(mouse: wing, screenFrame: screenFrame, visibleFrame: visibleFrame,
                                         hasPhysicalNotch: true, compactFrame: compact),
            "the notch-only band never reached the wing"
        )
        XCTAssertTrue(
            NotchDetector.isPointerAtTop(mouse: wing, screenFrame: screenFrame, visibleFrame: visibleFrame,
                                         hasPhysicalNotch: true, compactFrame: compact, pillWidth: 332),
            "a wide pill must stay hoverable out to its wing"
        )

        // The same on a display without a notch.
        let plainFrame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let plainVisible = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let plainCompact = NSRect(x: 505, y: 0, width: 190, height: 34) // centred on 600
        let farWing = NSPoint(x: 830, y: 790)
        XCTAssertFalse(
            NotchDetector.isPointerAtTop(mouse: farWing, screenFrame: plainFrame, visibleFrame: plainVisible,
                                         hasPhysicalNotch: false, compactFrame: plainCompact)
        )
        XCTAssertTrue(
            NotchDetector.isPointerAtTop(mouse: farWing, screenFrame: plainFrame, visibleFrame: plainVisible,
                                         hasPhysicalNotch: false, compactFrame: plainCompact, pillWidth: 500)
        )

        // A pill that is only as wide as the notch keeps its original reach.
        XCTAssertEqual(NotchDetector.hoverTolerance(hasPhysicalNotch: true, notchWidth: 212, pillWidth: 212), 151)
        XCTAssertEqual(NotchDetector.hoverTolerance(hasPhysicalNotch: false, notchWidth: 190, pillWidth: 190), 175)
        XCTAssertGreaterThan(NotchDetector.hoverTolerance(hasPhysicalNotch: true, notchWidth: 212, pillWidth: 500),
                             NotchDetector.hoverTolerance(hasPhysicalNotch: true, notchWidth: 212, pillWidth: 212))
    }

    // H-SHELL-2: every explicit open entry point goes through setExpanded(true).
    // It must reveal a user-hidden pill, but never one hidden for a frontmost app.
    func testExplicitOpenRevealsUserHiddenPillButNotAppHiddenPill() {
        let userHidden = NotchPanel.openRevealsHiddenPill(isHiddenByUser: true, isHiddenForApp: false)
        XCTAssertTrue(userHidden.reveal)
        XCTAssertTrue(userHidden.canOpen)

        let appHidden = NotchPanel.openRevealsHiddenPill(isHiddenByUser: true, isHiddenForApp: true)
        XCTAssertFalse(appHidden.reveal, "an app-hidden pill must stay hidden")
        XCTAssertFalse(appHidden.canOpen)

        let normal = NotchPanel.openRevealsHiddenPill(isHiddenByUser: false, isHiddenForApp: false)
        XCTAssertFalse(normal.reveal)
        XCTAssertTrue(normal.canOpen)
    }

    // Pass 9: every "which display is the pointer on" pick used `NSMouseInRect`,
    // which leaves out a display's bottom and right edges. A pointer parked
    // there matched no screen, so the island hotkey, the Pulse launcher, the
    // floating player, "Under pointer" live activities and the action ring all
    // fell back to the main display.
    func testScreenPickCountsThePointerEdges() {
        let main = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let side = NSRect(x: 1920, y: -120, width: 1920, height: 1200)

        // Bottom edge (min-Y in AppKit coordinates) of the side display.
        let bottomEdge = NSPoint(x: 2000, y: side.minY)
        XCTAssertEqual(NotchDetector.frameIndex(containing: bottomEdge, in: [main, side]), 1)
        XCTAssertFalse(NSMouseInRect(bottomEdge, side, false),
                       "the old pick really did miss that edge — the seam matters")

        // Right edge of the rightmost display — nothing borders it, so the
        // old pick matched no screen at all.
        let rightEdge = NSPoint(x: side.maxX, y: 400)
        XCTAssertEqual(NotchDetector.frameIndex(containing: rightEdge, in: [main, side]), 1)
        XCTAssertFalse(NSMouseInRect(rightEdge, side, false))

        // Top and left edges were already included; interior and off-screen
        // points are unchanged.
        XCTAssertEqual(NotchDetector.frameIndex(containing: NSPoint(x: 960, y: main.maxY), in: [main, side]), 0)
        XCTAssertEqual(NotchDetector.frameIndex(containing: NSPoint(x: 5, y: 5), in: [main, side]), 0)
        XCTAssertNil(NotchDetector.frameIndex(containing: NSPoint(x: -50, y: 5000), in: [main, side]))
    }
}
