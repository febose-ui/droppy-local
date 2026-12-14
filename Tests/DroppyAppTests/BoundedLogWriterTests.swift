import XCTest
@testable import DroppyApp

final class BoundedLogWriterTests: XCTestCase {
    private func tempLog(_ name: String = "droppy.log") throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyLogBounds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent(name)
    }

    func testOverflowKeepsNewestCompleteLinesInsideByteCeiling() throws {
        let url = try tempLog()
        let maximum = 320
        for index in 0..<30 {
            BoundedLogWriter.append(String(format: "entry-%02d-", index) + String(repeating: "x", count: 28), to: url, maximumBytes: maximum, retainedBytes: 180)
        }
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertLessThanOrEqual(data.count, maximum)
        XCTAssertTrue(text.contains("entry-29"), "the newest line must survive")
        XCTAssertFalse(text.contains("entry-00"), "the oldest line is the first thing evicted")
        XCTAssertTrue(text.contains("truncated"))
    }

    func testSingleOversizedLineIsStillByteBounded() throws {
        let url = try tempLog()
        BoundedLogWriter.append(String(repeating: "x", count: 2_000), to: url, maximumBytes: 200, retainedBytes: 100)
        let data = try Data(contentsOf: url)
        XCTAssertLessThanOrEqual(data.count, 200)
        XCTAssertGreaterThan(data.count, 0)
    }

    func testConcurrentAppendsStayInsideByteCeiling() throws {
        let url = try tempLog()
        let maximum = 512
        DispatchQueue.concurrentPerform(iterations: 300) { index in
            BoundedLogWriter.append("concurrent-\(index)-" + String(repeating: "z", count: 20), to: url, maximumBytes: maximum, retainedBytes: 300)
        }
        let data = try Data(contentsOf: url)
        XCTAssertLessThanOrEqual(data.count, maximum)
        XCTAssertGreaterThan(data.count, 0)
    }
}
