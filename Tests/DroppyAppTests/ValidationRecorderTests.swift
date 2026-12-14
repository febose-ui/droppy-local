import XCTest
@testable import DroppyApp

final class ValidationRecorderTests: XCTestCase {
    func testEventsAreOrderedJSONLinesWithPrivatePermissions() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyEvents-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        ValidationRecorder.append("first", fields: ["action": "toggleIsland"], to: file)
        ValidationRecorder.append("second", fields: [:], to: file)
        ValidationRecorder.flush()
        let lines = try String(contentsOf: file).split(separator: "\n")
        let records = try lines.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        XCTAssertEqual(records.compactMap { $0["event"] as? String }, ["first", "second"])
        XCTAssertEqual((records[0]["fields"] as? [String: String])?["action"], "toggleIsland")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }
    func testIslandCloseEventsUseTheSameDisplayFieldAsOpenEvents() {
        XCTAssertEqual(ValidationRecorder.islandOpenFields(display: 42), ["display": "42"])
        XCTAssertEqual(ValidationRecorder.islandCloseStartedEvent, "island-close-started")
        XCTAssertEqual(ValidationRecorder.islandCloseCommittedEvent, "island-close-committed")
    }

}
