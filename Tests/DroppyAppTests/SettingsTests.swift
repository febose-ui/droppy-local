import AppKit
import Combine
import CoreAudio
import XCTest
@testable import DroppyApp

@MainActor
final class SettingsTests: XCTestCase {
    private func freshDefaults(_ name: String = #function) -> UserDefaults {
        TestDefaults.make("DroppyApp.Tests.\(name)").defaults
    }

    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func trayFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("droppy-tray-\(UUID().uuidString)", isDirectory: true)
    }

    private func waitFor(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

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

    private func shake(_ detector: inout ShakeDetector, swings: [CGFloat], step: TimeInterval = 0.08) -> Bool {
        var time: TimeInterval = 100
        for x in swings {
            if detector.feed(x: x, at: time) { return true }
            time += step
        }
        return false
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

    func testCatalogMatchesRecordedCounts() {
        // The recording's 49, less Pomodoro and System Stats (removed with their pages, NotchAgent Pass 1),
        // plus Timer, Calculator, Translate and Cleaner (added so every droplet is toggleable, pass 2).
        XCTAssertEqual(DropletCatalog.all.count, 51)
        XCTAssertEqual(DropletCatalog.all.filter { $0.author == .droppy }.count, 33)
        XCTAssertEqual(Set(DropletCatalog.all.map(\.name)).count, 51)
        XCTAssertFalse(DropletCatalog.all.contains { ["Pomodoro", "System Stats"].contains($0.name) })
    }

    func testCompactInstallCounts() {
        XCTAssertEqual(DropletCatalog.compact(35), "35")
        XCTAssertTrue(DropletCatalog.compact(2000).hasPrefix("2"))
        XCTAssertTrue(DropletCatalog.compact(2000).hasSuffix("K"))
        XCTAssertFalse(DropletCatalog.compact(2000).contains("0"))
    }

    func testTransferRoundTripOnlyTouchesSettings() throws {
        let source = freshDefaults("source")
        source.set(true, forKey: "settings.a")
        source.set("x", forKey: "islandNotes.v1")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try SettingsTransfer.export(to: url, defaults: source)

        let target = freshDefaults("target")
        try SettingsTransfer.importSettings(from: url, defaults: target)
        XCTAssertEqual(target.object(forKey: "settings.a") as? Bool, true)
        XCTAssertNil(target.object(forKey: "islandNotes.v1"))
    }

    /// Real installs store Data preferences (Home layout, launcher snippets,
    /// the Obsidian bookmark). JSON cannot encode Data, so a plain export used
    /// to fail for every install that had opened Home. The bytes must survive.
    func testTransferRoundTripsDataPreferences() throws {
        let source = freshDefaults("data-source")
        let layout = Data([0x7B, 0x22, 0x70, 0x61, 0x67, 0x65, 0x73, 0x22, 0x7D])
        source.set(layout, forKey: "settings.home.widgetLayout.v1")
        source.set("plain", forKey: "settings.a")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try SettingsTransfer.export(to: url, defaults: source)

        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let wrapped = try XCTUnwrap(payload["settings.home.widgetLayout.v1"] as? [String: Any])
        XCTAssertNotNil(wrapped[SettingsTransfer.dataWrapperKey] as? String)
        let target = freshDefaults("data-target")
        try SettingsTransfer.importSettings(from: url, defaults: target)
        XCTAssertEqual(target.data(forKey: "settings.home.widgetLayout.v1"), layout)
        XCTAssertEqual(target.string(forKey: "settings.a"), "plain")
        XCTAssertNil(target.object(forKey: SettingsTransfer.exportMarkerKey))
    }

    func testImportRejectsACorruptDataWrapperWithoutChangingAnything() throws {
        let defaults = freshDefaults("bad-wrapper")
        defaults.set("keep", forKey: "settings.a")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"settings.export.version":1,"settings.blob":{"\#(SettingsTransfer.dataWrapperKey)":"not base64"}}"#.utf8).write(to: url)
        XCTAssertThrowsError(try SettingsTransfer.importSettings(from: url, defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "settings.a"), "keep")
    }

    func testImportRejectsForeignFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"other":1}"#.utf8).write(to: url)
        XCTAssertThrowsError(try SettingsTransfer.importSettings(from: url, defaults: freshDefaults()))
    }

    func testResetLeavesOtherDataAlone() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "settings.a")
        defaults.set("keep", forKey: "islandNotes.v1")
        SettingsTransfer.reset(in: defaults)
        XCTAssertNil(defaults.object(forKey: "settings.a"))
        XCTAssertEqual(defaults.string(forKey: "islandNotes.v1"), "keep")
    }

    func testHistoryLimitFollowsSetting() {
        let defaults = freshDefaults()
        defaults.set(10.0, forKey: SettingsKey.historyLimit)
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        for index in 0..<15 { clipboard.addItem(ClipboardItem(type: .all, text: "clip \(index)")) }
        XCTAssertEqual(clipboard.items.count, 10)
    }

    func testExpiredClipsArePrunedButPinnedStay() {
        let defaults = freshDefaults()
        defaults.set("1 day", forKey: SettingsKey.keepEntriesFor)
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addItem(ClipboardItem(type: .all, text: "fresh"))
        clipboard.addItem(ClipboardItem(type: .all, text: "pinned"))
        clipboard.togglePin(clipboard.items.first { $0.text == "pinned" }!)
        clipboard.pruneExpired(now: Date().addingTimeInterval(2 * 86400))
        XCTAssertEqual(clipboard.items.map(\.text), ["pinned"])
    }

    func testForeverKeepsEverything() {
        let defaults = freshDefaults()
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addItem(ClipboardItem(type: .all, text: "old"))
        clipboard.pruneExpired(now: Date().addingTimeInterval(400 * 86400))
        XCTAssertEqual(clipboard.items.count, 1)
    }

    private func tempFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("x".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTrayAddsOnceAndPersists() throws {
        let defaults = freshDefaults()
        let file = try tempFile()
        let tray = ShelfTrayStore(defaults: defaults)
        tray.add([file])
        tray.add([file])
        XCTAssertEqual(tray.items.count, 1)
        XCTAssertEqual(ShelfTrayStore(defaults: defaults).items.map(\.path), [file.path])
    }

    func testTrayRetentionExpiresFiles() throws {
        let defaults = freshDefaults()
        defaults.set("1 hour", forKey: ShelfTrayStore.retentionKey)
        let tray = ShelfTrayStore(defaults: defaults)
        tray.add([try tempFile()])
        tray.prune(now: Date().addingTimeInterval(1800))
        XCTAssertEqual(tray.items.count, 1)
        tray.prune(now: Date().addingTimeInterval(7200))
        XCTAssertTrue(tray.items.isEmpty)
    }

    func testTrayForgetsMissingFiles() {
        let defaults = freshDefaults()
        let tray = ShelfTrayStore(defaults: defaults)
        tray.add([URL(fileURLWithPath: "/tmp/droppy-does-not-exist-\(UUID().uuidString)")])
        tray.prune()
        XCTAssertTrue(tray.items.isEmpty)
    }

    func testHomeKeepsItsWidthInsideTheWindow() {
        XCTAssertEqual(ShelfPage.nowPlaying.size, CGSize(width: 432, height: 262))
        XCTAssertLessThanOrEqual(ShelfPage.nowPlaying.size.width, ShelfMetrics.windowWidth)
        XCTAssertLessThanOrEqual(ShelfPage.nowPlaying.size.height, ShelfMetrics.pageHeight(topInset: 12))
    }

    // MARK: Shortcuts, Quick Actions, Converter, Clipboard order

    func testKeyComboRoundTripsAndDisplays() {
        let combo = KeyCombo(keyCode: 49, modifiers: 2048 | 512) // Space with option and shift
        XCTAssertEqual(KeyCombo(stored: combo.stored), combo)
        XCTAssertEqual(combo.display, "⌥ ⇧ Space")
        XCTAssertNil(KeyCombo(stored: "nonsense"))
    }

    @MainActor
    func testClearedShortcutDoesNotFallBackToItsDefault() {
        let defaults = freshDefaults("shortcuts-clear")
        let center = ShortcutCenter(defaults: defaults)
        XCTAssertNotNil(center.combos[.toggleIsland])
        center.suspend() // keep this test off the real hot key table
        center.set(nil, for: .toggleIsland)
        XCTAssertNil(center.combos[.toggleIsland])
        XCTAssertNil(ShortcutCenter.load(from: defaults)[.toggleIsland])
    }

    @MainActor
    func testGivingAComboToAnotherActionTakesItFromTheFirst() {
        let center = ShortcutCenter(defaults: freshDefaults("shortcuts-move"))
        center.suspend()
        let taken = center.combos[.toggleIsland]!
        center.set(taken, for: .openClipboard)
        XCTAssertEqual(center.combos[.openClipboard], taken)
        XCTAssertNil(center.combos[.toggleIsland])
    }

    @MainActor
    func testClipboardSummaryCountsTheOtherShortcuts() {
        let center = ShortcutCenter(defaults: freshDefaults("shortcuts-summary"))
        center.suspend()
        XCTAssertEqual(center.summary(for: .clipboard), "⌃ ⌥ ⌘ Space")
        center.set(KeyCombo(keyCode: 0, modifiers: 256), for: .clearClipboard)
        XCTAssertEqual(center.summary(for: .clipboard), "⌃ ⌥ ⌘ Space  +1")
    }

    func testQuickTilesParseAndIgnoreUnknownNames() {
        XCTAssertEqual(QuickAction.parse(nil), QuickAction.defaultTiles)
        XCTAssertEqual(QuickAction.parse("mail,bogus,tray"), [.mail, .clips])
        XCTAssertEqual(QuickAction.parse(""), [])
        // A hand-edited or older saved string must not give the editor two
        // tiles with the same identity.
        XCTAssertEqual(QuickAction.parse("mail,mail,tray,mail"), [.mail, .clips])
        XCTAssertEqual(QuickAction.serialize([.airDrop, .ocr]), "airDrop,ocr")
    }

    private func writeTestPNG(to url: URL) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }

    func testConverterKeepsTheOriginalAndNeverOverwrites() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("photo.png")
        try writeTestPNG(to: source)

        var settings = FileConverter.Settings()
        settings.format = .jpeg
        let first = try FileConverter.convertImage(source, settings: settings)
        let second = try FileConverter.convertImage(source, settings: settings)

        XCTAssertEqual(first.lastPathComponent, "photo.jpg")
        XCTAssertEqual(second.lastPathComponent, "photo 2.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: first))?.pixelsWide, 4)
    }

    func testConverterRefusesFilesItCannotRead() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try "plain".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try await FileConverter.convert(url, settings: .init())
            XCTFail("Text should not convert")
        } catch FileConverter.Failure.unsupported {}
    }

    func testPinnedAndFavoriteOrderFollowsTheSetting() {
        let plain = ClipboardItem(type: .all, text: "plain")
        let star = ClipboardItem(type: .all, text: "star", isStarred: true)
        let pin = ClipboardItem(type: .all, text: "pin", isPinned: true)
        let both = ClipboardItem(type: .all, text: "both", isStarred: true, isPinned: true)
        let items = [plain, star, pin, both]
        XCTAssertEqual(ClipboardService.ordered(items, pinnedFirst: true).map(\.text), ["both", "pin", "star", "plain"])
        XCTAssertEqual(ClipboardService.ordered(items, pinnedFirst: false).map(\.text), ["both", "star", "pin", "plain"])
    }

    func testClipsSavedBeforeSourcesAndTagsStillLoad() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","type":"all","text":"hi","date":0,"isStarred":false,"isPinned":false}"#
        let item = try JSONDecoder().decode(ClipboardItem.self, from: Data(old.utf8))
        XCTAssertEqual(item.text, "hi")
        XCTAssertNil(item.sourceBundleID)
        XCTAssertNil(item.tag)
    }

    func testIslandStartsFromTheShelfHeightSoNothingLooksLikeAShrink() {
        XCTAssertEqual(NotchPanel.restingHeight(shelfEnabled: true, current: 480), ShelfMetrics.windowHeight)
        XCTAssertEqual(NotchPanel.restingHeight(shelfEnabled: false, current: 480), 480)
    }

    func testVacatedAreaOnlyHoldsTheIslandBriefly() {
        let now = Date()
        XCTAssertTrue(NotchPanel.vacatedAreaHolds(lastInteraction: now.addingTimeInterval(-0.5), now: now))
        XCTAssertFalse(NotchPanel.vacatedAreaHolds(lastInteraction: now.addingTimeInterval(-2), now: now))
        XCTAssertFalse(NotchPanel.vacatedAreaHolds(lastInteraction: .distantPast, now: now))
    }

    func testHomeworkTitlesDropTheClassCode() {
        func title(_ raw: String) -> String {
            CalendarEntry(id: "x", title: raw, start: Date(), end: Date(), isAllDay: false, calendarName: "", colorHex: nil, location: nil).homeworkDisplayTitle
        }
        XCTAssertEqual(title("Homework 3: Worksheet  (11R/Geog-A/S) [Grade 11 A Level Geography]"), "Homework 3: Worksheet")
        XCTAssertEqual(title("Team Project Groups (11V/Gl Per-A/S)"), "Team Project Groups")
        XCTAssertEqual(title("Essay (draft two)"), "Essay (draft two)")
    }

    func testScheduleGroupsSortADayIntoCategories() {
        let today = Calendar.current.startOfDay(for: Date())
        func entry(_ id: String, _ title: String, _ category: String?) -> CalendarEntry {
            CalendarEntry(id: id, title: title, start: today.addingTimeInterval(9 * 3600), end: today.addingTimeInterval(10 * 3600),
                          isAllDay: false, calendarName: "School", colorHex: nil, location: nil, category: category)
        }
        let service = CalendarService()
        service.seedForPreview([
            entry("lunch", "Lunch", "sch-lunch"),
            entry("maths", "Maths", "sch-maths"),
            entry("tutor", "Tutor Time", "sch-tutor-time"),
            entry("essay", "Essay [Grade 11 Geography]", "canvas-homework"),
            entry("cycle", "Maths Cycle Test [Grade 11 Maths]", "canvas-homework"),
            entry("exam", "Paper 1", "exams"),
            entry("support", "Mathematics support lesson", "canvas-homework"),
            entry("dentist", "Dentist", nil),
        ])

        let groups = service.scheduleGroups(on: today)
        XCTAssertEqual(groups.map(\.category), [.test, .homework, .lesson, .breaks, .event])
        XCTAssertEqual(Set(groups[0].entries.map(\.id)), ["cycle", "exam"])
        XCTAssertEqual(groups[1].entries.map(\.id), ["essay"])
        XCTAssertEqual(Set(groups[2].entries.map(\.id)), ["maths", "support"])
        XCTAssertFalse(groups.flatMap(\.entries).contains { $0.id == "tutor" })
        XCTAssertTrue(service.scheduleGroups(on: today.addingTimeInterval(3 * 86400)).isEmpty)
    }

    private func agentHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("droppy-agents-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude/sessions"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    private func writeLines(_ lines: [[String: Any]], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func writeClaudeSession(home: URL, pid: Int, id: String, status: String, startedAt: Date, since: Date) throws {
        let record: [String: Any] = [
            "pid": pid, "sessionId": id, "cwd": "/Users/x/my.app", "startedAt": startedAt.timeIntervalSince1970 * 1000,
            "status": status, "statusUpdatedAt": since.timeIntervalSince1970 * 1000, "name": "Auto title",
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: home.appendingPathComponent(".claude/sessions/\(pid).json"))
    }

    func testAgentsReadsClaudeSessions() async throws {
        let home = try agentHome()
        let now = Date()
        try writeClaudeSession(home: home, pid: 1, id: "busy", status: "busy", startedAt: now.addingTimeInterval(-3600), since: now.addingTimeInterval(-90))
        try writeClaudeSession(home: home, pid: 2, id: "idle", status: "idle", startedAt: now.addingTimeInterval(-7200), since: now.addingTimeInterval(-30))
        try writeClaudeSession(home: home, pid: 3, id: "gone", status: "busy", startedAt: now, since: now)
        try Data("not json".utf8).write(to: home.appendingPathComponent(".claude/sessions/1.abc.key"))

        let tool: [String: Any] = ["type": "tool_use", "name": "Edit", "input": ["file_path": "/a/b/ShelfPanel.swift"]]
        try writeLines([
            ["type": "assistant", "message": ["content": [tool]]],
            ["type": "assistant", "message": ["content": [["type": "text", "text": "Done with that."]]]],
            ["type": "last-prompt", "lastPrompt": "add an  agents\npage <t3_context version=\"1\">secret</t3_context> [Image: shot.png]"],
        ], to: home.appendingPathComponent(".claude/projects/-Users-x-my-app/busy.jsonl"))

        let reader = AgentActivityReader(home: home, isAlive: { $0 != 3 })
        let sessions = await reader.sessions(now: now)

        XCTAssertEqual(sessions.map(\.id), ["claude-busy", "claude-idle"])
        let busy = sessions[0]
        XCTAssertTrue(busy.isWorking)
        XCTAssertEqual(busy.project, "my.app")
        XCTAssertEqual(busy.task, "add an agents page")
        XCTAssertEqual(busy.activity, "Editing ShelfPanel.swift")
        XCTAssertEqual(busy.statusSince.timeIntervalSince1970, now.addingTimeInterval(-90).timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(busy.startedAt.timeIntervalSince1970, now.addingTimeInterval(-3600).timeIntervalSince1970, accuracy: 0.01)

        // No transcript: the session's own name stands in, and idle shows no activity.
        XCTAssertFalse(sessions[1].isWorking)
        XCTAssertEqual(sessions[1].task, "Auto title")
        XCTAssertNil(sessions[1].activity)
    }

    func testAgentsReadsRecentCodexSessionsOnly() async throws {
        let home = try agentHome()
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let folder = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
        let began = now.addingTimeInterval(-600), turn = now.addingTimeInterval(-60)

        func rollout(_ events: [[String: Any]]) -> [[String: Any]] {
            [["type": "session_meta", "timestamp": formatter.string(from: began), "payload": ["cwd": "/Users/x/proj", "timestamp": formatter.string(from: began)]],
             ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "<environment_context>x</environment_context>"]]]],
             ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "fix the bridge"]]]]] + events
        }
        let started: [String: Any] = ["type": "event_msg", "timestamp": formatter.string(from: turn), "payload": ["type": "task_started"]]
        let done: [String: Any] = ["type": "event_msg", "timestamp": formatter.string(from: turn), "payload": ["type": "task_complete"]]
        try writeLines(rollout([started]), to: folder.appendingPathComponent("rollout-working.jsonl"))
        try writeLines(rollout([started, done]), to: folder.appendingPathComponent("rollout-done.jsonl"))
        let old = folder.appendingPathComponent("rollout-old.jsonl")
        try writeLines(rollout([started]), to: old)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: old.path)

        let sessions = await AgentActivityReader(home: home, isAlive: { _ in true }).sessions(now: now)

        XCTAssertEqual(sessions.count, 2)
        XCTAssertEqual(sessions[0].id, "codex-rollout-working")
        XCTAssertTrue(sessions[0].isWorking)
        XCTAssertEqual(sessions[0].tool, .codex)
        XCTAssertEqual(sessions[0].project, "proj")
        XCTAssertEqual(sessions[0].task, "fix the bridge")
        XCTAssertEqual(sessions[0].statusSince.timeIntervalSince1970, turn.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(sessions[0].startedAt.timeIntervalSince1970, began.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertFalse(sessions[1].isWorking)
    }

    func testAgentDurationsReadPlainly() {
        XCTAssertEqual(agentDuration(12), "12s")
        XCTAssertEqual(agentDuration(252), "4m 12s")
        XCTAssertEqual(agentDuration(252, showsSeconds: false), "4m")
        XCTAssertEqual(agentDuration(6120), "1h 42m")
        XCTAssertEqual(agentDuration(2 * 86400 + 3 * 3600), "2d 3h")
    }

    // MARK: Now Playing queue, output glyphs, Clips cards

    func testPlayingNextListsTheTracksAfterThisOne() {
        var scripts: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            scripts.append(script)
            if script.contains("set t to current track") { done("Song|||Artist|||playing|||45|||200"); return }
            if script.contains("index of current track") { done("7|||Low Tide|||Harbor Lights\n8|||Violet Hour|||Nova Coast\n"); return }
            done(nil)
        })
        player.refresh()
        player.refreshQueue()
        XCTAssertEqual(player.upNext, [
            QueuedTrack(id: 7, name: "Low Tide", artist: "Harbor Lights"),
            QueuedTrack(id: 8, name: "Violet Hour", artist: "Nova Coast"),
        ])
        XCTAssertNil(player.upNextNote)

        player.play(player.upNext[1])
        XCTAssertTrue(scripts.contains("tell application \"Music\" to play track 8 of current playlist"))
    }

    func testPlayingNextSaysWhyThereIsNoQueue() {
        func player(_ app: String, queue: String?) -> NowPlayingService {
            let service = NowPlayingService(automaticallyPoll: false, playerProvider: { app }, scriptExecutor: { script, done in
                if script.contains("set t to current track") { done("Song|||Artist|||playing|||45|||200000"); return }
                done(script.contains("index of current track") ? queue : nil)
            })
            service.refresh()
            service.refreshQueue()
            return service
        }
        // Spotify is never asked: it has no queue to give.
        XCTAssertEqual(player("Spotify", queue: "1|||A|||B").upNextNote, "Spotify doesn't share what's next")
        XCTAssertTrue(player("Spotify", queue: "1|||A|||B").upNext.isEmpty)
        XCTAssertEqual(player("Music", queue: "shuffle").upNextNote, "Shuffle is on, so the order isn't known")
        XCTAssertEqual(player("Music", queue: "").upNextNote, "Nothing queued after this")
        XCTAssertEqual(player("Music", queue: nil).upNextNote, "Music isn't sharing what's next")
        XCTAssertTrue(NowPlayingService.parseQueue("x|||A|||B\n3|||only two\n").isEmpty)
    }

    /// NotchAgent Pass 1, the QoL Files page and pass 23: one shelf page (Music:
    /// Home was folded into it), the kept tabs, and one height for every page so
    /// switching never resizes the panel.
    func testEveryPageSharesOneHeightAndCurrentPagesRemain() {
        XCTAssertEqual(ShelfPage.allCases, [.nowPlaying])
        XCTAssertEqual(ShelfPage.nowPlaying.symbol, "music.note")
        XCTAssertEqual(NotchHUDView.Tab.allCases.map(\.rawValue), ["agents", "usage", "today", "homework", "notes", "files", "clipboard", "shelf"])
        for inset: CGFloat in [12, 30, 32, 38] {
            XCTAssertEqual(ShelfMetrics.pageHeight(topInset: inset), ShelfMetrics.schoolHeight(topInset: inset))
        }
        // The Music page's player, scrubber, controls and volume ruler plus at
        // least one Playing Next row fit even without a notch; longer queues
        // scroll inside instead of growing the page.
        let musicWithOneRow = ShelfMetrics.musicTop + 64 + 12 + 18 + 6 + 32 + 12 + 1 + 10 + 54 + 12 + 22 + HomeQueueState.rowHeight + 22
        XCTAssertLessThanOrEqual(musicWithOneRow, ShelfMetrics.pageHeight(topInset: 12))
        // Queue closed: the larger artwork and the controls at the foot fit with
        // room left for a two-line lyric (about 40 pt) between them.
        let musicClosed = ShelfMetrics.musicTop + 134 + 40 + 18 + 6 + 32 + 12 + 1 + 10 + 54 + 22
        XCTAssertLessThanOrEqual(musicClosed, ShelfMetrics.pageHeight(topInset: 12))
        XCTAssertEqual(QuickAction(rawValue: "tray"), .clips, "tiles saved before the Tray was removed still load")
        XCTAssertFalse(ShortcutAction.allCases.map(\.rawValue).contains("shelfTray"))
    }

    func testOutputTileCompactsOnlyGenericBuiltInNames() {
        XCTAssertEqual(AudioOutput.compactName(name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn), "MacBook Air")
        XCTAssertEqual(AudioOutput.compactName(name: "External Headphones", transport: kAudioDeviceTransportTypeBuiltIn), "Headphones")
        XCTAssertEqual(AudioOutput.compactName(name: "Kitchen Speakers", transport: kAudioDeviceTransportTypeAirPlay), "Kitchen Speakers",
                       "named remote speakers keep their distinguishing words")
        XCTAssertEqual(AudioOutput.compactName(name: "Sam's AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth), "Sam's AirPods Pro")
        XCTAssertEqual(AudioOutput.compactName(name: "External Headphones", transport: kAudioDeviceTransportTypeBluetooth), "External Headphones",
                       "a remote device that happens to use the generic name keeps it")
    }

    func testOutputGlyphFollowsTheDevice() {
        XCTAssertEqual(AudioOutput.symbol(name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn), "laptopcomputer")
        XCTAssertEqual(AudioOutput.symbol(name: "Sam's AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth), "airpodspro")
        XCTAssertEqual(AudioOutput.symbol(name: "WH-1000XM5", transport: kAudioDeviceTransportTypeBluetooth), "headphones")
        XCTAssertEqual(AudioOutput.symbol(name: "Studio Display", transport: kAudioDeviceTransportTypeThunderbolt), "display")
        XCTAssertEqual(AudioOutput.symbol(name: "Scarlett 2i2", transport: kAudioDeviceTransportTypeUSB), "hifispeaker.fill")
    }

    func testClipCardsNameLinksAndColours() {
        func kind(_ text: String, _ type: ClipboardItemType = .all) -> ClipKind {
            ClipKind.of(ClipboardItem(type: type, text: text))
        }
        XCTAssertEqual(kind("#6e7bf2"), .color(hex: "#6E7BF2"))
        XCTAssertEqual(kind(" #fa0 "), .color(hex: "#FFAA00"))
        XCTAssertEqual(kind("#6E7BF2").footnote(for: "#6E7BF2"), "RGB 110, 123, 242")
        XCTAssertEqual(kind("#hello!"), .text)
        XCTAssertEqual(kind("#1 priority"), .text)
        XCTAssertEqual(kind("https://getdroppy.app/blog"), .link)
        XCTAssertEqual(kind("see https://getdroppy.app"), .text)
        XCTAssertEqual(kind("ftp://example.com"), .text)
        XCTAssertEqual(kind("https://x.y", .code), .code)
        XCTAssertEqual(kind("/tmp/a.png", .images), .image)
        XCTAssertEqual(ClipKind.text.footnote(for: "Launch review"), "13 characters")
        XCTAssertEqual(ClipKind.code.footnote(for: "a\nb"), "2 lines")
        XCTAssertEqual(ClipKind.fileKind("/tmp/Lookbook.pdf"), "PDF")
    }

    func testClipAgeReadsLikeDroppys() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ seconds: TimeInterval) -> String { ClipKind.ago(now.addingTimeInterval(-seconds), now: now) }
        XCTAssertEqual(ago(5), "Just now")
        XCTAssertEqual(ago(125), "2 min. ago")
        XCTAssertEqual(ago(3 * 3600 + 5), "3 hr. ago")
        XCTAssertEqual(ago(86400 + 60), "Yesterday")
        XCTAssertEqual(ago(3 * 86400), "3 days ago")
        XCTAssertEqual(ago(-30), "Just now")
    }

    // MARK: Finishes

    func testGlassFinishesStayBlackAtTheNotchAndClearBelow() {
        func stops(_ finish: IslandFinish) -> [(location: CGFloat, opacity: Double)] {
            finish.blackStops(topInset: 32, height: 262)
        }
        func black(_ finish: IslandFinish, at location: CGFloat) -> Double {
            let all = stops(finish)
            guard let upper = all.firstIndex(where: { $0.location >= location }), upper > 0 else { return all[0].opacity }
            let a = all[upper - 1], b = all[upper]
            let t = Double((location - a.location) / max(0.0001, b.location - a.location))
            return a.opacity + (b.opacity - a.opacity) * t
        }
        let notch: CGFloat = 32.0 / 262.0
        for finish in IslandFinish.allCases {
            let all = stops(finish)
            XCTAssertEqual(all.first?.location, 0)
            XCTAssertEqual(all.last?.location, 1)
            XCTAssertEqual(all.map(\.location), all.map(\.location).sorted(), "\(finish)")
            XCTAssertEqual(all.map(\.opacity), all.map(\.opacity).sorted(by: >), "\(finish) only ever clears downward")
            // Solid black wherever the notch is, so the shape meets it without a seam.
            XCTAssertEqual(black(finish, at: notch), 1, "\(finish)")
        }
        // Dynamic Glass eases the whole way down: barely off black under the
        // notch, half melted near the middle, almost clear at the lip.
        XCTAssertGreaterThan(black(.dynamicGlass, at: 0.3), 0.95)
        XCTAssertEqual(black(.dynamicGlass, at: 0.58), 0.52, accuracy: 0.06)
        XCTAssertLessThan(black(.dynamicGlass, at: 1), 0.1)
        // No step anywhere a banded edge could show, and it starts and ends flat.
        for finish in IslandFinish.allCases {
            let all = stops(finish)
            let steps = zip(all, all.dropFirst()).map { $0.opacity - $1.opacity }
            XCTAssertLessThan(steps.max() ?? 1, 0.08, "\(finish)")
            let melt = steps.drop { $0 == 0 }
            XCTAssertLessThan(melt.first ?? 1, 0.005, "\(finish) begins without an edge")
        }
        // Liquid is the clearer of the two partway down; both beat the flat finishes at the lip.
        XCTAssertLessThan(black(.liquid, at: 0.4), black(.dynamicGlass, at: 0.4))
        XCTAssertLessThan(black(.liquid, at: 1), black(.dynamic, at: 1))
        XCTAssertEqual(black(.dynamic, at: 1), black(.solid, at: 1))
        XCTAssertEqual(IslandFinish.allCases.filter(\.isGlass), [.dynamicGlass, .liquid])
        // Charcoal's stored value is unchanged, so nobody's saved surface moves.
        XCTAssertEqual(IslandFinish.dynamic.rawValue, "dynamic")
        XCTAssertEqual(IslandFinish(rawValue: "liquid"), .liquid)
    }

    // MARK: Identity

    func testLegacyImportCopiesOnlyOurKeysOnce() {
        let defaults = freshDefaults()
        defaults.set("#123456", forKey: "accentHex")
        let legacy: [String: Any] = [
            "accentHex": "#34D399",              // already set here: kept as is
            "islandFinish": "dynamicGlass",
            "settings.shelf.size": "Large",
            "islandNotes.v1": Data([1, 2, 3]),
            "SUEnableAutomaticChecks": true,     // the official app's own
            "licenseKey": "not ours",
            "NSWindow Frame Settings": "0 0 1 1",
        ]
        XCTAssertEqual(AppIdentity.importLegacySettingsIfNeeded(into: defaults, legacy: legacy), 3)
        XCTAssertEqual(defaults.string(forKey: "accentHex"), "#123456")
        XCTAssertEqual(defaults.string(forKey: "islandFinish"), "dynamicGlass")
        XCTAssertEqual(defaults.string(forKey: "settings.shelf.size"), "Large")
        XCTAssertNil(defaults.object(forKey: "licenseKey"))
        XCTAssertNil(defaults.object(forKey: "SUEnableAutomaticChecks"))
        // A second launch imports nothing, even if the old domain has changed.
        XCTAssertEqual(AppIdentity.importLegacySettingsIfNeeded(into: defaults, legacy: ["focusMinutes": 50]), 0)
        XCTAssertNil(defaults.object(forKey: "focusMinutes"))
    }

    func testBundleCarriesItsOwnIdentity() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DroppyApp/Resources/Info.plist")
        let plist = try XCTUnwrap(NSDictionary(contentsOf: url))
        XCTAssertEqual(plist["CFBundleIdentifier"] as? String, AppIdentity.bundleID)
        XCTAssertEqual(plist["CFBundleName"] as? String, AppIdentity.displayName)
        XCTAssertNotEqual(AppIdentity.bundleID, AppIdentity.legacyBundleID)
    }

    // MARK: Agents everywhere

    private func agent(_ id: String, _ tool: AgentSession.Tool = .claude, working: Bool, task: String = "Do the thing", activity: String? = nil) -> AgentSession {
        AgentSession(id: id, tool: tool, project: "droppy", task: task, activity: activity, isWorking: working,
                     startedAt: Date(timeIntervalSince1970: 1_800_000_000), statusSince: Date(timeIntervalSince1970: 1_800_000_600))
    }

    func testAgentPollBacksOffWhenNothingRuns() {
        XCTAssertEqual(AgentMonitor.pollInterval(working: 0, idle: 0, pageVisible: true, quietPolls: 9), 3)
        XCTAssertEqual(AgentMonitor.pollInterval(working: 2, idle: 1, pageVisible: false, quietPolls: 0), 10)
        XCTAssertEqual(AgentMonitor.pollInterval(working: 0, idle: 3, pageVisible: false, quietPolls: 0), 30)
        let quiet = (1...8).map { AgentMonitor.pollInterval(working: 0, idle: 0, pageVisible: false, quietPolls: $0) }
        XCTAssertEqual(quiet.first, 20)
        XCTAssertEqual(quiet, quiet.sorted(), "never speeds up while nothing runs")
        XCTAssertEqual(quiet.last, 60)
    }

    func testAgentSummaryCountsWorkingAndShowsRequestedTask() {
        XCTAssertNil(AgentSummary([agent("a", working: false)]))
        let summary = AgentSummary([
            agent("a", working: true, task: "Add an agents page", activity: "Editing ShelfPanel.swift"),
            agent("b", .codex, working: true),
            agent("c", working: false),
        ])
        XCTAssertEqual(summary?.working, 2)
        XCTAssertEqual(summary?.task, "Add an agents page")
        XCTAssertEqual(AgentSummary([agent("b", .t3, working: true, task: "Fix the build")])?.task, "Fix the build")
    }

    func testAgentMonitorPublishesOnlyRealChanges() {
        let monitor = AgentMonitor(defaults: freshDefaults())
        var summaries = 0
        let observation = monitor.$summary.dropFirst().sink { _ in summaries += 1 }
        let first = [agent("a", working: true, activity: "Reading a file")]
        monitor.apply(first, announce: false)
        monitor.apply(first, announce: false)
        XCTAssertEqual(summaries, 1)
        XCTAssertEqual(monitor.summary?.working, 1)
        XCTAssertEqual(AgentMonitor.finished(from: first, to: [agent("a", working: false)]).map(\.id), ["a"])
        XCTAssertEqual(AgentMonitor.finished(from: first, to: []).map(\.id), ["a"])
        XCTAssertTrue(AgentMonitor.finished(from: first, to: first).isEmpty)
        withExtendedLifetime(observation) {}
    }

    func testT3AndItsNativeProviderCountOnce() {
        var provider = agent("codex-native", .codex, working: true)
        provider.nativeSessionID = "native-session"
        var t3 = agent("t3-thread", .t3, working: true)
        t3.nativeSessionID = "native-session"
        let independent = agent("codex-other", .codex, working: true)
        XCTAssertEqual(AgentActivityReader.uniqueSessions([provider, t3, independent]).map(\.id), ["t3-thread", "codex-other"])
    }

    func testAgentMenuBarPresenceIsOptInSoDroppyKeepsOneCleanStatusItem() {
        XCTAssertEqual(AgentMenuBarItem.enabledKey, "settings.agents.menuBarItem")
        XCTAssertFalse(AgentMenuBarItem.enabledByDefault,
                       "agent activity belongs in the island unless the owner explicitly asks for menu-bar presence")
    }

    func testAgentMenuReadsWell() {
        let long = agent("a", working: true, task: String(repeating: "word ", count: 30), activity: "Running a command")
        let title = AgentMenuBarItem.title(for: long)
        XCTAssertTrue(title.hasPrefix("Claude Code \u{00B7} droppy \u{2014} word"))
        XCTAssertTrue(title.hasSuffix("\u{2026}"))
        XCTAssertLessThan(title.count, 80)
        let now = Date(timeIntervalSince1970: 1_800_000_600 + 252)
        XCTAssertEqual(AgentMenuBarItem.subtitle(for: long, now: now), "Running a command \u{00B7} working 4m")
        XCTAssertEqual(AgentMenuBarItem.subtitle(for: agent("b", working: false), now: now), "Idle 4m")
        XCTAssertEqual(AgentMenuBarItem.headline([long, agent("b", working: false)]), "1 working \u{00B7} 1 idle")
        var waiting = agent("w", .t3, working: true)
        waiting.waitingFor = "needs your approval"
        XCTAssertEqual(AgentMenuBarItem.headline([waiting, agent("b", working: false)]), "1 needs you \u{00B7} 1 working \u{00B7} 1 idle")
    }

    func testPillMakesRoomForAWorkingAgent() {
        let store = DroppyStore(defaults: freshDefaults())
        store.notes = []
        let plain = store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false)
        let plainStandard = store.compactExtraWidth(hasPhysicalNotch: false, isPlaying: false)
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false, agentsWorking: true), 200,
                       "working agents are compact icons and a count, not a task-length text wing")
        XCTAssertGreaterThan(store.compactExtraWidth(hasPhysicalNotch: false, isPlaying: false, agentsWorking: true), plainStandard)
        XCTAssertGreaterThan(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false, agentsWorking: true), plain)
        // Agents lead the pill (NotchAgent pass 2); music moves to the right wing,
        // so working agents keep the same compact allowance while music plays.
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: true, agentsWorking: true),
                       store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false, agentsWorking: true))
        // A waiting approval outranks everything, Live Activities included.
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: false, isPlaying: true, isLive: true, approvalPending: true), 320)
    }

    func testT3CodeRunsAreReadWithoutTouchingItsDatabase() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("droppy-t3-\(UUID().uuidString)", isDirectory: true)
        let folder = home.appendingPathComponent(".t3/userdata", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let database = folder.appendingPathComponent("statev2.sqlite")

        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func stamp(_ minutesAgo: Double) -> String { formatter.string(from: now.addingTimeInterval(-minutesAgo * 60)) }
        let setup = """
        CREATE TABLE orchestration_v2_projection_messages (run_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, status TEXT, provider TEXT, requested_at TEXT, completed_at TEXT);
        INSERT INTO projection_projects VALUES ('p1', 'chalktutor', '/Users/x/chalktutor');
        INSERT INTO orchestration_v2_projection_threads VALUES ('t1', 'p1', 'Fix the login form', '\(stamp(90))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t2', 'p1', 'Old finished thread', '\(stamp(300))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t3', NULL, 'Just finished', '\(stamp(40))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t4', 'p1', 'Deleted', '\(stamp(40))', '\(stamp(1))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r1', 't1', 'completed', 'opencode', '\(stamp(60))', '\(stamp(55))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r2', 't1', 'running', 'claudeAgent_proxy', '\(stamp(3))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r3', 't2', 'completed', 'opencode', '\(stamp(200))', '\(stamp(190))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r4', 't3', 'completed', 'opencode', '\(stamp(9))', '\(stamp(2))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r5', 't4', 'running', 'opencode', '\(stamp(2))', NULL);
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, setup]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let before = try Data(contentsOf: database)

        let reader = AgentActivityReader(home: home, isAlive: { _ in false })
        let sessions = await reader.sessions(now: now)
        XCTAssertEqual(sessions.map(\.id), ["t3-t1", "t3-t3"], "working first; the stale and deleted threads are left out")
        XCTAssertEqual(sessions[0].tool, .t3)
        XCTAssertTrue(sessions[0].isWorking)
        XCTAssertEqual(sessions[0].project, "chalktutor")
        XCTAssertEqual(sessions[0].task, "Fix the login form")
        XCTAssertEqual(sessions[0].activity, "Via Claude")
        XCTAssertFalse(sessions[1].isWorking)
        XCTAssertEqual(sessions[1].project, "T3 Code")

        // Read-only: same bytes, and no journal, WAL or shared-memory file beside it.
        XCTAssertEqual(try Data(contentsOf: database), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["statev2.sqlite"])
    }

    func testT3LiveRunsSayWhatTheyAreDoingAndWhenTheyWaitOnYou() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("t3-live-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".t3/userdata", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = folder.appendingPathComponent("statev2.sqlite")
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = { (ago: TimeInterval) in formatter.string(from: now.addingTimeInterval(-ago)) }
        let setup = """
        CREATE TABLE orchestration_v2_projection_messages (run_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, status TEXT, provider TEXT, requested_at TEXT, completed_at TEXT);
        CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, run_id TEXT, ordinal INTEGER, type TEXT, status TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, kind TEXT, status TEXT, created_at TEXT);
        INSERT INTO projection_projects VALUES ('p1', 'shop', '/Users/x/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('t1', 'p1', 'Fix checkout', '\(stamp(600))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t2', 'p1', 'Ship it', '\(stamp(600))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t3', 'p1', 'Gone quiet', '\(stamp(3000))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r1', 't1', 'running', 'codex', '\(stamp(300))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r2', 't2', 'running', 'claudeAgent', '\(stamp(300))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r3', 't3', 'running', 'claudeAgent', '\(stamp(2400))', NULL);
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t1', 'r1', 1, 'command_execution', 'completed', '\(stamp(200))', '{"input":"ls"}');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t1', 'r1', 2, 'file_change', 'running', '\(stamp(20))', '{"changes":[{"operation":"update","path":"/Users/x/shop/cart.ts"}]}');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t1', 'r1', 3, 'todo_list', 'running', '\(stamp(10))', '{}');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t2', 'r2', 1, 'reasoning', 'completed', '\(stamp(100))', '{}');
        INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('t2', 'command', 'pending', '\(stamp(90))');
        INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('t1', 'command', 'pending', '\(stamp(5000))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t3', 'r3', 1, 'reasoning', 'completed', '\(stamp(1800))', '{}');
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, setup]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let sessions = await AgentActivityReader(home: home, isAlive: { _ in false }).sessions(now: now)
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        let editing = try XCTUnwrap(byID["t3-t1"])
        XCTAssertEqual(editing.activity, "Editing cart.ts", "the running step, not the todo list that never finishes")
        XCTAssertNil(editing.waitingFor, "a request from before this run doesn't count")
        XCTAssertEqual(try XCTUnwrap(byID["t3-t2"]).waitingFor, "needs your approval")

        let rows = AgentBoard.rows(sessions: sessions, hook: [:], pending: [], now: now)
        let state = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.state) })
        XCTAssertEqual(state["t3-t1"], .running)
        XCTAssertEqual(state["t3-t2"], .waiting)
        XCTAssertEqual(state["t3-t3"], .stuck, "nothing new for half an hour")
    }

    func testClaudeCodexAndT3ExtractRecentStepsAndRedactedReplies() async throws {
        let home = try agentHome()
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = { (ago: TimeInterval) in formatter.string(from: now.addingTimeInterval(-ago)) }

        try writeClaudeSession(home: home, pid: 10, id: "c1", status: "busy", startedAt: now.addingTimeInterval(-600), since: now.addingTimeInterval(-20))
        try writeLines([
            ["type": "user", "timestamp": stamp(500), "message": ["content": "Fix auth flow"]],
            ["type": "assistant", "timestamp": stamp(300), "message": ["content": [["type": "tool_use", "name": "Read", "input": ["file_path": "/r/Auth.swift"]]]]],
            ["type": "assistant", "timestamp": stamp(200), "message": ["content": [["type": "tool_use", "name": "Edit", "input": ["file_path": "/r/Auth.swift"]]]]],
            ["type": "assistant", "timestamp": stamp(100), "message": ["content": [["type": "tool_use", "name": "Bash", "input": ["command": "swift test"]]]]],
            ["type": "assistant", "timestamp": stamp(20), "message": ["content": [["type": "text", "text": "Updated Auth.swift; rotated Bearer ghp_1234567890abcdef1234567890abcdef1234."]]]],
        ], to: home.appendingPathComponent(".claude/projects/-Users-x-my-app/c1.jsonl"))

        let parts = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let codexDir = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
        try writeLines([
            ["type": "session_meta", "timestamp": stamp(400), "payload": ["cwd": "/Users/x/proj", "timestamp": stamp(400)]],
            ["type": "response_item", "timestamp": stamp(350), "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "Check status"]]]],
            ["type": "response_item", "timestamp": stamp(200), "payload": ["type": "function_call", "name": "exec_command", "arguments": #"{"cmd":"git status"}"#]],
            ["type": "event_msg", "timestamp": stamp(40), "payload": ["type": "agent_message", "message": "Repository is clean with token sk-proj-1234567890abcdef1234567890."]],
            ["type": "event_msg", "timestamp": stamp(30), "payload": ["type": "task_complete"]],
        ], to: codexDir.appendingPathComponent("rollout-steps.jsonl"))

        let sessions = await AgentActivityReader(home: home, isAlive: { _ in true }).sessions(now: now)
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        let claude = try XCTUnwrap(byID["claude-c1"])
        XCTAssertEqual(claude.recentSteps.map(\.kind), [.prompt, .read, .edit, .ran])
        XCTAssertEqual(claude.recentSteps.map(\.text), ["You asked: Fix auth flow", "Read Auth.swift", "Edited Auth.swift", "Ran swift test"])
        let claudeReply = try XCTUnwrap(claude.lastReply)
        XCTAssertFalse(claudeReply.contains("ghp_1234567890"))
        XCTAssertTrue(claudeReply.contains("Updated Auth.swift"))

        let codex = try XCTUnwrap(byID["codex-rollout-steps"])
        XCTAssertEqual(codex.recentSteps.map(\.text), ["You asked: Check status", "Ran git status"])
        let codexReply = try XCTUnwrap(codex.lastReply)
        XCTAssertFalse(codexReply.contains("1234567890abcdef"))
        XCTAssertTrue(codexReply.contains("Repository is clean"))
    }

    // MARK: 2026-11-17 evening — dead Settings controls audit

    /// Every control we kept for parity is classified once, with an honest
    /// reason and a pointer to the reader (or the absence of one).
    func testDeadControlAuditIsCompleteAndLabelled() throws {
        XCTAssertEqual(Set(SettingsControlAudit.controls.map(\.id)).count, SettingsControlAudit.controls.count)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/DroppyApp")
        let names = Set((try FileManager.default.subpathsOfDirectory(atPath: root.path)).map { ($0 as NSString).lastPathComponent })
        for control in SettingsControlAudit.controls {
            XCTAssertFalse(control.reason.isEmpty, "\(control.id) needs a one-line reason")
            XCTAssertFalse(control.evidence.isEmpty, "\(control.id) needs a reader/absence citation")
            // An evidence line that names a renamed file is worse than none:
            // it sends the next reader looking for a reader that isn't there.
            let pattern = try NSRegularExpression(pattern: #"([A-Za-z0-9_]+\.swift)"#)
            for match in pattern.matches(in: control.evidence, range: NSRange(control.evidence.startIndex..., in: control.evidence)) {
                guard let range = Range(match.range(at: 1), in: control.evidence) else { continue }
                XCTAssertTrue(names.contains(String(control.evidence[range])),
                              "\(control.id) cites a file that is not in the tree: \(control.evidence[range])")
            }
        }
        // The two pages still coming later each carry a "Coming later" notice
        // that names the missing API and says it isn't in the build.
        let notices = [ComingLater.lockScreen, ComingLater.audioControl]
        for notice in notices {
            XCTAssertEqual(notice.title, "Coming later")
            XCTAssertTrue(notice.detail.localizedCaseInsensitiveContains("build"))
            XCTAssertTrue(notice.detail.localizedCaseInsensitiveContains("yet"))
        }
    }

    /// The lock screen page stays Coming later, while the inert master switch
    /// stays out of the toolbar rather than looking like a broken control.
    func testLockScreenControlsStayComingLaterWithoutAnInertToolbarSwitch() {
        XCTAssertEqual(SettingsControlAudit.state(for: "lockScreen.controls"), .comingLater)
        XCTAssertNil(SettingsControlAudit.state(for: "lockScreen.toolbar"))
        XCTAssertTrue(ComingLater.lockScreen.detail.contains("SkyLight"))
        let defaults = freshDefaults()
        for key in ["lock.highAlert", "lock.artwork", "lock.awake", "lock.screensaver", "settings.lock.enabled"] {
            XCTAssertNil(defaults.object(forKey: key), "\(key) has no reader and no stored value")
        }
    }

    /// dd8f864 made the system-output part real on BOTH surfaces. The footnote
    /// must not claim the whole page is dead while "Use" buttons switch output.
    func testAudioControlWorksForOutputAndIsComingLaterOnlyForApps() {
        XCTAssertEqual(SettingsControlAudit.state(for: "audioControl.systemOutput"), .works)
        XCTAssertEqual(SettingsControlAudit.state(for: "audioControl.perApp"), .comingLater)
        XCTAssertTrue(SettingsControlAudit.audioDetailAdmitsSystemOutputWorks,
                      "the footnote must acknowledge the working system output")
        let evidence = SettingsControlAudit.controls.first { $0.id == "audioControl.systemOutput" }?.evidence ?? ""
        XCTAssertTrue(evidence.contains("AudioControlDetail"))
        XCTAssertTrue(evidence.contains("DropletDetailSheet"), "pane and sheet share the one working view")
    }

    /// Wi-Fi network names are implemented: WifiReader supplies the read and
    /// the audit must not keep claiming no reader exists. The card's states
    /// are only a name, or the honest permission prompt.
    func testWiFiNameStatusTextMapsHonestly() {
        XCTAssertEqual(WiFiNameStatus.text(for: .needsLocationAccess),
                       "Location access needed to read the network name")
        XCTAssertEqual(WiFiNameStatus.text(for: .showingName("Studio")), "Studio")
        XCTAssertEqual(SettingsControlAudit.state(for: "wifiNetworkNames"), .works)
        let record = SettingsControlAudit.controls.first { $0.id == "wifiNetworkNames" }
        XCTAssertTrue(record?.evidence.contains("WifiReader") == true)
        XCTAssertTrue(record?.evidence.contains("NSLocationWhenInUseUsageDescription") == true)
    }
}
