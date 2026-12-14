import AppKit
import XCTest
@testable import DroppyApp

/// F2 — Clips storage cap with oldest-first cleanup (Step 2 feature plan).
/// Follows the ClipsAuditTests fixtures: isolated defaults, a named pasteboard
/// that is never the owner's, and real temporary image files for byte counts.
@MainActor
final class ClipsFeatureTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func makeService(capMB: Int?, images: URL? = nil) -> (ClipboardService, UserDefaults) {
        let defaults = TestDefaults.make().defaults
        if let capMB { defaults.set(capMB, forKey: ClipboardService.sizeCapKey) }
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard(), imagesDirectory: images)
        return (service, defaults)
    }

    private func makeImagesFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppySizeCapImages-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    @discardableResult
    private func writeImage(_ name: String, bytes: Int, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(repeating: 0x61, count: bytes).write(to: url)
        return url
    }

    /// A text clip of an exact byte size, tagged by a single repeated character
    /// so a test can tell clips apart without reading their contents.
    private func textClip(_ mark: Character, bytes: Int, date: Date, pinned: Bool = false) -> ClipboardItem {
        ClipboardItem(type: .all, text: String(repeating: mark, count: bytes), date: date, isPinned: pinned)
    }

    // MARK: - Cap behaviour

    /// Capture-time enforcement: after the largest clip arrives, the oldest
    /// unpinned clip is the one that goes.
    func testSizeCapEvictsOldestFirstAtCaptureTime() {
        let (service, _) = makeService(capMB: 1)
        let now = Date()
        service.recordCapture(textClip("1", bytes: 400 * 1024, date: now.addingTimeInterval(-300)))
        service.recordCapture(textClip("2", bytes: 400 * 1024, date: now.addingTimeInterval(-200)))
        service.recordCapture(textClip("3", bytes: 400 * 1024, date: now.addingTimeInterval(-100)))
        XCTAssertEqual(service.items.map { String($0.text.first!) }.sorted(), ["2", "3"],
                       "the oldest clip is evicted first; the two newest stay under the cap")
    }

    /// The cap also rides the existing 60 s display-time prune pass: add clips
    /// while the cap is off, switch it on, then read history like the Clips page.
    func testSizeCapEvictsOldestFirstOnDisplayTimePass() async throws {
        let (service, defaults) = makeService(capMB: 0)
        let now = Date()
        service.recordCapture(textClip("1", bytes: 400 * 1024, date: now.addingTimeInterval(-300)))
        service.recordCapture(textClip("2", bytes: 400 * 1024, date: now.addingTimeInterval(-200)))
        service.recordCapture(textClip("3", bytes: 400 * 1024, date: now.addingTimeInterval(-100)))
        XCTAssertEqual(service.items.count, 3, "with the cap off nothing is evicted at capture")

        defaults.set(1, forKey: ClipboardService.sizeCapKey)
        _ = service.filteredItems // schedules the rate-limited prune + capped follow-on
        for _ in 0..<300 where service.items.count > 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.items.map { String($0.text.first!) }.sorted(), ["2", "3"])
    }

    /// Pinned clips are exempt even when they are the oldest thing in history.
    func testPinnedClipsAreExemptFromSizeCap() {
        let (service, _) = makeService(capMB: 1)
        let now = Date()
        service.recordCapture(textClip("p", bytes: 400 * 1024, date: now.addingTimeInterval(-300), pinned: true))
        service.recordCapture(textClip("2", bytes: 400 * 1024, date: now.addingTimeInterval(-200)))
        service.recordCapture(textClip("3", bytes: 400 * 1024, date: now.addingTimeInterval(-100)))
        XCTAssertEqual(service.items.map { String($0.text.first!) }.sorted(), ["3", "p"],
                       "the pinned clip survives although it is the oldest")
    }

    /// A single clip larger than the cap must not evict itself on its own arrival.
    func testSingleOversizedNewestClipSurvivesItsOwnCapture() {
        let (service, _) = makeService(capMB: 1)
        let now = Date()
        service.recordCapture(textClip("s", bytes: 10 * 1024, date: now.addingTimeInterval(-10)))
        service.recordCapture(textClip("H", bytes: 2 * 1024 * 1024, date: now))
        XCTAssertEqual(service.items.map { String($0.text.first!) }, ["H"],
                       "the newcomer stays even though it alone exceeds the cap; older clips go")
    }

    /// 0 is the finite safety backstop, independent of the entry-count limit.
    func testZeroCapUsesHardSafetyBackstop() {
        let (service, _) = makeService(capMB: 0)
        XCTAssertEqual(service.sizeCapMB, 0)
        XCTAssertEqual(service.sizeCapBytes, Int64(ClipboardService.absoluteMaximumSizeCapMB) * 1_024 * 1_024)
        let now = Date()
        for index in 0..<4 {
            service.recordCapture(textClip(Character("\(index)"), bytes: 2 * 1024 * 1024,
                                           date: now.addingTimeInterval(Double(-index))))
        }
        XCTAssertEqual(service.items.count, 4, "small histories stay below the hard safety backstop")
    }

    /// Evicting a copied image must delete the cached file under ClipImages,
    /// using the same `deleteOwnImage` path as the other prune hooks.
    func testEvictedImageClipDeletesItsCachedImageFile() throws {
        let images = try makeImagesFolder()
        let (service, _) = makeService(capMB: 1, images: images)
        let now = Date()
        let oldFile = try writeImage("old.png", bytes: 600 * 1024, in: images)
        service.recordCapture(ClipboardItem(type: .images, text: oldFile.path,
                                            detail: ClipboardService.copiedImageDetail,
                                            date: now.addingTimeInterval(-100)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldFile.path))

        let newFile = try writeImage("new.png", bytes: 600 * 1024, in: images)
        service.recordCapture(ClipboardItem(type: .images, text: newFile.path,
                                            detail: ClipboardService.copiedImageDetail, date: now))
        XCTAssertEqual(service.items.map(\.text), [newFile.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path),
                       "the evicted clip's cached image is deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: newFile.path),
                      "the surviving clip's image stays")
    }

    // MARK: - Settings wiring

    /// The Clipboard pane owns a stepper bound to the exact key the service
    /// reads, and the value it writes is the value enforced. Source wiring is
    /// checked headlessly so the owner's `.droppy` defaults are never touched;
    /// the pane's visual render is covered by DROPPY_SETTINGS_REVIEW=clipboard.
    func testSizeCapKeyIsWiredIntoTheClipboardPane() throws {
        XCTAssertEqual(ClipboardService.sizeCapKey, "settings.clipboard.sizeCapMB")
        XCTAssertEqual(ClipboardService.defaultSizeCapMB, 50)

        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var paneSource = ""
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("Sources/DroppyApp/Views/Settings/SettingsClipboardPane.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                paneSource = try String(contentsOf: candidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(paneSource.isEmpty, "clipboard pane source not found above \(#filePath)")
        XCTAssertTrue(paneSource.contains("Size cap"), "the pane draws the Size cap row")
        XCTAssertTrue(paneSource.contains("ClipboardService.sizeCapKey"), "the row binds the exact key the service reads")
        XCTAssertTrue(paneSource.contains("Stepper"), "the cap is a small stepper like the pane's other controls")

        let defaults = TestDefaults.make().defaults
        defaults.set(17, forKey: ClipboardService.sizeCapKey)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertEqual(service.sizeCapMB, 17, "the value the pane writes is the value the service enforces")
    }
}
