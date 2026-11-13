import XCTest
@testable import DroppyApp

/// The Agents page's words, times and single-agent Stop.
@MainActor
final class AgentsPolishTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func row(_ state: AgentDisplayState, detail: String? = nil, files: Int = 0, last: String? = nil) -> AgentRowModel {
        AgentRowModel(id: "r", title: "Fix checkout", project: "shop", toolName: "Claude Code", state: state, detail: detail,
                      since: now, hookID: nil, canSteer: false, monitor: nil, lastLine: last, filesEdited: files)
    }

    func testRowStatusIsShortAndPlain() {
        XCTAssertEqual(AgentListRow.status(row(.running)), "Thinking", "working with nothing to say")
        XCTAssertEqual(AgentListRow.status(row(.running, detail: "running a command")), "Running a command")
        XCTAssertEqual(AgentListRow.status(row(.running, detail: "editing checkout.ts", files: 1)), "Editing checkout.ts")
        XCTAssertEqual(AgentListRow.status(row(.running, detail: "editing checkout.ts", files: 3)), "Editing 3 files")
        XCTAssertEqual(AgentListRow.status(row(.waiting, detail: "needs approval")), "Waiting for you")
        XCTAssertEqual(AgentListRow.status(row(.stuck, detail: "quiet for 12m")), "Quiet for 12m")
        XCTAssertEqual(AgentListRow.status(row(.errored)), "Hit an error")
        XCTAssertEqual(AgentListRow.status(row(.done)), "Done")
        XCTAssertEqual(AgentListRow.status(row(.done, detail: "stopped")), "Stopped")
        XCTAssertEqual(AgentListRow.status(row(.observing)), "Idle")
    }

    func testRowTimesAreMinutesNotSeconds() {
        XCTAssertEqual(agentShortElapsed(42, finished: false), "<1m")
        XCTAssertEqual(agentShortElapsed(42, finished: true), "just now")
        XCTAssertEqual(agentShortElapsed(252, finished: false), "4m")
        XCTAssertEqual(agentShortElapsed(252, finished: true), "4m ago")
        XCTAssertEqual(agentShortElapsed(3900, finished: false), "1h 5m")
        XCTAssertEqual(agentShortElapsed(2 * 86400 + 60, finished: true), "2d ago")
        XCTAssertEqual(agentShortElapsed(-5, finished: false), "<1m", "a clock skew never goes negative")
    }

    func testShortNamesForThePill() {
        XCTAssertEqual(AgentNames.short("Claude Code"), "Claude")
        XCTAssertEqual(AgentNames.short("T3 Code"), "T3")
        XCTAssertEqual(AgentNames.short("Grok Bot"), "Grok")
        XCTAssertEqual(AgentNames.short("Gemini CLI"), "Gemini")
        XCTAssertEqual(AgentNames.short("Codex"), "Codex")
    }

    func testRowsCarryTheLastStepAndEditedFiles() {
        let session = AgentSession(id: "a", tool: .claude, project: "shop", task: "Fix checkout", activity: "Editing a.ts", isWorking: true,
                                   startedAt: now, statusSince: now, nativeSessionID: "s-a")
        var hooked = HookSession(id: "s-a", kind: .claude, repoPath: "/r/shop", state: .running, startedAt: now, lastEventAt: now,
                                 task: "Fix checkout", activity: "editing a.ts")
        hooked.steps = [ReplayStep(id: 1, kind: .read, text: "Read a.ts", date: now), ReplayStep(id: 2, kind: .ran, text: "Ran npm test", date: now)]
        hooked.editedFiles = ["/r/shop/a.ts", "/r/shop/b.ts"]
        let rows = AgentBoard.rows(sessions: [session], hook: ["s-a": hooked], pending: [], now: now)
        XCTAssertEqual(rows.first?.lastLine, "Ran npm test")
        XCTAssertEqual(rows.first?.filesEdited, 2)
        XCTAssertEqual(rows.first.map { AgentListRow.status($0) }, "Editing 2 files")
        let plain = AgentBoard.rows(sessions: [session], hook: [:], pending: [], now: now).first
        XCTAssertNil(plain?.lastLine, "unhooked rows fall back to their task in the view")
    }

    func testNewlyWaitingSessionsAreAnnouncedOnce() {
        let calm = AgentSession(id: "t", tool: .t3, project: "shop", task: "Ship", activity: nil, isWorking: true, startedAt: now, statusSince: now)
        var asking = calm
        asking.waitingFor = "needs your approval"
        XCTAssertEqual(AgentMonitor.newlyWaiting(from: [calm], to: [asking]).map(\.id), ["t"])
        XCTAssertTrue(AgentMonitor.newlyWaiting(from: [asking], to: [asking]).isEmpty, "still waiting isn't news")
    }

    func testStopOneAgentDeniesItsApprovalFirst() {
        let hub = AgentHub(defaults: TestDefaults.make().defaults)
        hub.handle(.approvalRequest(ApprovalRequest(requestId: "r", agentId: "s-w", agentType: .codex, repoPath: "/r", tool: "Bash", command: "psql")), connection: nil)
        hub.handle(.approvalRequest(ApprovalRequest(requestId: "r2", agentId: "other", agentType: .claude, repoPath: "/r", tool: "Bash", command: "ls")), connection: nil)
        var signalled: [Int32] = []
        XCTAssertTrue(hub.stop(agent: "S-W", pid: 4242) { signalled.append($0); return true })
        XCTAssertEqual(hub.pending.map(\.request.agentId), ["other"], "only its own approval, matched case-insensitively")
        XCTAssertTrue(signalled.isEmpty, "denying was enough; no signal")
        XCTAssertEqual(hub.confirmation?.text, "Stopped")
    }

    func testStopOneAgentSteersOrInterrupts() {
        let hub = AgentHub(defaults: TestDefaults.make().defaults)
        hub.handle(.telemetry(AgentTelemetry(agentId: "busy", agentType: .claude, repoPath: "/r", state: .running, event: "PostToolUse", tool: "Read")), connection: nil)
        var signalled: [Int32] = []
        XCTAssertTrue(hub.stop(agent: "busy", pid: 4242) { signalled.append($0); return true })
        XCTAssertEqual(hub.receipts["busy"]?.status, .queued, "a hooked agent is told to stop")
        XCTAssertTrue(signalled.isEmpty)

        XCTAssertTrue(hub.stop(agent: nil, pid: 4242) { signalled.append($0); return true })
        XCTAssertEqual(signalled, [4242], "an unhooked terminal agent gets Ctrl-C")
        XCTAssertFalse(hub.stop(agent: nil, pid: getpid()) { _ in true }, "never Droppy itself")
        XCTAssertEqual(hub.confirmation?.text, "Couldn't reach it to stop")
    }

    func testAnnouncerKeepsShortRunsAndRepeatsOffThePill() {
        func session(_ id: String, ranFor seconds: TimeInterval, tool: AgentSession.Tool = .grok) -> AgentSession {
            AgentSession(id: id, tool: tool, project: "bots", task: "t", activity: nil, isWorking: false,
                         startedAt: now.addingTimeInterval(-seconds), statusSince: now)
        }
        var announcer = AgentAnnouncer()
        XCTAssertNil(announcer.next(finished: [session("quick", ranFor: 3)], waiting: [], now: now), "a 3-second Grok run isn't news")

        let long = session("long", ranFor: 600, tool: .claude)
        XCTAssertEqual(announcer.next(finished: [long, session("b", ranFor: 120)], waiting: [], now: now), .done(long, others: 1))
        XCTAssertNil(announcer.next(finished: [session("c", ranFor: 600)], waiting: [], now: now.addingTimeInterval(30)),
                     "at most one done a minute")
        XCTAssertNotNil(announcer.next(finished: [session("d", ranFor: 600)], waiting: [], now: now.addingTimeInterval(61)))

        var asking = session("ask", ranFor: 10, tool: .t3)
        asking.waitingFor = "needs your approval"
        XCTAssertEqual(announcer.next(finished: [], waiting: [asking], now: now), .needsYou(asking))
        XCTAssertNil(announcer.next(finished: [], waiting: [asking], now: now.addingTimeInterval(20)), "flapping doesn't repeat it")
        XCTAssertEqual(announcer.next(finished: [], waiting: [asking], now: now.addingTimeInterval(301)), .needsYou(asking))
    }
}
