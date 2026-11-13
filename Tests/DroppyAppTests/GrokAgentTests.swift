import XCTest
@testable import DroppyApp

final class GrokAgentTests: XCTestCase {
    private func row(_ id: String, bot: String, name: String? = nil, status: String, prompt: String = "hello", created: Double = 100, updated: Double = 200) -> [String: Any] {
        ["id": id, "bot": bot, "name": name ?? bot, "prompt": prompt, "status": status, "created": created, "updated": updated]
    }

    /// 2026-11-13: a test harness sent "hello" to the Perf bot every few
    /// seconds and the Agents page grew a row per run.
    func testOneRowPerBotFollowingItsMostPressingRun() {
        let rows = [
            row("r9", bot: "perf", name: "Perf", status: "completed", prompt: "hello", updated: 900),
            row("r8", bot: "perf", name: "Perf", status: "running", prompt: "Write about tea", created: 700, updated: 800),
            row("r7", bot: "perf", name: "Perf", status: "running", prompt: "hello", created: 600, updated: 700),
            row("r6", bot: "perf", name: "Perf", status: "completed", prompt: "hello", updated: 600),
            row("c1", bot: "chief", name: "Chief", status: "completed", prompt: "Fix\n  the build", updated: 500),
            row("c0", bot: "chief", name: "Chief", status: "unknown", updated: 950),
        ]
        let sessions = GrokAgentReader.decode(try! JSONSerialization.data(withJSONObject: rows))
        XCTAssertEqual(sessions.map(\.id), ["grok-perf", "grok-chief"], "one per bot, most recent bot first")
        XCTAssertEqual(sessions[0].task, "Write about tea", "a working run leads over a newer finished one")
        XCTAssertTrue(sessions[0].isWorking)
        XCTAssertEqual(sessions[0].activity, "2 runs going")
        XCTAssertEqual(sessions[0].startedAt, Date(timeIntervalSince1970: 700))
        XCTAssertEqual(sessions[1].task, "Fix the build")
        XCTAssertFalse(sessions[1].isWorking)
        XCTAssertEqual(sessions[1].tool, .grok)
        XCTAssertEqual(sessions[1].statusSince, Date(timeIntervalSince1970: 500))
    }

    func testAWaitingRunMakesTheBotWaitOnYou() {
        let rows = [
            row("a", bot: "b", status: "running", updated: 900),
            row("w", bot: "b", status: "waiting_input", prompt: "Pick a plan", updated: 300),
            row("t", bot: "c", status: "waiting_takeover"),
        ]
        let sessions = GrokAgentReader.decode(try! JSONSerialization.data(withJSONObject: rows))
        XCTAssertEqual(sessions[0].task, "Pick a plan", "waiting on you leads over working")
        XCTAssertEqual(sessions[0].waitingFor, "waiting for your answer")
        XCTAssertEqual(sessions[0].activity, "Waiting for your answer")
        XCTAssertEqual(sessions[1].waitingFor, "waiting for computer takeover")
        let board = AgentBoard.rows(sessions: sessions, hook: [:], pending: [], now: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(board.map(\.state), [.waiting, .waiting], "not Done")
    }

    func testRowsWithoutABotIdGroupByName() {
        let rows = [["id": "1", "name": "Local bot", "prompt": "a", "status": "completed", "created": 1, "updated": 2],
                    ["id": "2", "name": "Local bot", "prompt": "b", "status": "completed", "created": 3, "updated": 4]] as [[String: Any]]
        let sessions = GrokAgentReader.decode(try! JSONSerialization.data(withJSONObject: rows))
        XCTAssertEqual(sessions.map(\.id), ["grok-Local bot"])
        XCTAssertEqual(sessions.first?.task, "b", "the latest run")
    }

    func testUnavailableOrChangedDatabaseProducesNoInventedSessions() {
        for value in ["", "[]", "{}", "[{\"id\":\"broken\"}]"] {
            XCTAssertTrue(GrokAgentReader.decode(Data(value.utf8)).isEmpty)
        }
    }
}
