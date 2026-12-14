import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class ClipboardCaptureTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func waitForCaptures(_ service: ClipboardService) async throws {
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.pendingCaptures, 0)
    }

    private func tiff() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(bitmap.bitmapData!, 0, bitmap.bytesPerRow * bitmap.pixelsHigh)
        return try XCTUnwrap(bitmap.tiffRepresentation)
    }

    func testTIFFCaptureBecomesPNGAndDeduplicatesByContents() async throws {
        let board = NSPasteboard(name: .init("DroppyCapture-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let image = try tiff()
        board.clearContents(); board.setData(image, forType: .tiff)
        service.checkPasteboard()
        try await waitForCaptures(service)
        let first = try XCTUnwrap(service.items.first)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: first.text).deletingLastPathComponent()) }
        XCTAssertEqual(first.type, .images)
        XCTAssertEqual(first.detail, ClipboardService.copiedImageDetail)
        XCTAssertEqual(Array(try Data(contentsOf: URL(fileURLWithPath: first.text)).prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
        board.clearContents(); board.setData(image, forType: .tiff)
        service.checkPasteboard()
        try await waitForCaptures(service)
        XCTAssertEqual(service.items.count, 1)
        XCTAssertEqual(service.items.first?.text, first.text)
        XCTAssertEqual(service.items.first?.id, first.id)
    }

    func testClearInvalidatesAnAlreadyQueuedCapture() async throws {
        let board = NSPasteboard(name: .init("DroppyCapture-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        board.clearContents(); board.setString("queued fixture", forType: .string)
        service.checkPasteboard()
        XCTAssertEqual(service.pendingCaptures, 1)
        service.clearAll()
        try await waitForCaptures(service)
        XCTAssertTrue(service.items.isEmpty)
    }

    func testRemovingAClipCancelsItsPendingRepeat() async throws {
        let board = NSPasteboard(name: .init("DroppyCapture-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let clip = ClipboardItem(type: .all, text: "repeat fixture")
        service.recordCapture(clip)
        board.clearContents(); board.setString(clip.text, forType: .string)
        service.checkPasteboard()
        service.removeItem(clip)
        try await waitForCaptures(service)
        XCTAssertTrue(service.items.isEmpty)
    }

    func testPasswordMarkerIsRejectedByTheWorker() async throws {
        let board = NSPasteboard(name: .init("DroppyCapture-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        board.clearContents()
        board.setString("sensitive fixture", forType: .string)
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        service.checkPasteboard()
        try await waitForCaptures(service)
        XCTAssertTrue(service.items.isEmpty)
    }

    func testRemovingImageCannotDeleteFromASiblingWithTheSamePathPrefix() async throws {
        let board = NSPasteboard(name: .init("DroppyCapture-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        board.clearContents(); board.setData(try tiff(), forType: .tiff)
        service.checkPasteboard()
        try await waitForCaptures(service)
        let image = try XCTUnwrap(service.items.first)
        let cache = URL(fileURLWithPath: image.text).deletingLastPathComponent()
        let sibling = URL(fileURLWithPath: cache.path + "-unrelated")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: cache)
            try? FileManager.default.removeItem(at: sibling)
        }
        let file = sibling.appendingPathComponent("keep.png")
        try Data("fixture".utf8).write(to: file)
        let clip = ClipboardItem(type: .images, text: file.path, detail: ClipboardService.copiedImageDetail)
        service.recordCapture(clip)
        service.removeItem(clip)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// A copy of many files becomes one clip that stores paths only: no private
    /// copies are made of the user's files, and nothing is read as image bytes.
    func testCopyOfManyFilesIsOneClipOfPathsWithNoPrivateCopies() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyMany-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try (0..<200).map { index -> URL in
            let url = folder.appendingPathComponent("file-\(index).txt")
            try Data("\(index)".utf8).write(to: url)
            return url
        }
        let board = NSPasteboard(name: .init("DroppyCapture-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        board.clearContents(); XCTAssertTrue(board.writeObjects(urls as [NSURL]))
        service.checkPasteboard()
        try await waitForCaptures(service)
        XCTAssertEqual(service.items.count, 1)
        let item = try XCTUnwrap(service.items.first)
        XCTAssertEqual(item.type, .files)
        XCTAssertEqual(item.fileURLs, urls)
        XCTAssertEqual(item.previewText, "200 files")
    }

    /// Fails before the fix: a copy listing one file twice was recorded and copied with the repeat.
    func testRepeatedPathInOneCopyIsRecordedOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyRepeat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.txt"), b = folder.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a); try Data("b".utf8).write(to: b)
        let board = NSPasteboard(name: .init("DroppyCapture-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        board.clearContents(); XCTAssertTrue(board.writeObjects([a, b, a] as [NSURL]))
        service.checkPasteboard()
        try await waitForCaptures(service)
        XCTAssertEqual(service.items.first?.fileURLs, [a, b])
    }


    func testNoEntryLimitStillHasHardBackstop() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        service.items = (0..<5_001).map { index in
            ClipboardItem(type: .all, text: "clip \(index)", detail: nil, date: Date(timeIntervalSince1970: 10_000 - Double(index)))
        }
        service.trim()
        XCTAssertEqual(service.items.count, 5_000, "even the owner's no-entry-limit mode needs a hard memory backstop")
        XCTAssertEqual(service.items.first?.text, "clip 0", "the newest clip is kept")
        XCTAssertFalse(service.items.contains(where: { $0.text == "clip 5000" }), "the oldest clip is evicted first")
    }


    func testSizeCapOffStillHasHardByteBackstop() {
        let defaults = TestDefaults.make().defaults
        defaults.set(0, forKey: ClipboardService.sizeCapKey)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertEqual(service.sizeCapBytes, Int64(ClipboardService.absoluteMaximumSizeCapMB) * 1_024 * 1_024)
    }

    func testLateCaptureCannotEvictNewerHistory() {
        let defaults = TestDefaults.make().defaults
        defaults.set(1, forKey: SettingsKey.historyLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        service.recordCapture(.init(type: .all, text: "new", date: Date(timeIntervalSince1970: 200)))
        service.recordCapture(.init(type: .all, text: "old", date: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(service.items.map(\.text), ["new"])
    }
}
