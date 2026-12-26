import AppKit
import Combine
import CoreAudio
import XCTest
@testable import DroppyApp

@MainActor
extension SettingsTests {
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

    func testImportRejectsOversizedFileBeforeReading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"settings.export.version":1,"settings.a":"value"}"#.utf8).write(to: url)
        XCTAssertThrowsError(try SettingsTransfer.importSettings(from: url, defaults: freshDefaults(), maxBytes: 16))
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

    func testKeyComboRoundTripsAndDisplays() {
        let combo = KeyCombo(keyCode: 49, modifiers: 2048 | 512) // Space with option and shift
        XCTAssertEqual(KeyCombo(stored: combo.stored), combo)
        XCTAssertEqual(combo.display, "⌥ ⇧ Space")
        XCTAssertNil(KeyCombo(stored: "nonsense"))
    }

    func testClearedShortcutDoesNotFallBackToItsDefault() {
        let defaults = freshDefaults("shortcuts-clear")
        let center = ShortcutCenter(defaults: defaults)
        XCTAssertNotNil(center.combos[.toggleIsland])
        center.suspend() // keep this test off the real hot key table
        center.set(nil, for: .toggleIsland)
        XCTAssertNil(center.combos[.toggleIsland])
        XCTAssertNil(ShortcutCenter.load(from: defaults)[.toggleIsland])
    }

    func testGivingAComboToAnotherActionTakesItFromTheFirst() {
        let center = ShortcutCenter(defaults: freshDefaults("shortcuts-move"))
        center.suspend()
        let taken = center.combos[.toggleIsland]!
        center.set(taken, for: .openClipboard)
        XCTAssertEqual(center.combos[.openClipboard], taken)
        XCTAssertNil(center.combos[.toggleIsland])
    }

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
}
