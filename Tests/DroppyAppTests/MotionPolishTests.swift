import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DroppyApp


private func concatenatedSwiftSources(root: URL, directory relativeDirectory: String, baseName: String) throws -> String {
    let directory = root.appendingPathComponent(relativeDirectory, isDirectory: true)
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .filter { $0 == "\(baseName).swift" || ($0.hasPrefix("\(baseName)+") && $0.hasSuffix(".swift")) }
        .sorted { ($0 == "AppDelegate.swift" ? "0" : "1\($0)") < ($1 == "AppDelegate.swift" ? "0" : "1\($1)") }
    return try names.map { try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
}

final class MotionPolishTests: XCTestCase {
    func testSharedMotionTokensDisableAnimationUnderReduceMotion() {
        XCTAssertNil(DroppyUI.Motion.adaptive(DroppyUI.Motion.quick, reduceMotion: true))
        XCTAssertNil(DroppyUI.Motion.adaptive(DroppyUI.Motion.rowReorder, reduceMotion: true))
        XCTAssertNil(DroppyUI.Motion.adaptive(DroppyUI.Motion.fade, reduceMotion: true))
        XCTAssertNotNil(DroppyUI.Motion.adaptive(DroppyUI.Motion.quick, reduceMotion: false))
        XCTAssertNotNil(DroppyUI.Motion.adaptive(DroppyUI.Motion.rowReorder, reduceMotion: false))
        XCTAssertNotNil(DroppyUI.Motion.adaptive(DroppyUI.Motion.fade, reduceMotion: false))
    }

    func testListMotionDisablesAnimationUnderReduceMotion() {
        XCTAssertNil(ListMotion.animation(reduceMotion: true))
        XCTAssertNil(ListMotion.animation(ListMotion.quick, reduceMotion: true))
        XCTAssertNotNil(ListMotion.animation(reduceMotion: false))
        XCTAssertNotNil(ListMotion.animation(ListMotion.quick, reduceMotion: false))
    }

    func testCoreIslandPagesRouteDirectMotionThroughReduceMotion() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for relative in [
            "Sources/DroppyApp/Views/IslandNotesView.swift",
            "Sources/DroppyApp/Views/NoteRow.swift",
            "Sources/DroppyApp/Views/IslandHomeworkView.swift",
            "Sources/DroppyApp/Views/IslandClipboardView.swift",
            "Sources/DroppyApp/Views/ClipArtwork.swift",
            "Sources/DroppyApp/Views/IslandCompactPill.swift",
        ] {
            let source: String
            if relative.hasPrefix("Sources/DroppyApp/Views/") {
                let baseName = URL(fileURLWithPath: relative).deletingPathExtension().lastPathComponent
                source = try concatenatedSwiftSources(root: root, directory: "Sources/DroppyApp/Views", baseName: baseName)
            } else {
                source = try String(contentsOf: root.appendingPathComponent(relative))
            }
            XCTAssertFalse(source.contains("withAnimation(."), "\(relative) has direct withAnimation motion")
            let directImplicit = source.split(separator: "\n").contains { line in
                line.contains(".animation(") && !line.contains("ListMotion.animation(")
            }
            XCTAssertFalse(directImplicit, "\(relative) has direct implicit animation motion")
        }
    }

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

    func testMenuDismissalIsPromptButNotAHardCut() {
        XCTAssertLessThan(IslandMotion.menuDismissalDuration(reduceMotion: false),
                          IslandMotion.menuDuration(reduceMotion: false),
                          "leaving should be quicker than arriving")
        XCTAssertGreaterThan(IslandMotion.menuDismissalDuration(reduceMotion: false), 0.1,
                             "a normal dismissal remains visible long enough to read as a fade/scale")
        XCTAssertEqual(IslandMotion.menuDismissalDuration(reduceMotion: true), 0.01)
        XCTAssertEqual(IslandMotion.menuDismissalUnmountDelay(reduceMotion: true), 0.01)
        XCTAssertEqual(IslandMotion.menuDismissalUnmountDelay(reduceMotion: false)
                       - IslandMotion.menuDismissalDuration(reduceMotion: false),
                       1.0 / 60.0, accuracy: 0.0001,
                       "the window must outlive the final compositor frame rather than clipping the exit")
        XCTAssertLessThan(IslandMotion.menuHiddenYOffset(reduceMotion: false), 0,
                          "the hidden menu starts slightly toward the menu bar so the morph has direction")
        XCTAssertEqual(IslandMotion.menuHiddenYOffset(reduceMotion: true), 0)
        let presentation = CommandCenterPresentation()
        XCTAssertFalse(presentation.presented)
        XCTAssertFalse(presentation.isDismissing)
    }

    @MainActor
    func testEscapeInCommandCenterRequestsAnimatedDismissal() {
        let panel = CommandCenterMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        var escapes = 0
        panel.onEscape = { escapes += 1 }
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: UInt16(kVK_Escape)
        )
        XCTAssertNotNil(event)
        if let event { panel.keyDown(with: event) }
        XCTAssertEqual(escapes, 1)
        XCTAssertTrue(CommandCenterMenuPanel.shouldHandleEscape(keyCode: kVK_Escape, modifierFlags: [.shift]),
                      "shift does not change Escape's meaning")
        XCTAssertFalse(CommandCenterMenuPanel.shouldHandleEscape(keyCode: kVK_Escape, modifierFlags: [.command]),
                       "command equivalents must keep reaching their menu items")
        XCTAssertFalse(CommandCenterMenuPanel.shouldHandleEscape(keyCode: kVK_Return, modifierFlags: []))
    }

    func testRepeatedMenuDismissalStillSchedulesTheFinalClose() {
        XCTAssertEqual(MenuDismissalPlan.make(isVisible: true, isDismissing: false),
                       MenuDismissalPlan(beginsMorph: true, schedulesCompletion: true))
        XCTAssertEqual(MenuDismissalPlan.make(isVisible: true, isDismissing: true),
                       MenuDismissalPlan(beginsMorph: false, schedulesCompletion: true),
                       "a second dismiss during the exit morph must replace the pending close, not invalidate it")
        XCTAssertEqual(MenuDismissalPlan.make(isVisible: false, isDismissing: false),
                       MenuDismissalPlan(beginsMorph: false, schedulesCompletion: false))
    }

    func testMenuContentResizePreservesTheMenuBarAnchorAndScreenLimit() {
        let frame = NSRect(x: 100, y: 200, width: 360, height: 400)
        XCTAssertEqual(MenuContentResize.overhead(windowHeight: 400, boardHeight: 138), 262)
        XCTAssertEqual(MenuContentResize.targetHeight(overhead: 262, boardHeight: 210), 472)
        let resized = MenuContentResize.framePreservingTop(currentFrame: frame, targetHeight: 472, minimumY: 10)
        XCTAssertEqual(resized.maxY, frame.maxY, accuracy: 0.0001,
                       "the top edge stays attached under the menu bar while height changes")
        XCTAssertEqual(resized.minY, frame.maxY - 472, accuracy: 0.0001)
        XCTAssertEqual(resized.width, frame.width)
        let clamped = MenuContentResize.framePreservingTop(currentFrame: frame, targetHeight: 900, minimumY: 20)
        XCTAssertEqual(clamped.minY, 20, accuracy: 0.0001,
                       "a tall board never grows through the bottom of the visible screen")
    }

    func testMenuContentResizeWaitsOnlyWhenShrinkingPastTheContentMorph() {
        XCTAssertEqual(MenuContentResize.resizeDelay(targetHeight: 470, currentHeight: 400, reduceMotion: false), 0,
                       "growing can reserve transparent space immediately")
        XCTAssertEqual(MenuContentResize.resizeDelay(targetHeight: 400, currentHeight: 400, reduceMotion: false), 0)
        XCTAssertEqual(MenuContentResize.resizeDelay(targetHeight: 328, currentHeight: 400, reduceMotion: false),
                       CommandCenterMetrics.layoutAnimationDuration + (1.0 / 60.0), accuracy: 0.0001,
                       "shrinking waits for the content morph plus one compositor frame so nothing clips")
        XCTAssertEqual(MenuContentResize.resizeDelay(targetHeight: 328, currentHeight: 400, reduceMotion: true), 0)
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
                appSource = try concatenatedSwiftSources(root: directory, directory: "Sources/DroppyApp", baseName: "AppDelegate")
                popupSource = try String(contentsOf: popupCandidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(appSource.isEmpty, "AppDelegate source not found above \(#filePath)")
        XCTAssertFalse(popupSource.isEmpty, "menu popup source not found above \(#filePath)")
        guard let showStart = appSource.range(of: "    func showMenu("),
              let showEnd = appSource.range(of: "    func hideMenu()", range: showStart.upperBound..<appSource.endIndex) else {
            XCTFail("showMenu implementation not found")
            return
        }
        let showMenu = appSource[showStart.lowerBound..<showEnd.lowerBound]
        XCTAssertTrue(showMenu.contains("setFrame(finalFrame, display: false)"),
                      "the menu window must be final-sized without forcing synchronous display")
        XCTAssertFalse(showMenu.contains("animator().setFrame"),
                       "presentation must not resize the menu window frame")
        XCTAssertTrue(popupSource.contains(".scaleEffect(presentation.presented ? 1 : IslandMotion.menuStartScale"),
                      "the visible morph is a compositor scale inside the final-sized window")
        XCTAssertTrue(popupSource.contains(".opacity(presentation.presented ? 1 : IslandMotion.menuStartOpacity"),
                      "the visible morph keeps its fade inside SwiftUI")
        XCTAssertTrue(popupSource.contains(".offset(y: presentation.presented ? 0 : IslandMotion.menuHiddenYOffset"),
                      "the directional drift stays in the compositor rather than moving the window")
        XCTAssertTrue(popupSource.contains(".frame(maxHeight: .infinity, alignment: .top)"),
                      "during a height morph the visual card stays attached to the menu bar rather than floating in transparent slack")
        XCTAssertTrue(popupSource.contains("CommandCenterBoard(store: store, onBoardHeightChange:"),
                      "the board reports page/layout height changes to the panel owner")
        XCTAssertTrue(appSource.contains("menuBoardHeightChanged"),
                      "the panel owner follows board height changes after presentation")
        XCTAssertTrue(appSource.contains("MenuContentResize.framePreservingTop"),
                      "post-presentation resizing preserves the menu-bar anchor instead of animating the frame")
        XCTAssertTrue(appSource.contains("IslandMotion.menuDismissalAnimation"),
                      "dismissal animates the same compositor morph instead of cutting away")
        XCTAssertTrue(appSource.contains("IslandMotion.menuDismissalUnmountDelay"),
                      "unmounting waits one extra frame so the compositor is not clipped at the end")
        XCTAssertTrue(appSource.contains("DispatchQueue.main.asyncAfter(deadline: .now() + duration)"),
                      "the panel unmounts only after the dismissal morph has time to play")
    }

    @MainActor
    func testMenuOutsideClickKeepsMenuClicksButDismissesOtherLocalWindows() {
        let menu = NSObject()
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        XCTAssertFalse(MenuOutsideClick.shouldHide(eventWindow: menu, menuWindow: menu),
                       "a click inside Command Center must not dismiss it before the button receives it")
        XCTAssertTrue(MenuOutsideClick.shouldHide(eventWindow: settings, menuWindow: menu),
                      "a click in Settings is outside the menu")
        XCTAssertFalse(MenuOutsideClick.shouldHide(eventWindow: NSObject(), menuWindow: menu),
                       "an unknown auxiliary window, such as a SwiftUI menu popup, must not close the board")
        XCTAssertFalse(MenuOutsideClick.shouldHide(eventWindow: nil, menuWindow: menu),
                      "a local mouse-down without a window is not enough to prove an outside click")
    }

    @MainActor
    func testOptionalPanelLifecycleBuildsEachPanelOnceAtFirstUse() {
        final class FakeFloatingPanel {}
        final class FakeMenuPanel { var isVisible = false }

        var floatingBuilds = 0
        var menuBuilds = 0
        let lifecycle = OptionalPanelLifecycle(
            makeFloatingPanel: {
                floatingBuilds += 1
                return FakeFloatingPanel()
            },
            makeMenuPanel: {
                menuBuilds += 1
                return FakeMenuPanel()
            },
            isMenuVisible: { (panel: FakeMenuPanel) in panel.isVisible }
        )

        XCTAssertEqual(floatingBuilds, 0, "launch does not build the floating player")
        XCTAssertEqual(menuBuilds, 0, "launch does not build Command Center")

        var hideCount = 0
        lifecycle.hideMenuIfPresent { _ in hideCount += 1 }
        XCTAssertEqual(hideCount, 0)
        XCTAssertEqual(menuBuilds, 0, "hiding an absent menu must not build it")

        let player = lifecycle.floatingPanelForUse()
        XCTAssertEqual(floatingBuilds, 1)
        XCTAssertEqual(menuBuilds, 0)
        XCTAssertTrue(player === lifecycle.floatingPanelForUse())
        XCTAssertEqual(floatingBuilds, 1, "repeated player opens reuse the first panel")

        guard case .show(let menu) = lifecycle.menuRequest() else {
            XCTFail("first status click must request Command Center")
            return
        }
        XCTAssertEqual(menuBuilds, 1)
        XCTAssertEqual(floatingBuilds, 1)

        menu.isVisible = true
        guard case .hide(let hidden) = lifecycle.menuRequest() else {
            XCTFail("a second status click while visible must toggle Command Center closed")
            return
        }
        XCTAssertTrue(hidden === menu)

        menu.isVisible = false
        guard case .show(let reopened) = lifecycle.menuRequest() else {
            XCTFail("a hidden menu must open again")
            return
        }
        XCTAssertTrue(reopened === menu)
        XCTAssertEqual(menuBuilds, 1, "repeated menu opens reuse the first panel")

        lifecycle.hideMenuIfPresent { panel in
            XCTAssertTrue(panel === menu)
            hideCount += 1
        }
        XCTAssertEqual(hideCount, 1)
        XCTAssertEqual(menuBuilds, 1)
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
        let source = try ["NotchPanel.swift", "NotchPanel+Interaction.swift", "NotchPanel+Geometry.swift"]
            .map { try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Windows/\($0)")) }
            .joined(separator: "\n")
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
        let source = try concatenatedSwiftSources(root: root, directory: "Sources/DroppyApp/Design", baseName: "DroppyDesign")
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
        let source = try concatenatedSwiftSources(root: root, directory: "Sources/DroppyApp", baseName: "AppDelegate")
        guard let finishStart = source.range(of: "    func applicationDidFinishLaunching"),
              let setupCall = source.range(of: "setupPanels()", range: finishStart.upperBound..<source.endIndex) else {
            XCTFail("applicationDidFinishLaunching implementation not found")
            return
        }
        let launch = source[finishStart.lowerBound..<setupCall.upperBound]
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

    func testOptionalPanelsStayOutOfStartupPanelConstruction() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try concatenatedSwiftSources(root: root, directory: "Sources/DroppyApp", baseName: "AppDelegate")
        guard let setupStart = source.range(of: "    func setupPanels() {"),
              let setupEnd = source.range(of: "    static func makeCommandCenterMenuPanel", range: setupStart.upperBound..<source.endIndex) else {
            XCTFail("setupPanels implementation not found")
            return
        }
        let setup = source[setupStart.lowerBound..<setupEnd.lowerBound]
        XCTAssertTrue(setup.contains("setupNotchPanels()"),
                      "notch panels remain part of launch")
        XCTAssertFalse(setup.contains("FloatingPlayerPanel("),
                       "the floating player must wait for its shortcut")
        XCTAssertFalse(setup.contains("CommandCenterMenuPanel("),
                       "Command Center must wait for the status item")
        XCTAssertFalse(setup.contains("optionalPanels."),
                       "startup must not touch even the lazy optional-panel lifecycle")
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
