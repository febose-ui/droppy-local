import AppKit
import XCTest
@testable import DroppyApp

final class MotionPolishTests: XCTestCase {
    func testIslandOpensSlowerThanItCloses() {
        let base = 0.35
        let opening = IslandMotion.panelTiming(baseResponse: base, opening: true)
        let closing = IslandMotion.panelTiming(baseResponse: base, opening: false)

        XCTAssertGreaterThan(opening.response, closing.response)
        XCTAssertEqual(opening.response, base * 1.18, accuracy: 0.0001)
        XCTAssertEqual(closing.response, base * 0.82, accuracy: 0.0001)
        XCTAssertLessThan(opening.damping, closing.damping)
        XCTAssertEqual(closing.unmountDelay, closing.response * 1.12, accuracy: 0.0001)
    }

    func testPanelTimingClampsAnImpossiblySmallBase() {
        let timing = IslandMotion.panelTiming(baseResponse: 0, opening: true)
        XCTAssertGreaterThanOrEqual(timing.response, 0.12)
        XCTAssertGreaterThan(timing.unmountDelay, 0)
    }

    func testMenuMorphStartsSmallAtTheTopCentre() {
        let final = NSRect(x: 100, y: 200, width: 360, height: 500)
        let start = IslandMotion.menuStartFrame(final: final, reduceMotion: false)
        XCTAssertEqual(start.midX, final.midX, accuracy: 0.001)
        XCTAssertEqual(start.maxY, final.maxY, accuracy: 0.001)
        XCTAssertLessThan(start.width, final.width)
        XCTAssertLessThan(start.height, final.height)

        XCTAssertEqual(IslandMotion.menuStartFrame(final: final, reduceMotion: true), final)
        XCTAssertEqual(IslandMotion.menuDuration(reduceMotion: true), 0.01)
        XCTAssertGreaterThan(IslandMotion.menuDuration(reduceMotion: false), 0.2)
    }

    func testCompactWingCannotShrinkBelowInitialAllowanceDuringSettling() {
        XCTAssertEqual(CompactWingSettling.width(measured: nil, fallback: 84, inGrace: true), 84)
        XCTAssertEqual(CompactWingSettling.width(measured: 44, fallback: 84, inGrace: true), 84)
        XCTAssertEqual(CompactWingSettling.width(measured: 96, fallback: 84, inGrace: true), 96,
                       "genuinely wider content may grow immediately")
        XCTAssertEqual(CompactWingSettling.width(measured: 44, fallback: 84, inGrace: false), 44,
                       "after settling the pill may hug smaller content")
    }

    func testPanelFrameUpdatesDoNotForceSynchronousDisplay() {
        XCTAssertFalse(NotchFrameDisplay.synchronously)
    }
}
