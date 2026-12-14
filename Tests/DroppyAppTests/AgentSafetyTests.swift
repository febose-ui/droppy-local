import XCTest
@testable import DroppyApp

/// Hidden-folder approval safety and the away summary built from logs.
@MainActor
final class AgentSafetyTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func hub() -> AgentHub { AgentHub(defaults: TestDefaults.make().defaults) }

    private func lap(_ id: String, kind: AgentKind = .claude, repo: String = "/r/shop", edits: [String: TimeInterval],
                     steps: [Lap.Step] = [], task: String? = nil) -> Lap {
        Lap(id: id, kind: kind, repoPath: repo, task: task, startedAt: t0.addingTimeInterval(-1800), endedAt: t0,
            agentSeconds: 600, handsOnSeconds: nil, stepIns: 0, commits: [], filesModified: edits.count, steps: steps,
            source: .log, editedPaths: edits.mapValues { t0.addingTimeInterval($0) })
    }

    func testHiddenFoldersAreNeverTrackedAndTheirApprovalsGoBackToTheTerminal() {
        let hub = hub()
        hub.hiddenFolders = { ["/Users/me/secret"] }
        hub.handle(.approvalRequest(ApprovalRequest(requestId: "r", agentId: "s", agentType: .claude, repoPath: "/Users/me/secret/app",
                                                    tool: "Bash", command: "rm -rf build")), connection: nil)
        hub.handle(.telemetry(AgentTelemetry(agentId: "s", agentType: .claude, repoPath: "/Users/me/secret/app", state: .running,
                                             event: "PostToolUse", tool: "Edit", files: ["/Users/me/secret/app/a.ts"])), connection: nil)
        XCTAssertTrue(hub.pending.isEmpty)
        XCTAssertTrue(hub.sessions.isEmpty)
        hub.handle(.approvalRequest(ApprovalRequest(requestId: "r2", agentId: "t", agentType: .claude, repoPath: "/Users/me/secrets",
                                                    tool: "Bash", command: "ls")), connection: nil)
        XCTAssertEqual(hub.pending.count, 1, "only whole folders are hidden")
    }

    func testAwayLinesFromLogsSayWhatShipped() {
        let steps: [Lap.Step] = [.init(kind: .prompt, text: "You asked: x", date: t0.addingTimeInterval(-1500)),
                                 .init(kind: .ran, text: "Ran npm test", date: t0.addingTimeInterval(-900)),
                                 .init(kind: .committed, text: "Committed", date: t0.addingTimeInterval(-600))]
        let lines = AwaySummary.lines(fromLaps: [lap("codex-b", kind: .codex, edits: [:], steps: steps, task: "Fix the billing bug")],
                                      since: t0.addingTimeInterval(-1200), now: t0)
        XCTAssertEqual(lines.first?.steps, 2)
        let summary = AwaySummary.merged(nil, extra: lines, pending: 1, since: t0.addingTimeInterval(-1200), now: t0, waitingAgents: ["Claude Code"])
        XCTAssertEqual(summary?.sentences, "Codex shipped 1 commit in shop: Fix the billing bug. Claude Code needs your approval.")
        XCTAssertNil(AwaySummary.merged(nil, extra: [], pending: 0, since: t0, now: t0, waitingAgents: []))
    }
}
