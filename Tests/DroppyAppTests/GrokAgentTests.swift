import XCTest
@testable import DroppyApp

final class GrokAgentTests: XCTestCase {
    func testWorkingWaitingAndFinishedRuns() {
        let rows = ["running", "waiting_input", "waiting_takeover", "completed", "unknown"].enumerated().map { index, status in
            ["id": "\(index)", "name": "Local bot", "prompt": "Fix\n  the build", "status": status,
             "created": 100, "updated": 200] as [String: Any]
        }
        let sessions = GrokAgentReader.decode(try! JSONSerialization.data(withJSONObject: rows))
        XCTAssertEqual(sessions.count, 4)
        XCTAssertEqual(sessions.map(\.isWorking), [true, false, false, false])
        XCTAssertEqual(sessions[0].tool, .grok)
        XCTAssertEqual(sessions[0].id, "grok-0")
        XCTAssertEqual(sessions[0].task, "Fix the build")
        XCTAssertEqual(sessions[1].activity, "Waiting for your answer")
        XCTAssertEqual(sessions[2].activity, "Waiting for computer takeover")
        XCTAssertEqual(sessions[0].statusSince, Date(timeIntervalSince1970: 200))
    }

    func testUnavailableOrChangedDatabaseProducesNoInventedSessions() {
        for value in ["", "[]", "{}", "[{\"id\":\"broken\"}]"] {
            XCTAssertTrue(GrokAgentReader.decode(Data(value.utf8)).isEmpty)
        }
    }
}
