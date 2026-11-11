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

    func testLateCaptureCannotEvictNewerHistory() {
        let defaults = TestDefaults.make().defaults
        defaults.set(1, forKey: SettingsKey.historyLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        service.recordCapture(.init(type: .all, text: "new", date: Date(timeIntervalSince1970: 200)))
        service.recordCapture(.init(type: .all, text: "old", date: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(service.items.map(\.text), ["new"])
    }
}
