import XCTest
@testable import DroppyApp

@MainActor
final class SettingsWiringTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUp() {
        super.setUp()
        suiteName = "DroppyTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DroppySync-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    func testImportParsesJSONStringsObjectsAndPlainText() {
        XCTAssertEqual(ClipboardService.parseImport(Data(#"["a", " b ", ""]"#.utf8)), ["a", "b"])
        XCTAssertEqual(ClipboardService.parseImport(Data(#"[{"text":"one"},{"content":"two"},{"other":1}]"#.utf8)), ["one", "two"])
        XCTAssertEqual(ClipboardService.parseImport(Data(#"{"items":[{"string":"x"}]}"#.utf8)), ["x"])
        XCTAssertEqual(ClipboardService.parseImport(Data("first\nline\n\nsecond\r\n\r\n\n".utf8)), ["first\nline", "second"])
    }

    func testImportSkipsSavedClipsAndGoesBehindHistory() {
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults)
        clipboard.addItem(ClipboardItem(type: .all, text: "kept"))
        XCTAssertEqual(clipboard.importTexts(["kept", "new", "new"]), 1)
        XCTAssertEqual(clipboard.items.map(\.text), ["kept", "new"])
        XCTAssertEqual(clipboard.importTexts(["new"]), 0)
    }

    func testSyncSharesOnlyTextAndMergesOtherMacsOnce() throws {
        let items = [
            ClipboardItem(type: .all, text: "hello"),
            ClipboardItem(type: .files, text: "/tmp/file.txt"),
            ClipboardItem(type: .code, text: "func x()"),
        ]
        XCTAssertEqual(ClipboardSync.shareable(items).map(\.text), ["hello", "func x()"])

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let other = [ClipboardSync.SharedClip(text: "from other", date: Date(timeIntervalSince1970: 100))]
        try JSONEncoder().encode(other).write(to: folder.appendingPathComponent("OTHER.json"))
        try JSONEncoder().encode([ClipboardSync.SharedClip(text: "mine", date: Date())]).write(to: folder.appendingPathComponent("ME.json"))

        let (first, merged) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: [:])
        XCTAssertEqual(first.map(\.text), ["from other"])
        let (second, _) = ClipboardSync.readOthers(in: folder, excluding: "ME.json", mergedUpTo: merged)
        XCTAssertTrue(second.isEmpty, "a clip merged once must not come back after it is deleted here")
    }

    func testSyncIsOffUnlessSwitchedOnUnderItsNewKey() {
        let sync = ClipboardSync(folder: folder, defaults: defaults)
        defaults.set(true, forKey: "settings.clipboard.sync")
        XCTAssertFalse(sync.isEnabled)
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        XCTAssertTrue(sync.isEnabled)
        XCTAssertEqual(sync.machineID, sync.machineID)
    }

    func testLRCParsingAndLineLookup() {
        let lines = LyricsService.parseLRC("""
        [ar:Someone]
        [00:01.50]First
        [00:05.00][00:20.00]Chorus
        [00:10.25]
        """)
        XCTAssertEqual(lines.map(\.time), [1.5, 5, 10.25, 20])
        XCTAssertNil(LyricsService.line(in: lines, at: 1))
        XCTAssertEqual(LyricsService.line(in: lines, at: 2), "First")
        XCTAssertEqual(LyricsService.line(in: lines, at: 7), "Chorus")
        XCTAssertNil(LyricsService.line(in: lines, at: 11), "an empty tag is an instrumental gap")
        XCTAssertEqual(LyricsService.line(in: lines, at: 25), "Chorus")
    }

    func testStoreOnlyOffersWhatThisBuildHas() {
        func availability(_ name: String) -> DropletItem.Availability? {
            DropletCatalog.all.first { $0.name == name }?.availability
        }
        XCTAssertEqual(availability("Agents"), .page(.agents))
        XCTAssertEqual(availability("Converter"), .pane(.converter))
        XCTAssertEqual(availability("Weather"), .unavailable)
        if case .toggle(let key, _)? = availability("Lyrics") {
            XCTAssertEqual(key, LyricsService.enabledKey)
        } else {
            XCTFail("Lyrics should be a real install")
        }
    }
}
