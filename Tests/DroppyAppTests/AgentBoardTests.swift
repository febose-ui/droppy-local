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

    /// A command that is still running produces no hook events and no new
    /// transcript items: it must not be called Stuck just because both clocks
    /// went quiet. This is the case `AgentSession.isRunningCommand` carries.
    func testRunningCommandIsNotStuckWhenTheHookHeartbeatGoesQuiet() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        var running = AgentSession(id: "t3-run", tool: .t3, project: "shop", task: "Run the suite", activity: "Running swift test",
                                   isWorking: true, startedAt: now.addingTimeInterval(-1800), statusSince: now.addingTimeInterval(-900),
                                   nativeSessionID: "hook-1")
        running.isRunningCommand = true
        let hook: [String: HookSession] = [
            "hook-1": HookSession(id: "hook-1", kind: .claude, repoPath: "/r/shop", state: .running,
                                  startedAt: now.addingTimeInterval(-1800), lastEventAt: now.addingTimeInterval(-12 * 60))
        ]
        let during = AgentBoard.rows(sessions: [running], hook: hook, pending: [], now: now)
        XCTAssertEqual(during.first?.state, .running, "a 12 minute test run is busy, not stuck")

        running.isRunningCommand = false
        running.lastActivityAt = now.addingTimeInterval(-12 * 60)
        let after = AgentBoard.rows(sessions: [running], hook: hook, pending: [], now: now)
        XCTAssertEqual(after.first?.state, .stuck, "once the command is over the quiet heartbeat does mean stuck")
        XCTAssertEqual(after.first?.detail, "quiet for 12m")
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

    func testT3StepsReadAsPlainWords() {
        let step = { (type: String, title: String, input: String?, file: String?, op: String?) in
            T3Step(type: type, status: "running", title: title, input: input, file: file, operation: op).activity
        }
        XCTAssertEqual(step("command_execution", "", "/bin/zsh -lc \"cd /Users/me/app && swift test 2>&1 | tail -5\"", nil, nil), "Running swift test")
        XCTAssertEqual(step("command_execution", "", "FOO=1 /usr/bin/git status --short", nil, nil), "Running git status")
        XCTAssertEqual(step("command_execution", "", "python3 /tmp/x.py", nil, nil), "Running python3")
        XCTAssertEqual(step("file_change", "", nil, "/Users/me/app/NotesView.swift", "update"), "Editing NotesView.swift")
        XCTAssertEqual(step("file_change", "", nil, "/Users/me/app/New.swift", "add"), "Creating New.swift")
        XCTAssertEqual(step("dynamic_tool", "Read /Users/me/shots/notch.png", nil, nil, nil), "Reading notch.png")
        XCTAssertEqual(step("dynamic_tool", "Grep TODO in /Users/me/app", nil, nil, nil), "Searching")
        XCTAssertEqual(step("web_search", "", nil, nil, nil), "Searching the web")
        XCTAssertEqual(step("assistant_message", "", nil, nil, nil), "Writing a reply")
        XCTAssertEqual(step("reasoning", "", nil, nil, nil), "Thinking")
        XCTAssertEqual(T3Step(type: "command_execution", status: "completed", input: "swift test").activity, "Thinking",
                       "a finished step means the model is choosing the next one")
        XCTAssertEqual(T3Step(json: #"{"type":"file_change","status":"running","file":"/a/b.swift","op":"update","at":"2026-11-11T16:11:29.544Z"}"#)?.activity,
                       "Editing b.swift")
    }

    func testT3WaitingAndQuietRunsShowWhatsReallyHappening() {
        let now = Date()
        var asking = AgentSession(id: "t3-a", tool: .t3, project: "shop", task: "Ship it", activity: "Thinking",
                                  isWorking: true, startedAt: now, statusSince: now)
        asking.waitingFor = T3Step.waitingText("command")
        let waiting = AgentBoard.rows(sessions: [asking], hook: [:], pending: [], now: now).first
        XCTAssertEqual(waiting?.state, .waiting)
        XCTAssertEqual(waiting.map { AgentListRow.doing($0) }, "Needs your approval")
        XCTAssertEqual(T3Step.waitingText("user_input"), "has a question for you")

        var quiet = AgentSession(id: "t3-q", tool: .t3, project: "shop", task: "Ship it", activity: "Thinking",
                                 isWorking: true, startedAt: now, statusSince: now)
        quiet.lastActivityAt = now.addingTimeInterval(-12 * 60)
        let stuck = AgentBoard.rows(sessions: [quiet], hook: [:], pending: [], now: now).first
        XCTAssertEqual(stuck?.state, .stuck)
        XCTAssertEqual(stuck?.detail, "quiet for 12m")
        quiet.lastActivityAt = now.addingTimeInterval(-60)
        XCTAssertEqual(AgentBoard.rows(sessions: [quiet], hook: [:], pending: [], now: now).first?.state, .running)
    }

    func testScratchThreadsLeadWithTheirTitleAndPlaceholdersDontRepeatTheFolder() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let scratch = AgentSession(id: "t3-a", tool: .t3, project: "No project", task: "Optimise battery and speed", activity: nil, isWorking: false,
                                   startedAt: now.addingTimeInterval(-600), statusSince: now.addingTimeInterval(-60),
                                   repoPath: "/Users/x/.t3/scratch")
        let observed = AgentSession(id: "proc-cursor-1", tool: .cursor, project: "GrokBot", task: "Observing in GrokBot", activity: nil, isWorking: false,
                                    startedAt: now.addingTimeInterval(-7_500), statusSince: now.addingTimeInterval(-7_500),
                                    repoPath: "/Users/x/GrokBot")
        let normal = AgentSession(id: "c", tool: .claude, project: "shop", task: "Fix checkout", activity: nil, isWorking: true,
                                  startedAt: now.addingTimeInterval(-60), statusSince: now.addingTimeInterval(-60))
        let rows = AgentBoard.rows(sessions: [scratch, observed, normal], hook: [:], pending: [], now: now)
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })

        XCTAssertEqual(byID["t3-a"]?.headline, "Optimise battery and speed", "not \"No project\"")
        XCTAssertFalse(byID["t3-a"]!.caption(now: now).contains("Optimise"), "the title isn't shown twice")
        XCTAssertEqual(byID["proc-cursor-1"]?.headline, "GrokBot")
        XCTAssertEqual(byID["proc-cursor-1"]?.caption(now: now), "Cursor Agent · open 2h 5m", "not \"Observing in GrokBot\"")
        XCTAssertEqual(byID["c"]?.headline, "shop")
        XCTAssertEqual(byID["c"]?.caption(now: now), "Fix checkout")
    }

    func testUnhookedSessionsCarryRecentStepsAndWaitingHeaderTag() throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        var t3 = AgentSession(id: "t3-w", tool: .t3, project: "droppy", task: "Fix agents", activity: "Thinking",
                              isWorking: true, startedAt: now.addingTimeInterval(-300), statusSince: now.addingTimeInterval(-10))
        t3.waitingFor = "needs your approval"
        t3.recentSteps = [
            ReplayStep(id: 1, kind: .read, text: "Read AgentMonitor.swift", date: now.addingTimeInterval(-40)),
            ReplayStep(id: 2, kind: .ran, text: "Ran swift test", date: now.addingTimeInterval(-15)),
        ]
        t3.lastReply = "Applied the fix and verified tests."

        let rows = AgentBoard.rows(sessions: [t3], hook: [:], pending: [], now: now)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.state, .waiting)
        XCTAssertEqual(row.lastLine, "Applied the fix and verified tests.")
        XCTAssertEqual(IslandAgentsView.headerTag(rows: rows, pending: 0).text, "1 needs you")
        XCTAssertEqual(IslandAgentsView.headerTag(rows: rows, pending: 2).text, "2 needs you")

        var runningT3 = t3
        runningT3.waitingFor = nil
        let runningRow = try XCTUnwrap(AgentBoard.rows(sessions: [runningT3], hook: [:], pending: [], now: now).first)
        XCTAssertEqual(runningRow.state, .running)
        XCTAssertEqual(runningRow.lastLine, "Ran swift test")
    }
}
