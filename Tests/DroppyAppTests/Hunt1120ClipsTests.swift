import AppKit
import XCTest
@testable import DroppyApp

/// Regressions from the 2026-11-20 Clips/clipboard source audit.
/// Only isolated preference domains, named pasteboards and temporary folders.
@MainActor
final class Hunt1120ClipsTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func service(defaults: UserDefaults, capMB: Int? = nil) -> ClipboardService {
        if let capMB { defaults.set(capMB, forKey: ClipboardService.sizeCapKey) }
        return ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
    }

    // MARK: - H-CLIPS-1: a full history must not eat its own import

    /// Imports are appended behind the history, which is also where `trim()`
    /// removes from. With the limit already reached, every imported clip was
    /// trimmed on arrival while the older clips stayed — "Imported N clips"
    /// was a lie and a manual import or a sync merge kept nothing.
    func testImportKeepsClipsWhenHistoryIsFull() {
        let defaults = TestDefaults.make().defaults
        defaults.set(3, forKey: SettingsKey.historyLimit)
        let clipboard = service(defaults: defaults)
        clipboard.recordCapture(.init(type: .all, text: "oldest", date: Date(timeIntervalSince1970: 100)))
        clipboard.recordCapture(.init(type: .all, text: "middle", date: Date(timeIntervalSince1970: 200)))
        clipboard.recordCapture(.init(type: .all, text: "newest", date: Date(timeIntervalSince1970: 300)))
        XCTAssertEqual(clipboard.items.map(\.text), ["newest", "middle", "oldest"])

        let added = clipboard.importTexts(["imported-a", "imported-b"], date: Date(timeIntervalSince1970: 400))
        XCTAssertEqual(added, 2, "the import reports what it added")
        XCTAssertEqual(clipboard.items.map(\.text), ["newest", "imported-a", "imported-b"],
                       "the imports survive; the genuinely oldest clips make room")
    }

    /// The same defect through the real sync path: a peer's clip was marked as
    /// seen (so it would never be offered again) and then immediately trimmed,
    /// losing it for good whenever the local history was at its limit.
    func testSyncMergeKeepsPeerClipWhenHistoryIsFull() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ClipboardSync.enabledKey)
        defaults.set(2, forKey: SettingsKey.historyLimit)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppySyncFull-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let sync = ClipboardSync(folder: folder, defaults: defaults)
        let clipboard = service(defaults: defaults)
        clipboard.recordCapture(.init(type: .all, text: "local-old", date: Date(timeIntervalSince1970: 100)))
        clipboard.recordCapture(.init(type: .all, text: "local-new", date: Date(timeIntervalSince1970: 200)))

        let peer = folder.appendingPathComponent("PEER.json")
        let shared = ClipboardSync.SharedClip(text: "from peer", date: Date(timeIntervalSince1970: 300))
        try JSONEncoder().encode([shared]).write(to: peer)

        await sync.mergeOthers(into: clipboard)?.value
        XCTAssertEqual(clipboard.items.map(\.text), ["local-new", "from peer"],
                       "the merge survives the history limit and evicts the older local clip")
        // A second merge must not re-offer the clip now that it is saved.
        await sync.mergeOthers(into: clipboard)?.value
        XCTAssertEqual(clipboard.items.filter { $0.text == "from peer" }.count, 1)
    }

    // MARK: - H-CLIPS-2: the display-time cap pass must keep the newcomer

    /// A single clip larger than the cap survives its own capture by design.
    /// Reading history for display schedules a rate-limited second cap pass;
    /// that pass had no protection and deleted the clip the first one kept —
    /// as soon as the user opened Clips, their just-copied image was gone (and
    /// its cached PNG was deleted with it).
    func testDisplayTimeSizeCapKeepsTheOversizedNewcomer() async throws {
        let defaults = TestDefaults.make().defaults
        let clipboard = service(defaults: defaults, capMB: 1)
        let oversized = ClipboardItem(type: .all, text: String(repeating: "H", count: 2 * 1024 * 1024), date: Date())
        clipboard.recordCapture(oversized)
        XCTAssertEqual(clipboard.items.map(\.id), [oversized.id], "capture keeps the newcomer")

        _ = clipboard.filteredItems // what the Clips page reads; schedules the display pass
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(clipboard.items.map(\.id), [oversized.id],
                       "opening Clips must not evict the clip the capture kept")
    }

    /// With the cap raised after the fact, the display pass still trims the old
    /// clips to make room, but never the most recent arrival — even when that
    /// arrival alone is over the cap.
    func testDisplayTimeSizeCapEvictsOldClipsButKeepsTheNewcomer() async throws {
        let defaults = TestDefaults.make().defaults
        let clipboard = service(defaults: defaults, capMB: 0) // cap off while capturing
        clipboard.recordCapture(.init(type: .all, text: String(repeating: "o", count: 400 * 1024),
                                      date: Date(timeIntervalSince1970: 100)))
        clipboard.recordCapture(.init(type: .all, text: String(repeating: "H", count: 2 * 1024 * 1024),
                                      date: Date(timeIntervalSince1970: 200)))
        XCTAssertEqual(clipboard.items.count, 2)
        defaults.set(1, forKey: ClipboardService.sizeCapKey)

        _ = clipboard.filteredItems
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(clipboard.items.map { String($0.text.first!) }, ["H"],
                       "the old clip goes, the oversized newest clip stays")
    }
}
