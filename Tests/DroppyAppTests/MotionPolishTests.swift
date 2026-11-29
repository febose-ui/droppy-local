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

    func testMenuMorphStartsSmallAndHonoursReduceMotion() {
        XCTAssertLessThan(IslandMotion.menuStartScale(reduceMotion: false), 1)
        XCTAssertEqual(IslandMotion.menuStartScale(reduceMotion: true), 1)
        XCTAssertEqual(IslandMotion.menuStartOpacity(reduceMotion: false), 0)
        XCTAssertEqual(IslandMotion.menuStartOpacity(reduceMotion: true), 1,
                       "Reduce Motion must not replace the removed resize with a fade")
        XCTAssertEqual(IslandMotion.menuDuration(reduceMotion: true), 0.01)
        XCTAssertGreaterThan(IslandMotion.menuDuration(reduceMotion: false), 0.2)
    }

    /// The menu popup must keep the notch-panel rule's spirit: the transparent
    /// window is final-sized before display and SwiftUI performs the morph. An
    /// animated `NSWindow` resize forces the whole menu through layout on every
    /// presentation frame, which is exactly the cost this polish pass removes.
    func testMenuPresentationDoesNotAnimateTheWindowFrame() throws {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var appSource = ""
        var popupSource = ""
        for _ in 0..<6 {
            let appCandidate = directory.appendingPathComponent("Sources/DroppyApp/AppDelegate.swift")
            let popupCandidate = directory.appendingPathComponent("Sources/DroppyApp/Views/MenuBarPopupView.swift")
            if FileManager.default.fileExists(atPath: appCandidate.path),
               FileManager.default.fileExists(atPath: popupCandidate.path) {
                appSource = try String(contentsOf: appCandidate, encoding: .utf8)
                popupSource = try String(contentsOf: popupCandidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(appSource.isEmpty, "AppDelegate source not found above \(#filePath)")
        XCTAssertFalse(popupSource.isEmpty, "menu popup source not found above \(#filePath)")
        guard let showStart = appSource.range(of: "    private func showMenu() {"),
              let showEnd = appSource.range(of: "    private func hideMenu()", range: showStart.upperBound..<appSource.endIndex) else {
            XCTFail("showMenu implementation not found")
            return
        }
        let showMenu = appSource[showStart.lowerBound..<showEnd.lowerBound]
        XCTAssertTrue(showMenu.contains("setFrame(finalFrame, display: false)"),
                      "the menu window must be final-sized without forcing synchronous display")
        XCTAssertFalse(showMenu.contains("animator().setFrame"),
                       "presentation must not resize the menu window frame")
        XCTAssertTrue(popupSource.contains(".scaleEffect(presented ? 1 : IslandMotion.menuStartScale"),
                      "the visible morph is a compositor scale inside the final-sized window")
        XCTAssertTrue(popupSource.contains(".opacity(presented ? 1 : IslandMotion.menuStartOpacity"),
                      "the visible morph keeps its fade inside SwiftUI")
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
