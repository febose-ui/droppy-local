import AppKit
import XCTest
@testable import DroppyApp

/// Pass 3 fresh-eyes regressions for Clips/clipboard persistence. Only isolated
/// preference domains, named pasteboards and temporary files are used.
@MainActor
final class Pass3RegClipsTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func service(_ defaults: UserDefaults) -> ClipboardService {
        ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
    }

    private func tempFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Pass3Clips-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("dropped.txt")
        try Data("hello".utf8).write(to: url)
        return url
    }

    /// Imports sit at the tail of `items` but carry the newest dates. A later
    /// file drop used to trim from the tail and eat the imported batch while a
    /// genuinely older clip survived. Eviction is by date now.
    func testLaterFileDropKeepsTheImportedBatchAndEvictsTheOldestClip() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(3, forKey: SettingsKey.historyLimit)
        let clipboard = service(defaults)
        clipboard.recordCapture(.init(type: .all, text: "oldest", date: Date(timeIntervalSince1970: 100)))
        clipboard.recordCapture(.init(type: .all, text: "middle", date: Date(timeIntervalSince1970: 200)))
        clipboard.recordCapture(.init(type: .all, text: "newest", date: Date(timeIntervalSince1970: 300)))
        XCTAssertEqual(clipboard.importTexts(["imported-a", "imported-b"], date: Date(timeIntervalSince1970: 400)), 2)
        XCTAssertEqual(clipboard.items.map(\.text), ["newest", "imported-a", "imported-b"])

        clipboard.addFiles([try tempFile()])

        XCTAssertTrue(clipboard.items.contains { $0.text == "imported-a" }, "the imported batch survives a later drop")
        XCTAssertTrue(clipboard.items.contains { $0.text == "imported-b" }, "both imported clips survive")
        XCTAssertFalse(clipboard.items.contains { $0.text == "newest" }, "the genuinely oldest clip makes room")
        XCTAssertEqual(clipboard.items.count, 3)
    }

    /// A file clip and a text clip of the same path are different content. An
    /// import used to skip the text clip because it deduped on `text` alone.
    func testImportDoesNotSwallowATextClipWhoseTextIsAFilePath() {
        let defaults = TestDefaults.make().defaults
        let clipboard = service(defaults)
        let path = "/tmp/pass3-report.pdf"
        clipboard.addItem(ClipboardItem(type: .files, text: path, detail: "Added file"))

        XCTAssertEqual(clipboard.importTexts([path]), 1, "the text clip is distinct from the file entry")
        XCTAssertEqual(clipboard.items.count, 2)
        XCTAssertEqual(Set(clipboard.items.map(\.type)), [.files, .all])
    }

    /// A genuine import or sync of a string that happens to match an old demo
    /// seed was deleted on relaunch: the filter matched on text alone. The
    /// legacy seeds are matched by their exact (detail, text) pair now.
    func testImportedOrSyncedDemoTextSurvivesRelaunch() throws {
        let (_, defaults) = TestDefaults.make()
        let demo = "Physics Chapter 4: Electric Potential and Capacitance"
        let imported = ClipboardItem(type: .all, text: demo, detail: "Imported from Maccy", date: Date())
        let synced = ClipboardItem(type: .all, text: "https://droppy.design/island-spec.pdf", detail: "From another Mac", date: Date())
        defaults.set(try JSONEncoder().encode([imported, synced]), forKey: "droppy.clipboard.v1")

        let reloaded = service(defaults)
        XCTAssertEqual(Set(reloaded.items.map(\.text)), Set([demo, "https://droppy.design/island-spec.pdf"]))
    }

    /// A real copy of the same text (detail "Copied text") and a pinned demo
    /// clip must still survive, as before.
    func testCopiedAndPinnedDemoTextsStillSurvive() throws {
        let (_, defaults) = TestDefaults.make()
        let copied = ClipboardItem(type: .all, text: "git checkout -b feature/droppy-island", detail: "Copied text", date: Date())
        let pinned = ClipboardItem(type: .code, text: "Physics Chapter 4: Electric Potential and Capacitance",
                                   detail: "Study notes", date: Date(), isPinned: true)
        defaults.set(try JSONEncoder().encode([copied, pinned]), forKey: "droppy.clipboard.v1")

        let reloaded = service(defaults)
        XCTAssertEqual(Set(reloaded.items.map(\.text)), Set([copied.text, pinned.text]))
    }
}
