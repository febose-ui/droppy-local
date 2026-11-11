import XCTest
@testable import DroppyApp

/// Sections 7 and 8: overlaps from logs and git status, hidden folders,
/// Stop everything, and the away summary from logs.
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

    func testOverlapNeedsTwoSessionsOnOneFileThatGitStillShowsChanged() {
        let laps = [lap("claude-a", edits: ["/r/shop/src/checkout.ts": -600, "/r/shop/a.ts": -60]),
                    lap("codex-b", kind: .codex, edits: ["/r/shop/src/checkout.ts": -120, "/r/shop/b.ts": -60]),
                    lap("claude-c", repo: "/r/api", edits: ["/r/api/src/checkout.ts": -60])]
        var asked: [String] = []
        let found = GitOverlapDetector.overlaps(laps: laps, now: t0, dirty: { repo in
            asked.append(repo)
            return ["/r/shop/src/checkout.ts", "/r/shop/a.ts"]
        }, resolve: { $0.id == "claude-a" ? "a" : $0.id })
        XCTAssertEqual(asked, ["/r/shop"], "git only runs where two sessions share a repo")
        XCTAssertEqual(found.map(\.file), ["/r/shop/src/checkout.ts"])
        XCTAssertEqual(found.first?.agents, ["a", "codex-b"])
        XCTAssertEqual(found.first?.latest, "codex-b")
        XCTAssertEqual(found.first?.names["codex-b"], "Codex")
        XCTAssertTrue(found.first?.observed ?? false)

        let committed = GitOverlapDetector.overlaps(laps: laps, now: t0, dirty: { _ in [] })
        XCTAssertTrue(committed.isEmpty, "a committed file is no longer an overlap")
        let stale = GitOverlapDetector.overlaps(laps: laps, now: t0.addingTimeInterval(3600), dirty: { _ in ["/r/shop/src/checkout.ts"] })
        XCTAssertTrue(stale.isEmpty, "older than half an hour")
    }

    func testObservedOverlapsReplaceEachOtherAndStayDismissed() {
        let hub = hub()
        let overlap = AgentOverlap(file: "/r/x.ts", agents: ["a", "b"], date: Date(), latest: "b", observed: true)
        hub.noteObservedOverlaps([overlap])
        XCTAssertEqual(hub.overlaps.map(\.file), ["/r/x.ts"])
        hub.noteObservedOverlaps([])
        XCTAssertTrue(hub.overlaps.isEmpty)
        hub.noteObservedOverlaps([overlap])
        hub.dismissOverlap("/r/x.ts")
        hub.noteObservedOverlaps([overlap])
        XCTAssertTrue(hub.overlaps.isEmpty, "dismissed stays dismissed")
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

    func testStopEverythingDeniesSteersAndInterrupts() {
        let hub = hub()
        hub.handle(.approvalRequest(ApprovalRequest(requestId: "r", agentId: "waiting", agentType: .codex, repoPath: "/r", tool: "Bash", command: "psql")), connection: nil)
        hub.handle(.telemetry(AgentTelemetry(agentId: "busy", agentType: .claude, repoPath: "/r", state: .running, event: "PostToolUse", tool: "Read")), connection: nil)
        let now = Date()
        let monitored = [
            AgentSession(id: "p", tool: .gemini, project: "x", task: "t", activity: nil, isWorking: true, startedAt: now, statusSince: now, processID: 4242),
            AgentSession(id: "q", tool: .codex, project: "api", task: "t", activity: nil, isWorking: true, startedAt: now, statusSince: now),
            AgentSession(id: "idle", tool: .claude, project: "x", task: "t", activity: nil, isWorking: false, startedAt: now, statusSince: now, processID: 99),
            AgentSession(id: "me", tool: .claude, project: "x", task: "t", activity: nil, isWorking: true, startedAt: now, statusSince: now, processID: getpid()),
        ]
        let plan = hub.stopPlan(sessions: monitored)
        XCTAssertEqual(plan.approvals, 1)
        XCTAssertEqual(plan.steers, ["busy"])
        XCTAssertEqual(plan.processes, [4242], "never Droppy itself, never idle agents")
        XCTAssertEqual(plan.unreachable, ["Codex in api"])
        var signalled: [Int32] = []
        let stopped = hub.stopEverything(plan) { signalled.append($0); return true }
        XCTAssertEqual(stopped, 3)
        XCTAssertEqual(signalled, [4242])
        XCTAssertTrue(hub.pending.isEmpty)
        XCTAssertEqual(hub.receipts["busy"]?.status, .queued)
        XCTAssertEqual(hub.confirmation?.text, "Stopped 3 \u{00B7} everything Droppy is tracking \u{00B7} 1 can't be reached")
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
