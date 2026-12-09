import AppKit
import Combine
import CoreAudio
import XCTest
@testable import DroppyApp

@MainActor
extension SettingsTests {
    func testAppListsAreOneIdentifierPerLine() {
        let defaults = freshDefaults()
        XCTAssertEqual(SettingsKey.bundleIDs(SettingsKey.hideInApps, defaults: defaults), [])
        defaults.set("com.apple.Safari\ncom.example.Two", forKey: SettingsKey.hideInApps)
        XCTAssertEqual(SettingsKey.bundleIDs(SettingsKey.hideInApps, defaults: defaults), ["com.apple.Safari", "com.example.Two"])
    }

    func testProtectOriginalsKeepsAPrivateCopy() async throws {
        let folder = trayFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tray = ShelfTrayStore(defaults: freshDefaults(), copiesFolder: folder)
        let file = try tempFile()

        await tray.addCopies(of: [file])
        await tray.addCopies(of: [file])
        XCTAssertEqual(tray.items.count, 1, "the same source is only kept once")
        let item = try XCTUnwrap(tray.items.first)
        XCTAssertEqual(item.source, file.path)
        XCTAssertTrue(item.path.hasPrefix(folder.path))

        try FileManager.default.removeItem(at: file)
        tray.prune()
        XCTAssertEqual(tray.items.count, 1, "the copy outlives its source")

        tray.remove(item)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.path))
    }

    func testAutoRemoveLeavesTheCopyForTheDropTarget() async throws {
        let folder = trayFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tray = ShelfTrayStore(defaults: freshDefaults(), copiesFolder: folder)
        await tray.addCopies(of: [try tempFile()])
        let item = try XCTUnwrap(tray.items.first)

        tray.removeAfterDrag(item)
        XCTAssertTrue(tray.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
    }

    func testOriginalsAreKeptByPathWithoutProtection() throws {
        let tray = ShelfTrayStore(defaults: freshDefaults(), copiesFolder: trayFolder())
        let file = try tempFile()
        tray.add([file])
        XCTAssertEqual(tray.items.first?.path, file.path)
        XCTAssertNil(tray.items.first?.source)
    }

    func testDropsAcceptFilesOnly() async throws {
        let tray = ShelfTrayStore(defaults: freshDefaults(), copiesFolder: trayFolder())
        XCTAssertFalse(tray.accept([NSItemProvider(object: "text" as NSString)]))

        let file = try tempFile()
        XCTAssertTrue(tray.accept([try XCTUnwrap(NSItemProvider(contentsOf: file))]))
        try await waitFor { !tray.items.isEmpty }
        XCTAssertEqual(tray.items.first?.url.standardizedFileURL.lastPathComponent, file.lastPathComponent)
    }

    func testExcludedAppsStayOutOfHistory() {
        let defaults = freshDefaults()
        defaults.set("com.example.Vault", forKey: SettingsKey.excludedApps)
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertTrue(clipboard.isExcluded("com.example.Vault"))
        XCTAssertFalse(clipboard.isExcluded("com.example.Notes"))
        XCTAssertFalse(clipboard.isExcluded(nil))
    }

    func testShakeNeedsThreeQuickReversals() {
        var detector = ShakeDetector(minimumTravel: 60)
        XCTAssertTrue(shake(&detector, swings: [0, 100, 0, 100, 0]))
    }

    func testSteadyDragIsNotAShake() {
        var detector = ShakeDetector(minimumTravel: 60)
        XCTAssertFalse(shake(&detector, swings: Array(stride(from: CGFloat(0), to: 1000, by: 50))))
    }

    func testSmallWobbleIsNotAShake() {
        var detector = ShakeDetector(minimumTravel: 60)
        XCTAssertFalse(shake(&detector, swings: [0, 30, 0, 30, 0, 30, 0, 30]))
    }

    func testSlowReversalsAreNotAShake() {
        var detector = ShakeDetector(minimumTravel: 60)
        XCTAssertFalse(shake(&detector, swings: [0, 100, 0, 100, 0, 100], step: 0.5))
    }

    func testGentlerSensitivityNeedsLessTravel() {
        XCTAssertLessThan(ShakeDetector.travel(forSensitivity: 0), ShakeDetector.travel(forSensitivity: 4))
        XCTAssertEqual(ShakeDetector.travel(forSensitivity: 99), ShakeDetector.travel(forSensitivity: 4))
    }

    func testBasketSlotChoice() {
        XCTAssertEqual(BasketSlots.choose(visible: [0], filled: [0], multi: false), 0)
        XCTAssertEqual(BasketSlots.choose(visible: [], filled: [], multi: true), 0)
        XCTAssertEqual(BasketSlots.choose(visible: [0], filled: [0], multi: true), 1, "a full basket stays put")
        XCTAssertEqual(BasketSlots.choose(visible: [0, 1], filled: [0], multi: true), 1, "an empty one is reused")
        XCTAssertEqual(BasketSlots.choose(visible: [0], filled: [0, 2], multi: true), 2, "parked files come back first")
        XCTAssertEqual(BasketSlots.choose(visible: [0, 1, 2, 3], filled: [0, 1, 2, 3], multi: true), 3)
    }

    func testBasketsKeepFilesApartFromTheTray() throws {
        let defaults = freshDefaults()
        let tray = ShelfTrayStore(defaults: defaults, copiesFolder: trayFolder())
        let basket = ShelfTrayStore(defaults: defaults, copiesFolder: trayFolder(), key: "basket.slot0.v1")
        basket.add([try tempFile()])
        XCTAssertTrue(tray.items.isEmpty)
        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: trayFolder(), key: "basket.slot0.v1")
        XCTAssertEqual(reopened.items.count, 1)
    }

    func testNavigationHistory() {
        let model = SettingsModel()
        XCTAssertFalse(model.canGoBack)
        model.go(.shelf)
        model.go(.about)
        model.goBack()
        XCTAssertEqual(model.route, .shelf)
        XCTAssertTrue(model.canGoForward)
        model.goForward()
        XCTAssertEqual(model.route, .about)
        model.go(.about)
        model.goBack()
        model.go(.basket)
        XCTAssertFalse(model.canGoForward, "Going somewhere new clears forward history")
    }

    /// The store's filter used to be pane-local @State, so returning from
    /// another page silently reset it while the query and sort survived.
    func testStoreFilterSurvivesLeavingAndReturningToTheStore() {
        let model = SettingsModel()
        model.go(.store)
        model.storeFilter = .community
        model.storeQuery = "weather"
        model.go(.about)
        model.go(.store)
        XCTAssertEqual(model.storeFilter, .community)
        XCTAssertEqual(model.storeQuery, "weather")
    }

    func testSubpagesKeepGeneralLit() {
        XCTAssertEqual(SettingsRoute.appearance.sidebarRow, .general)
        XCTAssertEqual(SettingsRoute.permissions.sidebarRow, .general)
        XCTAssertEqual(SettingsRoute.shelf.sidebarRow, .shelf)
    }

    func testSidebarSearchMatchesTitlesAndKeywords() {
        let model = SettingsModel()
        model.search = "haptic"
        XCTAssertTrue(model.matches(.general))
        XCTAssertFalse(model.matches(.basket))
        model.search = "  "
        XCTAssertTrue(model.matches(.basket))
    }

    /// Rows removed for having no reader must not stay findable in the sidebar search.
    func testSearchNoLongerFindsRemovedControls() {
        let model = SettingsModel()
        for term in ["hyper", "backlight", "pomodoro", "language", "screen recording", "focus mode"] {
            model.search = term
            XCTAssertEqual(SettingsRoute.allCases.filter(model.matches), [], "“\(term)” should match no page")
        }
    }
}
