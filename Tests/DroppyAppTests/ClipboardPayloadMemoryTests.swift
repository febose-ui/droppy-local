import XCTest
@testable import DroppyApp

@MainActor
final class ClipboardPayloadMemoryTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    /// Rich clipboard payloads are stored as base64 strings inside every
    /// in-memory clip and inside the saved history JSON. The byte cap must
    /// therefore count those strings too; otherwise a long session can retain
    /// several times its configured footprint while believing each clip is
    /// only its plain-text fallback.
    func testRichPayloadsCountTowardClipboardSizeCap() {
        let defaults = TestDefaults.make().defaults
        defaults.set(1, forKey: ClipboardService.sizeCapKey)
        let service = ClipboardService(startMonitoring: false, defaults: defaults,
                                       pasteboard: TestDefaults.pasteboard())
        let now = Date()
        for index in 0..<5 {
            service.recordCapture(ClipboardItem(
                type: .all,
                text: String(repeating: "t", count: 50 * 1024 - 8) + "clip-\(index)",
                date: now.addingTimeInterval(Double(index)),
                richRTFBase64: String(repeating: "r", count: 250 * 1024)
            ))
        }

        let retainedBytes = service.items.reduce(Int64(0)) { $0 + service.storedFootprint($1) }
        print("CLIP_PAYLOAD_CAP retained=\(service.items.count) stored_bytes=\(retainedBytes) cap=\(service.sizeCapBytes ?? 0)")
        XCTAssertEqual(service.items.count, 3,
                       "300 KB of stored payload per clip should leave only three newest clips under a 1 MB cap")
        XCTAssertLessThanOrEqual(retainedBytes, service.sizeCapBytes ?? 0)
    }
}
