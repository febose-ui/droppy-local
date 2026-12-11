import AppKit
import Foundation
import XCTest
@testable import DroppyApp

/// Pure checks for the Command Center board. No service is started and no
/// panel is built here: the layout rules, persistence and honest capability
/// labels are all value-level seams. The lead does the live tile check.
@MainActor
final class CommandCenterTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    // MARK: Defaults and validation

    func testDefaultConfigurationIsValid() {
        let config = CommandCenterConfiguration.default
        XCTAssertTrue(config.isValid())
        XCTAssertEqual(config.layout, .grid)
        XCTAssertEqual(config.pageOrder, CommandCenterPage.allCases)
        XCTAssertEqual(Set(config.tiles.map(\.tile)), Set(CommandTileID.allCases))
        for tile in CommandTileID.allCases {
            XCTAssertEqual(config.page(for: tile), tile.defaultPage, "\(tile.rawValue) starts on its default page")
        }
    }

    func testValidationRejectsDuplicatePagesAndTiles() {
        var bad = CommandCenterConfiguration.default
        bad.pageOrder = [.playback, .playback, .system]
        XCTAssertFalse(bad.isValid(), "a duplicated page is invalid")

        bad = CommandCenterConfiguration.default
        bad.tiles.append(CommandCenterPlacement(.timers, page: .tools))
        XCTAssertFalse(bad.isValid(), "a duplicated tile is invalid")

        bad = CommandCenterConfiguration.default
        bad.pageOrder = []
        XCTAssertFalse(bad.isValid(), "an empty page order is invalid")
    }

    // MARK: Pure transformations

    func testMoveAddRemoveArePure() {
        let base = CommandCenterConfiguration.default
        XCTAssertEqual(base.page(for: .playback), .playback)

        let moved = base.moving(.playback, to: .tools)
        XCTAssertEqual(moved.page(for: .playback), .tools)
        XCTAssertEqual(base.page(for: .playback), .playback, "moving returns a new board")

        let removed = moved.removing(.playback)
        XCTAssertNil(removed.page(for: .playback))
        XCTAssertEqual(moved.page(for: .playback), .tools, "removing returns a new board")

        let added = removed.adding(.playback, to: .system)
        XCTAssertEqual(added.page(for: .playback), .system)
        XCTAssertNil(removed.page(for: .playback), "adding returns a new board")
        XCTAssertEqual(added.tiles(on: .system).contains(.playback), true)

        // Adding an existing tile or moving to a hidden page is a no-op.
        XCTAssertEqual(added.adding(.playback, to: .tools), added)
        let hidden = CommandCenterConfiguration(
            layout: .list, pageOrder: [.playback, .system],
            tiles: base.tiles.filter { $0.page != .tools }
        )
        XCTAssertEqual(hidden.adding(.timers, to: .tools), hidden)
        XCTAssertEqual(hidden.moving(.playback, to: .tools), hidden,
                       "moving onto a hidden page is a no-op too")
    }

    func testMovingPageOnlySwapsNeighbours() {
        let base = CommandCenterConfiguration.default
        XCTAssertEqual(base.movingPage(.system, by: -1).pageOrder, [.system, .playback, .tools])
        XCTAssertEqual(base.movingPage(.system, by: 1).pageOrder, [.playback, .tools, .system])
        XCTAssertEqual(base.movingPage(.playback, by: -1), base, "the first page cannot move left")
        XCTAssertEqual(base.movingPage(.tools, by: 1), base, "the last page cannot move right")
        XCTAssertEqual(base.movingPage(.system, by: 0), base)
    }

    func testPageCappingDedupesAndKeepsEveryTile() {
        var board = CommandCenterConfiguration.default
        board.pageOrder = [.playback, .system, .playback, .tools, .system]
        XCTAssertFalse(board.isValid())

        let capped = board.capped()
        XCTAssertEqual(capped.pageOrder, [.playback, .system, .tools])
        XCTAssertTrue(capped.isValid())
        XCTAssertLessThanOrEqual(capped.pageOrder.count, CommandCenterConfiguration.maxPages)
        XCTAssertEqual(Set(capped.tiles.map(\.tile)), Set(CommandTileID.allCases), "no tile is dropped by capping")
    }

    func testCappingRehomesTilesFromRemovedPages() {
        var board = CommandCenterConfiguration.default
        board.pageOrder = [.playback, .system]
        XCTAssertFalse(board.isValid(), "tiles still parked on Tools make this invalid")

        let capped = board.capped()
        XCTAssertTrue(capped.isValid())
        XCTAssertEqual(capped.page(for: .timers), .playback, "orphaned tiles land on the first page")
        XCTAssertEqual(capped.page(for: .screenshot), .playback)
    }

    func testValidationRepairsCorruptedBoards() {
        var corrupt = CommandCenterConfiguration.default
        corrupt.tiles = []
        corrupt.pageOrder = [.tools]

        let repaired = corrupt.validated()
        XCTAssertTrue(repaired.isValid())
        XCTAssertEqual(repaired.pageOrder, [.tools])
        XCTAssertTrue(repaired.tiles.isEmpty, "a deliberately emptied board stays empty")

        let emptyOrder = CommandCenterConfiguration(layout: .focus, pageOrder: [], tiles: [])
        let restored = emptyOrder.validated()
        XCTAssertTrue(restored.isValid())
        XCTAssertEqual(restored.pageOrder, CommandCenterPage.allCases)
    }

    // MARK: Persistence

    func testPersistenceRoundTripInTestDomain() {
        let (_, defaults) = TestDefaults.make("CommandCenterTests.roundTrip")
        var board = CommandCenterConfiguration.default
        board.layout = .focus
        board = board.moving(.timers, to: .system)
        board = board.movingPage(.tools, by: -1)
        board.save(to: defaults)

        let loaded = CommandCenterConfiguration.load(from: defaults)
        XCTAssertEqual(loaded, board)
        XCTAssertEqual(loaded.layout, .focus)
        XCTAssertEqual(loaded.page(for: .timers), .system)
        XCTAssertEqual(loaded.pageOrder, board.pageOrder)
    }

    func testEmptyDomainLoadsDefaultBoard() {
        let (_, defaults) = TestDefaults.make("CommandCenterTests.empty")
        XCTAssertEqual(CommandCenterConfiguration.load(from: defaults), .default)
    }

    func testSavedKeyIsRawAndStable() {
        XCTAssertEqual(CommandCenterStorageKey.board, "commandCenter.layout.v1")
        let (_, defaults) = TestDefaults.make("CommandCenterTests.key")
        CommandCenterConfiguration.default.save(to: defaults)
        XCTAssertNotNil(defaults.data(forKey: "commandCenter.layout.v1"))
    }

    // MARK: Honest capability labels

    func testEveryTileHasAnHonestCapability() {
        XCTAssertEqual(CommandTileID.allCases.count, 8)
        var seenInteractive = 0
        for tile in CommandTileID.allCases {
            let capability = tile.capability
            XCTAssertFalse(capability.label.isEmpty, "\(tile.rawValue) needs a visible capability label")
            XCTAssertFalse(tile.name.isEmpty)
            XCTAssertFalse(tile.symbol.isEmpty)
            if capability.isInteractive { seenInteractive += 1 }
        }
        XCTAssertGreaterThan(seenInteractive, 0, "some tiles must really work")
    }

    func testUnsupportedTilesAreLabelledNotSwitched() {
        let brightness = CommandTileID.brightness.capability
        XCTAssertEqual(brightness.status, .readOnly)
        XCTAssertFalse(brightness.isInteractive)

        let connectivity = CommandTileID.connectivity.capability
        XCTAssertEqual(connectivity.status, .partial)
        XCTAssertFalse(connectivity.isInteractive)

        // Tiles that claim to be live really do offer an interaction. Timers
        // joined this list in pass 2 when the Timer droplet shipped.
        for tile in [CommandTileID.playback, .stayAwake, .output, .screenshot, .launcher, .timers] {
            XCTAssertEqual(tile.capability.status, .live)
            XCTAssertTrue(tile.capability.isInteractive, "\(tile.rawValue) must be actionable")
        }
    }

    /// Regression: the Command Center Timers tile used to claim "no timer
    /// service in this build" and drew no control, even though pass 2 shipped
    /// `TimerDropletService` with a live countdown on the closed pill. Referencing
    /// the real service here makes the tile's live claim compile-time checked.
    func testTimersTileReflectsTheRealDropletService() {
        let timers = CommandTileID.timers.capability
        XCTAssertEqual(timers.status, .live)
        XCTAssertTrue(timers.isInteractive)
        XCTAssertFalse(timers.label.localizedCaseInsensitiveContains("coming later"))
        XCTAssertFalse(timers.label.localizedCaseInsensitiveContains("no timer service"))

        // The backing service really exists and publishes a live countdown and
        // a start/pause control, so the tile is not a dead switch. Use a
        // throwaway domain so no real preference is read and no real timer runs.
        let (_, defaults) = TestDefaults.make("CommandCenterTests.timerTile")
        let service = TimerDropletService(defaults: defaults)
        XCTAssertFalse(service.countdownText.isEmpty)
        XCTAssertFalse(service.phase.label.isEmpty)
        service.toggle() // no-op while the droplet is disabled in this domain
        XCTAssertFalse(service.isRunning)
    }

    func testLayoutAndPageMetadataAreComplete() {
        XCTAssertEqual(CommandCenterLayout.allCases.count, 3)
        XCTAssertEqual(Set(CommandCenterLayout.allCases.map(\.id)).count, 3)
        for layout in CommandCenterLayout.allCases {
            XCTAssertFalse(layout.name.isEmpty)
            XCTAssertFalse(layout.symbol.isEmpty)
            XCTAssertGreaterThanOrEqual(layout.columns, 1)
        }
        XCTAssertEqual(CommandCenterLayout.grid.columns, 2)
        XCTAssertEqual(CommandCenterLayout.list.columns, 1)

        XCTAssertEqual(CommandCenterPage.allCases.map(\.id), ["playback", "system", "tools"])
        for page in CommandCenterPage.allCases {
            XCTAssertFalse(page.name.isEmpty)
            XCTAssertFalse(page.symbol.isEmpty)
        }
    }

    func testBrightnessStateCachesEventValuesForTheTile() {
        let state = BrightnessState()
        XCTAssertNil(state.level)
        state.noteLevel(0.42)
        XCTAssertEqual(state.level, Float(0.42))
    }

    func testLaunchNotificationNameIsStable() {
        XCTAssertEqual(Notification.Name.droppyCommandCenterLaunch.rawValue, "droppy.commandCenter.launch")
    }

    func testTileAreaHugsShortPagesAndCapsFullPages() {
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 0, layout: .grid), 132)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 1, layout: .grid), 74)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 2, layout: .grid), 74)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 3, layout: .grid), 154)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 1, layout: .list), 76)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 2, layout: .list), 158)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 3, layout: .list), 240)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 8, layout: .focus), 74)
        // System/Tools pages are taller: two 100pt rows (plus the 8pt gap) fit
        // inside the 220 cap, and their three-row list fits under the 244 cap.
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 3, layout: .grid, page: .system), 210)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 3, layout: .grid, page: .tools), 210)
        XCTAssertEqual(CommandCenterMetrics.tileAreaHeight(tileCount: 3, layout: .list, page: .system), 240)
    }

    func testPinnedChromeInsetPreservesTheVisibleTileArea() {
        for layout in CommandCenterLayout.allCases {
            for count in [0, 1, 2, 3, 8] {
                XCTAssertEqual(
                    CommandCenterMetrics.boardHeight(tileCount: count, layout: layout)
                        - CommandCenterMetrics.pinnedChromeInset,
                    CommandCenterMetrics.tileAreaHeight(tileCount: count, layout: layout),
                    "the glass header is overlay content padding, never extra tile clipping"
                )
            }
        }
        XCTAssertEqual(CommandCenterMetrics.pinnedChromeInset, 64)
        XCTAssertEqual(
            CommandCenterMetrics.pinnedChromeTopPadding
                + CommandCenterMetrics.pinnedChromeBottomPadding
                + (CommandCenterMetrics.pinnedChromeRowHeight * 2)
                + CommandCenterMetrics.pinnedChromeRowSpacing,
            CommandCenterMetrics.pinnedChromeInset,
            "the fixed chrome rows and padding must exactly fill the scroll inset"
        )
    }

    func testCommandCenterMetricsAndTileAreaScaleAtXLargeDynamicType() {
        let scale = DroppyUI.typeScale(for: .accessibility3)
        XCTAssertGreaterThan(scale, 1.0)
        XCTAssertGreaterThan(
            CommandCenterMetrics.boardHeight(tileCount: 4, layout: .grid, scale: scale),
            CommandCenterMetrics.boardHeight(tileCount: 4, layout: .grid, scale: 1.0)
        )
        XCTAssertGreaterThan(
            CommandCenterMetrics.pinnedChromeRowHeight(scale: scale),
            CommandCenterMetrics.pinnedChromeRowHeight(scale: 1.0)
        )
    }

    func testScrollingTilesUseNarrowServiceSubscriptions() throws {
        let tilesSource = try commandCenterTileSource()
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var boardSource = ""
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("Sources/DroppyApp/Views/CommandCenter/CommandCenterBoard.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                boardSource = try String(contentsOf: candidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(tilesSource.isEmpty, "command tile source not found above \(#filePath)")
        XCTAssertFalse(boardSource.isEmpty, "command board source not found above \(#filePath)")

        XCTAssertFalse(tilesSource.contains("@ObservedObject private var player = NowPlayingService.shared"))
        XCTAssertFalse(tilesSource.contains("@ObservedObject private var stats = SystemStatsService.shared"))
        XCTAssertFalse(tilesSource.contains("@ObservedObject private var monitor = ScreenshotMonitorService.shared"))
        XCTAssertFalse(tilesSource.contains("@ObservedObject private var service = TimerDropletService.shared"))
        XCTAssertTrue(tilesSource.contains("$trackName.removeDuplicates"))
        XCTAssertTrue(tilesSource.contains("$networkName.removeDuplicates"))
        XCTAssertTrue(tilesSource.contains("$remaining"))

        XCTAssertTrue(
            boardSource.contains("canopyHitShield"),
            "dissolved tiles parked under the canopy must not be clickable through the chrome's dead zones"
        )
        for leaked in ["perfScroll", "PerfScroller", "DROPPY_COMMAND_CENTER", "NSApp.terminate"] {
            XCTAssertFalse(
                boardSource.contains(leaked),
                "fixture plumbing (\(leaked)) must live in the perf fixture entry point, not the production board"
            )
        }
        XCTAssertFalse(
            boardSource.contains("ScrollViewReader"),
            "scroll anchor bookkeeping is gone entirely: the fixture drives the backing scroll view directly because scrollTo animations complete almost immediately on macOS"
        )
    }

    /// Regression: the canopy dead-zone shield must keep absorbing clicks that
    /// would otherwise reach invisible tiles, but it must not make scrolling
    /// feel dead over the pinned header. The original scroll event is forwarded
    /// to the underlying scroll view, so native momentum and rubber-banding are
    /// preserved instead of reimplemented.
    func testCanopyShieldHitsButForwardsOriginalScrollEvents() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = root

        let scrollView = NSScrollView(frame: root.bounds)
        scrollView.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        root.addSubview(scrollView)

        let shield = CommandCenterCanopyHitShieldView(frame: NSRect(x: 0, y: 120, width: 300, height: 80))
        root.addSubview(shield)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))

        XCTAssertTrue(shield.hitTest(NSPoint(x: 30, y: 130)) === shield,
                      "the shield still absorbs dead-zone clicks instead of letting them reach ghosted tiles")
        XCTAssertNil(shield.hitTest(NSPoint(x: 30, y: 20)),
                     "the shield must not block the uncovered tile area")

        guard let cgEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: 40,
            wheel2: 0,
            wheel3: 0
        ), let event = NSEvent(cgEvent: cgEvent) else {
            XCTFail("could not construct an unposted scroll-wheel event object")
            return
        }
        shield.scrollWheel(with: event)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        XCTAssertGreaterThan(scrollView.contentView.bounds.origin.y, 0,
                             "the shield forwards the scroll event to the real scroll view underneath")
    }

    /// Regression: the canopy controls are siblings of the tile scroll view,
    /// so ordinary responder routing makes even scrolls over buttons dead. The
    /// menu panel therefore routes scrolls by canopy geometry before normal
    /// hit-testing; clicks are unchanged and still hit the controls/shield.
    func testMenuPanelRoutesCanopyScrollsWithoutWeakeningClicks() throws {
        let panel = CommandCenterMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        panel.contentView = root

        let scrollView = NSScrollView(frame: root.bounds)
        scrollView.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        root.addSubview(scrollView)

        let shield = CommandCenterCanopyHitShieldView(frame: NSRect(x: 0, y: 120, width: 300, height: 80))
        root.addSubview(shield)
        let control = NSButton(frame: NSRect(x: 100, y: 130, width: 90, height: 30))
        control.title = "Pager"
        root.addSubview(control)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))

        guard let cgEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: 40,
            wheel2: 0,
            wheel3: 0
        ), let event = NSEvent(cgEvent: cgEvent) else {
            XCTFail("could not construct an unposted scroll-wheel event object")
            return
        }

        XCTAssertTrue(panel.forwardCanopyScroll(event, at: NSPoint(x: 120, y: 140)),
                      "a scroll whose point is over canopy chrome/control geometry should be accepted")
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertGreaterThan(scrollView.contentView.bounds.origin.y, 0,
                             "panel-level routing reaches the real tile scroll view even where a control would otherwise be the hit view")

        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))

        // Exercise the real `sendEvent` path with a synthetic windowless event.
        // CoreGraphics uses top-left screen coordinates; the nil-window NSEvent
        // exposes bottom-left screen coordinates, which the panel converts into
        // its own coordinate space before applying canopy geometry.
        guard let primaryHeight = NSScreen.screens.first?.frame.height,
              let routedCGEvent = CGEvent(
                  scrollWheelEvent2Source: nil,
                  units: .pixel,
                  wheelCount: 1,
                  wheel1: 40,
                  wheel2: 0,
                  wheel3: 0
              ) else {
            XCTFail("could not construct a windowless panel-routed scroll event")
            return
        }
        let windowPoint = NSPoint(x: 120, y: 140)
        let screenPoint = panel.convertToScreen(NSRect(origin: windowPoint, size: .zero)).origin
        routedCGEvent.location = CGPoint(x: screenPoint.x, y: primaryHeight - screenPoint.y)
        guard let routedEvent = NSEvent(cgEvent: routedCGEvent) else {
            XCTFail("could not wrap the routed scroll event")
            return
        }
        panel.sendEvent(routedEvent)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertGreaterThan(scrollView.contentView.bounds.origin.y, 0,
                             "the real sendEvent path converts screen coordinates and forwards canopy scrolls")

        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        XCTAssertFalse(panel.forwardCanopyScroll(event, at: NSPoint(x: 30, y: 20)),
                       "scrolls below the canopy must follow ordinary hit-testing in the tile area")
        XCTAssertEqual(scrollView.contentView.bounds.origin.y, 0, accuracy: 0.001,
                       "outside-canopy scrolls are not intercepted or swallowed")
        XCTAssertTrue(shield.hitTest(NSPoint(x: 30, y: 130)) === shield,
                      "click shielding remains in place underneath the interactive chrome")

        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var source = ""
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("Sources/DroppyApp/AppDelegate.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                source = try String(contentsOf: candidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertTrue(source.contains("CommandCenterMenuPanel("),
                      "the real menu popup must use the canopy-scroll-aware panel")
    }

    /// Every CommandCenter tile source, joined. The tile views are split by
    /// responsibility (shell/factory, media, system, droplets), so a structural
    /// check must follow a tile into whichever file now owns it.
    func commandCenterTileSource() throws -> String {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            let folder = directory.appendingPathComponent("Sources/DroppyApp/Views/CommandCenter")
            if FileManager.default.fileExists(atPath: folder.path) {
                let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent.hasPrefix("CommandCenter") && $0.lastPathComponent.hasSuffix("Tiles.swift") }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                return try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
            }
            directory = directory.deletingLastPathComponent()
        }
        return ""
    }

    func testOutputTileMenuKeepsCardChrome() throws {
        let source = try commandCenterTileSource()
        XCTAssertFalse(source.isEmpty, "command tile source not found above \(#filePath)")
        guard let start = source.range(of: "struct OutputCommandTile"),
              let end = source.range(of: "\nstruct ", range: start.upperBound..<source.endIndex) else {
            XCTFail("output tile source not found")
            return
        }
        let outputTile = source[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(outputTile.contains(".menuStyle(.borderlessButton)"), "borderlessButton flattens the card label on macOS")
        XCTAssertTrue(outputTile.contains(".menuIndicator(.hidden)"))
        XCTAssertTrue(outputTile.contains("CommandTileFrame"))
    }

    func testChromeSurfaceHonoursGlassTransparencyAndOSFallbacks() {
        XCTAssertEqual(
            CommandCenterChromeSurface.choose(glassEnabled: true, reduceTransparency: false, supportsNativeGlass: true),
            .nativeGlass
        )
        XCTAssertEqual(
            CommandCenterChromeSurface.choose(glassEnabled: true, reduceTransparency: false, supportsNativeGlass: false),
            .material,
            "older macOS keeps the same layout over .ultraThinMaterial"
        )
        XCTAssertEqual(
            CommandCenterChromeSurface.choose(glassEnabled: true, reduceTransparency: true, supportsNativeGlass: true),
            .solid,
            "Reduce Transparency never shows moving tiles through the pinned controls"
        )
        XCTAssertEqual(
            CommandCenterChromeSurface.choose(glassEnabled: false, reduceTransparency: false, supportsNativeGlass: true),
            .solid,
            "the user's Liquid glass switch is a real opt-out"
        )
    }

    func testCommandCenterGlassPreferenceKeyIsSettingsOwnedAndStable() {
        XCTAssertEqual(SettingsKey.commandCenterGlass, "settings.commandCenter.glass")
        XCTAssertTrue(SettingsKey.commandCenterGlass.hasPrefix("settings."), "export/import and hard reset include it")
    }

    func testScrollFadeCurveIsWellFormedAndKeepsControlsLegible() {
        let stops = CommandCenterScrollFade.stops
        XCTAssertGreaterThanOrEqual(stops.count, 3, "the dissolve needs a real curve, not a linear ramp")
        XCTAssertEqual(stops.first?.location, 0)
        XCTAssertEqual(stops.first?.opacity, 0, "nothing may render at the viewport's clipped top edge")
        XCTAssertEqual(stops.last?.location, 1)
        XCTAssertEqual(stops.last?.opacity, 1, "content must be fully opaque by the time it exits the canopy")
        for (a, b) in zip(stops, stops.dropFirst()) {
            XCTAssertLessThan(a.location, b.location, "locations must strictly increase")
            XCTAssertLessThanOrEqual(a.opacity, b.opacity, "the dissolve never brightens on the way up")
            XCTAssert((0...1).contains(a.opacity))
        }
        for stop in stops where stop.location < 0.88 {
            XCTAssertLessThanOrEqual(
                stop.opacity, 0.2,
                "inside the header/pager rows moving tile content must stay a faint ghost, never legible overlapping text"
            )
        }
        XCTAssertEqual(CommandCenterScrollFade.height, CommandCenterMetrics.pinnedChromeInset)
    }

    func testScreenshotTileUsesCompactStateHeadline() {
        XCTAssertEqual(ScreenshotCommandTile.stateHeadline(watchingEnabled: false), L10n.s("Off"))
        XCTAssertEqual(ScreenshotCommandTile.stateHeadline(watchingEnabled: true), L10n.s("On"))
        XCTAssertLessThanOrEqual(ScreenshotCommandTile.stateHeadline(watchingEnabled: false).count, 3,
                                 "the half-width tile has two action controls; the state headline must not truncate")
        XCTAssertLessThanOrEqual(ScreenshotCommandTile.stateHeadline(watchingEnabled: true).count, 3)
    }

    func testCommandCenterIconButtonsHaveRealHitTargets() throws {
        let source = try commandCenterTileSource()
        XCTAssertFalse(source.isEmpty)
        guard let meetings = source.range(of: "Image(systemName: \"video\")"),
              let timer = source.range(of: "TimerDropletService.shared.toggle()") else {
            XCTFail("command-center icon controls not found")
            return
        }
        XCTAssertTrue(source[meetings.lowerBound..<(source.index(meetings.upperBound, offsetBy: 260, limitedBy: source.endIndex) ?? source.endIndex)].contains(".frame(width: 28, height: 28)"),
                      "the tiny Meetings glyph must not be the whole click target")
        XCTAssertTrue(source[timer.lowerBound..<(source.index(timer.upperBound, offsetBy: 330, limitedBy: source.endIndex) ?? source.endIndex)].contains(".frame(width: 28, height: 28)"),
                      "the timer play/pause glyph must have a real click target")
    }

    func testScreenshotTileExplainsFolderPermissionBeforeOptIn() {
        XCTAssertTrue(ScreenshotCommandTile.offDetail.contains("screenshot folder"))
        XCTAssertTrue(ScreenshotCommandTile.offDetail.contains("permission"))
        XCTAssertEqual(ScreenshotCommandTile.offDetail.filter { $0 == "\n" }.count, 1,
                       "the half-width tile explains the prompt in two full-width lines, not a narrow wrapping column")
        XCTAssertLessThanOrEqual(ScreenshotCommandTile.offDetail.split(separator: "\n").map(\.count).max() ?? 0, 27)
    }

    func testScrollFadeAppliesOnlyToTranslucentChrome() {
        XCTAssertTrue(CommandCenterScrollFade.applies(to: .nativeGlass))
        XCTAssertTrue(CommandCenterScrollFade.applies(to: .material),
                      "the material fallback on older macOS needs the same legibility guarantee")
        XCTAssertFalse(CommandCenterScrollFade.applies(to: .solid),
                       "solid chrome already hides moving tiles; the mask would be pure compositing cost")
    }

    func testScrollFadeMaskReplacesNonDeterministicSystemEdgeEffect() throws {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var boardSource = ""
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("Sources/DroppyApp/Views/CommandCenter/CommandCenterBoard.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                boardSource = try String(contentsOf: candidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(boardSource.isEmpty, "command board source not found above \(#filePath)")
        XCTAssertTrue(boardSource.contains("CommandCenterScrollFadeMask"), "the deterministic dissolve must stay wired to the scroll content")
        XCTAssertFalse(
            boardSource.contains("scrollEdgeEffectStyle"),
            "the system edge effect is a compositor effect invisible to bitmap evidence and absent on the material fallback; the mask replaces it"
        )
    }
}

extension CommandCenterTests {
    func testGridAndViewportUseTheSameLargeTypeColumnCount() {
        XCTAssertEqual(CommandCenterMetrics.gridColumns(scale: DroppyUI.typeScale(for: .xxLarge)), 2)
        let scale = DroppyUI.typeScale(for: .xxxLarge)
        XCTAssertEqual(CommandCenterMetrics.gridColumns(scale: scale), 1)
        XCTAssertGreaterThan(CommandCenterMetrics.tileAreaHeight(tileCount: 2, layout: .grid, scale: scale),
                             CommandCenterMetrics.tileAreaHeight(tileCount: 1, layout: .grid, scale: scale))
    }

    /// The tile width stays fixed while the text scales, so large-type tiles
    /// wrap onto more lines; rows grow faster than a linear scale from 1.2×.
    func testLargeTypeTileRowsGrowFasterThanTheText() {
        XCTAssertEqual(CommandCenterMetrics.rowPitch(scale: 1.0), 72)
        XCTAssertEqual(CommandCenterMetrics.rowPitch(scale: 1.47), 72 * 1.47 * 1.35, accuracy: 0.001)
        XCTAssertEqual(CommandCenterMetrics.rowPitch(scale: 1.07), 72 * 1.07, accuracy: 0.001)
        XCTAssertEqual(CommandCenterMetrics.rowPitch(scale: 1.0, page: .system), 100)
        XCTAssertEqual(CommandCenterMetrics.rowPitch(scale: 1.0, page: .tools), 100)
        XCTAssertEqual(CommandCenterMetrics.rowPitch(scale: 1.0, page: .system, layout: .list), 74)
        let large = CommandCenterMetrics.tileAreaHeight(tileCount: 3, layout: .grid, scale: 1.47)
        let small = CommandCenterMetrics.tileAreaHeight(tileCount: 3, layout: .grid, scale: 1.0)
        XCTAssertGreaterThan(large, small * 1.47)
    }
}
