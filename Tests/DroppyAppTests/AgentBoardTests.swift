import XCTest
@testable import DroppyApp

@MainActor
final class AgentBoardTests: XCTestCase {
    func testRowsJoinHookStateAndSortMostUrgentFirst() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        func session(_ id: String, _ tool: AgentSession.Tool = .claude, working: Bool, since: TimeInterval, native: String? = nil, failed: Bool = false) -> AgentSession {
            AgentSession(id: id, tool: tool, project: "shop", task: "task \(id)", activity: working ? "Editing a.ts" : nil, isWorking: working,
                         startedAt: now.addingTimeInterval(-3600), statusSince: now.addingTimeInterval(-since), nativeSessionID: native, failed: failed)
        }
        let sessions = [
            session("observing", working: false, since: 3000),
            session("done", working: false, since: 60),
            session("running", working: true, since: 30, native: "hook-run"),
            session("waiting", .codex, working: true, since: 10, native: "hook-wait"),
            session("errored", .t3, working: false, since: 100, failed: true),
        ]
        let hook: [String: HookSession] = [
            "HOOK-RUN": HookSession(id: "HOOK-RUN", kind: .claude, repoPath: "/r/shop", state: .running, startedAt: now, lastEventAt: now,
                                    task: "Fix double checkout submission", activity: "editing checkout.ts"),
            "hook-wait": HookSession(id: "hook-wait", kind: .codex, repoPath: "/r/shop", state: .waitingApproval, startedAt: now, lastEventAt: now),
            "hook-only": HookSession(id: "hook-only", kind: .codex, repoPath: "/r/api", state: .running, startedAt: now.addingTimeInterval(-50), lastEventAt: now.addingTimeInterval(-5)),
            "hook-old": HookSession(id: "hook-old", kind: .claude, repoPath: "/r/api", state: .idle, startedAt: now.addingTimeInterval(-9000), lastEventAt: now.addingTimeInterval(-AgentBoard.doneWindow - 1)),
        ]
        let pending = [PendingApproval(request: ApprovalRequest(requestId: "r", agentId: "hook-wait", agentType: .codex, repoPath: "/r/shop", tool: "Bash", command: "psql"),
                                       receivedAt: now.addingTimeInterval(-4), connectionID: UUID())]
        let rows = AgentBoard.rows(sessions: sessions, hook: hook, pending: pending, now: now)
        XCTAssertEqual(rows.map(\.state), [.waiting, .errored, .running, .running, .done, .observing])
        XCTAssertEqual(rows.first?.detail, "needs approval")
        XCTAssertEqual(rows.first?.since, now.addingTimeInterval(-4))
        let running = rows.first { $0.id == "running" }!
        XCTAssertEqual(running.title, "Fix double checkout submission", "the hook's prompt wins, matched case-insensitively")
        XCTAssertEqual(running.stateLine, "Running · editing checkout.ts · Claude Code · shop")
        XCTAssertTrue(running.canSteer)
        XCTAssertFalse(rows.first { $0.id == "errored" }!.canSteer, "T3 is observe-only")
        XCTAssertNotNil(rows.first { $0.id == "hook-hook-only" }, "hook-only sessions get a row")
        XCTAssertNil(rows.first { $0.id == "hook-hook-old" }, "quiet hook-only sessions drop off")
        XCTAssertEqual(AgentBoard.mood(rows), .waiting)
        XCTAssertEqual(AgentBoard.mood([]), .observing)
        XCTAssertEqual(IslandAgentsView.subtitle([]), "Nothing running")
        XCTAssertEqual(IslandAgentsView.subtitle(rows), "2 running · 1 waiting · 1 errored · 1 finished recently · 1 idle")
    }

    func testAWorkingSessionWhoseHookWentQuietIsStuck() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let session = AgentSession(id: "s", tool: .claude, project: "shop", task: "Migrate billing", activity: "Running tests", isWorking: true,
                                   startedAt: now.addingTimeInterval(-3600), statusSince: now.addingTimeInterval(-1800), nativeSessionID: "h")
        func hook(quiet: TimeInterval) -> [String: HookSession] {
            ["h": HookSession(id: "h", kind: .claude, repoPath: "/r/shop", state: .running, startedAt: now.addingTimeInterval(-3600),
                              lastEventAt: now.addingTimeInterval(-quiet))]
        }
        let stuck = AgentBoard.rows(sessions: [session], hook: hook(quiet: 12 * 60), pending: [], now: now)
        XCTAssertEqual(stuck.first?.state, .stuck)
        XCTAssertEqual(stuck.first?.stateLine, "Stuck · quiet for 12m · Claude Code · shop")
        XCTAssertEqual(IslandAgentsView.subtitle(stuck), "1 stuck")
        XCTAssertEqual(AgentBoard.rows(sessions: [session], hook: hook(quiet: 60), pending: [], now: now).first?.state, .running)
        // Without a hook there's no heartbeat to judge by, so it stays Running.
        XCTAssertEqual(AgentBoard.rows(sessions: [session], hook: [:], pending: [], now: now).first?.state, .running)
    }

    func testFollowUpPromptsDontBecomeTitles() {
        XCTAssertTrue(AgentActivityReader.isFollowUp("continue"))
        XCTAssertTrue(AgentActivityReader.isFollowUp("do that then"))
        XCTAssertFalse(AgentActivityReader.isFollowUp("Fix the double checkout submission bug"))
        XCTAssertEqual(AgentActivityReader.t3Title("Turn Notch Into Agent HUD", prompt: "continue"), "Turn Notch Into Agent HUD")
        XCTAssertEqual(AgentActivityReader.t3Title("New thread", prompt: "Fix login"), "Fix login")
        XCTAssertEqual(AgentActivityReader.t3Title(nil, prompt: nil), nil)
        XCTAssertEqual(AgentActivityReader.t3Provider("claudeAgent_cliproxy_exo"), "Claude")
        XCTAssertEqual(AgentActivityReader.t3Provider("codex"), "Codex")
        XCTAssertEqual(AgentActivityReader.t3Provider("opencode"), "OpenCode")
    }

    /// T3 Code threads wear the icon of the agent doing the work underneath.
    func testT3ThreadsCarryTheAgentBehindThem() {
        XCTAssertEqual(AgentActivityReader.t3Tool("claudeAgent_claude_3"), .claude)
        XCTAssertEqual(AgentActivityReader.t3Tool("codex_223b15c8-06f9-4a5c-8b3f-c2cb5d46489c"), .codex)
        XCTAssertEqual(AgentActivityReader.t3Tool("opencode"), .opencode)
        XCTAssertEqual(AgentActivityReader.t3Tool("antigravity"), .antigravity)
        XCTAssertNil(AgentActivityReader.t3Tool("instance"), "unknown providers keep T3's own icon")

        let now = Date()
        var session = AgentSession(id: "t3-x", tool: .t3, project: "droppy", task: "Make it nicer", activity: "Via Claude",
                                   isWorking: true, startedAt: now, statusSince: now)
        session.via = .claude
        let row = AgentBoard.rows(sessions: [session], hook: [:], pending: [], now: now).first
        XCTAssertEqual(row?.viaName, "Claude Code")
        XCTAssertEqual(row?.toolName, "T3 Code")
    }
}
