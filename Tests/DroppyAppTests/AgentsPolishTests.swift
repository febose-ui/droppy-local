import SwiftUI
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
        XCTAssertEqual(AgentListRow.status(row(.stuck, detail: "quiet for 12m")), "Stuck \u{00B7} quiet for 12m", "the state's word leads")
        XCTAssertEqual(AgentListRow.status(row(.stuck)), "Stuck")
        XCTAssertEqual(AgentListRow.status(row(.errored)), "Failed", "a failed run says so in one word")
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
        var announcer = AgentAnnouncer()
        let calm = AgentSession(id: "t", tool: .t3, project: "shop", task: "Ship", activity: nil, isWorking: true, startedAt: now, statusSince: now)
        var asking = calm
        asking.waitingFor = "needs your approval"
        XCTAssertEqual(announcer.next(finished: [], waiting: [asking], now: now), .needsYou(asking))
        XCTAssertNil(announcer.next(finished: [], waiting: [asking], now: now.addingTimeInterval(20)), "still waiting isn't news")
    }

    /// Two agents starting to wait in the same poll each get their own
    /// announcement: the first now, the second on the next poll. Marking
    /// every waiter as said while announcing only one silenced the second.
    func testAnnouncerGivesEverySamePollWaiterItsTurn() {
        var announcer = AgentAnnouncer()
        var a = AgentSession(id: "a", tool: .t3, project: "shop", task: "t", activity: nil, isWorking: true, startedAt: now, statusSince: now)
        a.waitingFor = "needs your approval"
        var b = AgentSession(id: "b", tool: .t3, project: "site", task: "t", activity: nil, isWorking: true, startedAt: now, statusSince: now)
        b.waitingFor = "has a question for you"
        XCTAssertEqual(announcer.next(finished: [], waiting: [a, b], now: now), .needsYou(a))
        XCTAssertEqual(announcer.next(finished: [], waiting: [a, b], now: now.addingTimeInterval(10)), .needsYou(b),
                       "the second waiter gets its turn on the next poll")
        XCTAssertNil(announcer.next(finished: [], waiting: [a, b], now: now.addingTimeInterval(20)),
                     "neither repeats within five minutes")
    }

    /// The monitor feeds the announcer every waiting session, not only the
    /// ones that just started waiting, so a second same-poll approval is
    /// still passed on the next poll. Launch stays quiet.
    func testTwoApprovalsInTheSamePollBothReachThePill() {
        let monitor = AgentMonitor(defaults: TestDefaults.make().defaults)
        var said: [(title: String, detail: String?)] = []
        let observation = LiveActivityCenter.shared.$current.sink { activity in
            if let activity, activity.symbol == "hand.raised.fill" { said.append((activity.title, activity.detail)) }
        }
        defer { observation.cancel() }
        said.removeAll() // the sink replays the current value; only new posts count
        let now = Date()
        func session(_ id: String, project: String, waiting: Bool) -> AgentSession {
            var s = AgentSession(id: id, tool: .t3, project: project, task: "Work", activity: nil,
                                 isWorking: true, startedAt: now, statusSince: now)
            if waiting { s.waitingFor = "needs your approval" }
            return s
        }
        monitor.apply([session("a", project: "shop", waiting: false), session("b", project: "site", waiting: false)])
        XCTAssertTrue(said.isEmpty)
        // Both start waiting in the same poll.
        monitor.apply([session("a", project: "shop", waiting: true), session("b", project: "site", waiting: true)])
        XCTAssertEqual(said.map(\.detail), ["shop"], "the first waiter is announced at once")
        // The next poll: the second is still waiting and gets its turn.
        monitor.apply([session("a", project: "shop", waiting: true), session("b", project: "site", waiting: true)])
        XCTAssertEqual(said.map(\.detail), ["shop", "site"], "the second same-poll approval must not be silenced")
        monitor.apply([session("a", project: "shop", waiting: true), session("b", project: "site", waiting: true)])
        XCTAssertEqual(said.count, 2, "still waiting isn't news again")
    }

    /// Agents already waiting when the app launches are not announced; the
    /// page and the pill's approval state show them instead.
    func testWaitingAtLaunchIsNotAnnounced() {
        let monitor = AgentMonitor(defaults: TestDefaults.make().defaults)
        var said = 0
        let observation = LiveActivityCenter.shared.$current.sink { activity in
            if let activity, activity.symbol == "hand.raised.fill" { said += 1 }
        }
        defer { observation.cancel() }
        said = 0 // the sink replays the current value; only new posts count
        var asking = AgentSession(id: "a", tool: .t3, project: "shop", task: "Work", activity: nil,
                                  isWorking: true, startedAt: Date(), statusSince: Date())
        asking.waitingFor = "needs your approval"
        monitor.apply([asking])
        XCTAssertEqual(said, 0, "launch stays quiet")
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

    /// A finished run is the session as it was while working, so its
    /// statusSince is when that run began.
    func testAnnouncerMeasuresTheRunNotTheSessionsAge() {
        var announcer = AgentAnnouncer()
        // Claude open for three hours, then one five-second turn: not news.
        let shortTurn = AgentSession(id: "long-open", tool: .claude, project: "shop", task: "Fix checkout", activity: nil, isWorking: true,
                                     startedAt: now.addingTimeInterval(-3 * 3600), statusSince: now.addingTimeInterval(-5))
        XCTAssertNil(announcer.next(finished: [shortTurn], waiting: [], now: now),
                     "a five-second turn isn't news just because the session is old")
        // The same session after a ten-minute turn is.
        let longTurn = AgentSession(id: "long-open", tool: .claude, project: "shop", task: "Fix checkout", activity: nil, isWorking: true,
                                    startedAt: now.addingTimeInterval(-3 * 3600), statusSince: now.addingTimeInterval(-600))
        XCTAssertEqual(announcer.next(finished: [longTurn], waiting: [], now: now), .done(longTurn, others: 0))
    }

    func testAnnouncerKeepsShortRunsAndRepeatsOffThePill() {
        func session(_ id: String, ranFor seconds: TimeInterval, tool: AgentSession.Tool = .grok) -> AgentSession {
            AgentSession(id: id, tool: tool, project: "bots", task: "t", activity: nil, isWorking: false,
                         startedAt: now.addingTimeInterval(-seconds), statusSince: now.addingTimeInterval(-seconds))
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

    /// A stuck or failed agent must not sit under "Working", where it reads as busy.
    func testStuckAndFailedRowsGetTheirOwnSection() {
        typealias Section = IslandAgentsView.AgentSection
        XCTAssertEqual(Section.of(.waiting), .needsYou)
        XCTAssertEqual(Section.of(.stuck), .needsLook)
        XCTAssertEqual(Section.of(.errored), .needsLook)
        XCTAssertEqual(Section.of(.running), .working)
        XCTAssertEqual(Section.of(.done), .earlier)
        XCTAssertEqual(Section.of(.observing), .earlier)
        XCTAssertEqual(Section.needsLook.title, "Needs a look")
        XCTAssertEqual(Section.allCases.map(\.title), ["Needs you", "Needs a look", "Working", "Earlier"], "most urgent first")
    }

    /// Return approves, Shift-Return always allows (only with a rule), Esc
    /// denies, and only a focused row with nothing covering it answers at all.
    func testApprovalKeysAnswerOnlyTheFocusedUncoveredRow() {
        typealias Keys = ApprovalKeyPolicy
        XCTAssertEqual(Keys.decision(for: .return, shift: false, hasRule: false, focused: true, covered: false), .allow)
        XCTAssertEqual(Keys.decision(for: .return, shift: true, hasRule: true, focused: true, covered: false), .alwaysAllow)
        XCTAssertNil(Keys.decision(for: .return, shift: true, hasRule: false, focused: true, covered: false), "nothing to always allow")
        XCTAssertEqual(Keys.decision(for: .escape, shift: false, hasRule: true, focused: true, covered: false), .deny)

        // A sheet open over the list: Esc closes the sheet, it must not deny
        // the command underneath, and Return must not approve it.
        XCTAssertNil(Keys.decision(for: .escape, shift: false, hasRule: true, focused: true, covered: true))
        XCTAssertNil(Keys.decision(for: .return, shift: false, hasRule: true, focused: true, covered: true))
        XCTAssertNil(Keys.decision(for: .return, shift: true, hasRule: true, focused: true, covered: true))

        // Without keyboard focus on this row, nothing answers.
        XCTAssertNil(Keys.decision(for: .return, shift: false, hasRule: false, focused: false, covered: false))
        XCTAssertNil(Keys.decision(for: .escape, shift: false, hasRule: false, focused: false, covered: false))
        XCTAssertNil(Keys.decision(for: .space, shift: false, hasRule: false, focused: true, covered: false), "other keys are ignored")
    }
}
