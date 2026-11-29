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

    func testCompactWingUsesLaunchFloorWithoutFollowingStaleFallbackGrowth() {
        XCTAssertEqual(CompactWingSettling.width(measured: nil, fallback: 84, launchFloor: 84, inGrace: true), 84)
        XCTAssertEqual(CompactWingSettling.width(measured: 44, fallback: 84, launchFloor: 84, inGrace: true), 84,
                       "a half-populated first measurement must not shrink below the launch floor")
        XCTAssertEqual(CompactWingSettling.width(measured: 44, fallback: 160, launchFloor: 84, inGrace: true), 84,
                       "a stale service-state fallback must not expand the pill beyond its measured content")
        XCTAssertEqual(CompactWingSettling.width(measured: 96, fallback: 160, launchFloor: 84, inGrace: true), 96,
                       "genuinely wider measured content may grow immediately")
        XCTAssertEqual(CompactWingSettling.width(measured: 44, fallback: 160, launchFloor: 84, inGrace: false), 44,
                       "after settling the pill hugs its measured content")
    }

    func testPanelFrameUpdatesDoNotForceSynchronousDisplay() {
        XCTAssertFalse(NotchFrameDisplay.synchronously)
    }

    func testStillFrameUpdatesBypassAnimationUnlessCancellingACompactAnimation() {
        XCTAssertEqual(NotchFrameAnimationPolicy.path(animated: true, isCompact: true, compactAnimationActive: false), .animateCompact)
        XCTAssertEqual(NotchFrameAnimationPolicy.path(animated: true, isCompact: true, compactAnimationActive: false, suppressForLaunchSettling: true), .direct,
                     "first launch measurement settling must not pay the animated window-frame path")
        XCTAssertEqual(NotchFrameAnimationPolicy.path(animated: true, isCompact: false, compactAnimationActive: false), .direct)
        XCTAssertEqual(NotchFrameAnimationPolicy.path(animated: false, isCompact: true, compactAnimationActive: false), .direct)
        XCTAssertEqual(NotchFrameAnimationPolicy.path(animated: false, isCompact: false, compactAnimationActive: true), .cancelCompactAnimation)
    }

    func testGeometryUpdateRunsWhenTargetDiffersAndSkipsOnlyAMatchingFrame() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Windows/NotchPanel.swift"))
        XCTAssertTrue(source.contains("guard Self.frameNeedsUpdate(frame, targetFrame) else { return }"),
                      "a different target frame must reach setFrame; inverting this guard leaves the island stuck closed")
        XCTAssertFalse(source.contains("guard !Self.frameNeedsUpdate(frame, targetFrame)"))
    }

    func testInitialCompactFrameIsFinalSizedBeforeTheWindowExists() {
        let base = NSRect(x: 100, y: 900, width: 200, height: 32)
        let frame = NotchPanel.compactFrame(baseFrame: base, wing: 40, isolated: false)
        XCTAssertEqual(frame, NSRect(x: 60, y: 900, width: 280, height: 32))

        let target = NSRect(x: 561.5, y: 900, width: 347, height: 32)
        let realizedWidened = NSRect(x: 561, y: 900, width: 348, height: 32)
        XCTAssertFalse(NotchPanel.frameNeedsUpdate(realizedWidened, target),
                       "AppKit realizes x=561.5 width=347 as x=561 width=348; chasing that coverage causes the first resize")
        XCTAssertTrue(NotchPanel.frameNeedsUpdate(NSRect(x: 560, y: 900, width: 347, height: 32), target))
        XCTAssertTrue(NotchPanel.frameNeedsUpdate(NSRect(x: 561.5, y: 900, width: 349, height: 32), target),
                      "real width changes must still reach the window")

        let isolated = NotchPanel.compactFrame(baseFrame: base, wing: 40, isolated: true)
        XCTAssertEqual(isolated.origin, NSPoint(x: -10000, y: -10000))
        XCTAssertEqual(isolated.size, frame.size)
    }

    func testFontGlyphPrewarmStaysOnABackgroundThread() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Design/DroppyDesign.swift"))
        XCTAssertTrue(source.contains("DispatchQueue.global(qos: .userInitiated).async"),
                      "font metadata warm-up must not join the first launch run-loop turn")
        XCTAssertTrue(source.contains("CTLineDraw"),
                      "registration alone does not warm the glyph-drawing metadata path")
        DroppyFonts.prewarmRendering()
    }

    func testMenuAndStatusItemConstructionIsDeferredPastFirstFrame() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/AppDelegate.swift"))
        guard let finishStart = source.range(of: "    func applicationDidFinishLaunching"),
              let finishEnd = source.range(of: "    private func scheduleDeferredMenuAndStatusItem", range: finishStart.upperBound..<source.endIndex) else {
            XCTFail("applicationDidFinishLaunching implementation not found")
            return
        }
        let launch = source[finishStart.lowerBound..<finishEnd.lowerBound]
        XCTAssertLessThan(launch.range(of: "scheduleDeferredMenuAndStatusItem()")!.lowerBound,
                          launch.range(of: "setupPanels()")!.lowerBound,
                          "the deferral must be armed before the island paints, so its timer lands after the first frame")
        XCTAssertFalse(launch.contains("setupMainMenu()"),
                       "menu construction must not join the first startup turn")
        XCTAssertFalse(launch.contains("setupStatusItem()"),
                       "status-item insertion must not join the first startup turn")
        XCTAssertLessThan(AppDelegate.deferredMenuAndStatusDelay, 0.1)
        XCTAssertGreaterThan(AppDelegate.deferredMenuAndStatusDelay, 0)
    }

    func testFloatingPlayerAndBasketDoNotAnimateWindowFrames() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let player = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Windows/FloatingPlayerPanel.swift"))
        let basket = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Views/Basket/BasketWindow.swift"))
        XCTAssertFalse(player.contains("animator().setFrame"))
        XCTAssertFalse(basket.contains("animator().setFrame"))
        XCTAssertFalse(player.contains("display: true"),
                       "final-sized player frame updates must not force synchronous display")
        XCTAssertFalse(basket.contains("display: true"),
                       "final-sized Basket frame updates must not force synchronous display")
        XCTAssertTrue(basket.contains("presentationScale"))
    }
}
