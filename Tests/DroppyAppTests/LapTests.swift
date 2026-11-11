import Darwin
import XCTest
@testable import DroppyApp

@MainActor
final class LapTests: XCTestCase {
    override func tearDown() { TestDefaults.removeAll(); super.tearDown() }

    private func tempDatabase() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("laps-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("data.db")
    }

    private func telemetry(_ agent: String, _ event: String, state: AgentWireState = .running, tool: String? = nil,
                           command: String? = nil, prompt: String? = nil, files: [String]? = nil, exit: Int? = nil, hash: String? = nil) -> AgentMessage {
        .telemetry(AgentTelemetry(agentId: agent, agentType: .claude, repoPath: "/Users/me/shop", state: state, event: event, tool: tool,
                                  command: command, prompt: prompt, files: files, exitCode: exit, commitHash: hash))
    }

    func testHubCountsAgentAndHandsOnTimeAndKeepsCommitHashes() {
        var clock = Date(timeIntervalSince1970: 3_000_000)
        let hub = AgentHub(defaults: TestDefaults.make().defaults, now: { clock })
        hub.handle(telemetry("a", "UserPromptSubmit", prompt: "Fix checkout"), connection: nil)
        clock += 120
        hub.handle(telemetry("a", "PostToolUse", tool: "Edit", files: ["/Users/me/shop/checkout.ts"]), connection: nil)
        clock += 3600 // A long quiet gap counts five minutes at most.
        hub.handle(telemetry("a", "PostToolUse", tool: "Bash", command: "git commit -m fix", hash: "1a2b3c4"), connection: nil)
        hub.handle(telemetry("a", "PostToolUse", tool: "Bash", command: "git commit -m x", hash: "not-a-hash; rm"), connection: nil)
        XCTAssertEqual(hub.sessions["a"]?.agentSeconds, 120 + HookSession.longestWorkingGap)
        XCTAssertEqual(hub.sessions["a"]?.commitHashes.map(\.hash), ["1a2b3c4"], "only hex hashes are kept")
        XCTAssertEqual(hub.sessions["a"]?.steps.last(where: { $0.kind == .committed })?.text, "Committed")

        hub.handle(.approvalRequest(ApprovalRequest(requestId: "r", agentId: "a", agentType: .claude, repoPath: "/Users/me/shop", tool: "Bash", command: "npm test")), connection: nil)
        clock += 45
        hub.decide("r", .allow)
        XCTAssertEqual(hub.sessions["a"]?.handsOnSeconds, 45)
    }

    func testRecorderRoundTripsLapsPrivatelyAndRedacted() async throws {
        let url = tempDatabase()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let recorder = LapRecorder(url: url)
        let start = Date(timeIntervalSince1970: 4_000_000)
        var session = HookSession(id: "s1", kind: .codex, repoPath: "/Users/me/shop", state: .running, startedAt: start, lastEventAt: start.addingTimeInterval(600),
                                  task: "Rotate STRIPE_KEY=sk_live_abcdefghijkl", steps: [
                                    ReplayStep(id: 1, kind: .prompt, text: "You asked: deploy", date: start),
                                    ReplayStep(id: 2, kind: .failed, text: "Failed: export API_TOKEN=abc123 npm test", date: start.addingTimeInterval(60), exitCode: 2),
                                    ReplayStep(id: 3, kind: .steered, text: "You: use staging", date: start.addingTimeInterval(90)),
                                  ], editedFiles: ["/Users/me/shop/a.ts"], commits: 1)
        session.commitHashes = [.init(hash: "abc1234", date: start.addingTimeInterval(500))]
        session.agentSeconds = 540
        session.handsOnSeconds = 30
        await recorder.save(session)
        session.steps.append(ReplayStep(id: 4, kind: .committed, text: "Committed abc1234", date: start.addingTimeInterval(500)))
        await recorder.save(session) // Saving again adds only the new step.

        var info = stat()
        XCTAssertEqual(lstat(url.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(lstat(url.deletingLastPathComponent().path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)

        let laps = await LapRecorder(url: url).laps(since: start)
        XCTAssertEqual(laps.count, 1)
        let lap = try XCTUnwrap(laps.first)
        XCTAssertEqual(lap.kind, .codex)
        XCTAssertEqual(lap.task, "Rotate STRIPE_KEY=\(SecretRedactor.mask)")
        XCTAssertEqual(lap.steps.map(\.kind), [.prompt, .failed, .steered, .committed])
        XCTAssertEqual(lap.steps[1].text, "Failed: export API_TOKEN=\(SecretRedactor.mask) npm test")
        XCTAssertEqual(lap.steps[1].exitCode, 2)
        XCTAssertEqual(lap.stepIns, 1)
        XCTAssertEqual(lap.commits, ["abc1234"])
        XCTAssertEqual(lap.filesModified, 1)
        XCTAssertEqual(lap.agentSeconds, 540)
        let later = await recorder.laps(since: start.addingTimeInterval(601))
        XCTAssertTrue(later.isEmpty, "laps that ended earlier are left out")
        let raw = try String(decoding: Data(contentsOf: url), as: UTF8.self)
        XCTAssertFalse(raw.contains("sk_live_abcdefghijkl"))
    }

    func testExportLevelsShareOnlyWhatTheySay() throws {
        let start = Date(timeIntervalSince1970: 5_000_000)
        let lap = Lap(id: "s1", kind: .claude, repoPath: "/Users/me/secret-client/shop", task: "Fix checkout with ghp_abcdefghijklmnopqrstuvwxyz0123",
                      startedAt: start, endedAt: start.addingTimeInterval(900), agentSeconds: 600, handsOnSeconds: 90, stepIns: 2,
                      commits: ["abc1234"], filesModified: 3,
                      steps: [.init(kind: .prompt, text: "You asked: fix", date: start),
                              .init(kind: .committed, text: "Committed abc1234", date: start.addingTimeInterval(800))])
        let stats = LapExport.render([lap], level: .stats, format: .markdown)
        XCTAssertTrue(stats.contains("10 agent min, 2 hands-on min"))
        XCTAssertFalse(stats.contains("Fix checkout"), "stats only carries no task")
        XCTAssertFalse(stats.contains("/Users/me"), "paths are reduced to project names")
        let summary = LapExport.render([lap], level: .summary, format: .markdown)
        XCTAssertTrue(summary.contains("> Fix checkout with \(SecretRedactor.mask)"))
        XCTAssertTrue(summary.contains("Shipped: Committed abc1234"))
        XCTAssertFalse(summary.contains("1. You asked"))
        let replay = LapExport.render([lap], level: .replay, format: .markdown)
        XCTAssertTrue(replay.contains("1. You asked: fix\n2. Committed abc1234"))

        let json = try JSONSerialization.jsonObject(with: Data(LapExport.render([lap], level: .stats, format: .json).utf8)) as? [String: Any]
        let first = (json?["laps"] as? [[String: Any]])?.first
        XCTAssertEqual(first?["project"] as? String, "shop")
        XCTAssertNil(first?["task"])
        XCTAssertNil(first?["steps"])
        XCTAssertEqual((json?["totals"] as? [String: Any])?["step_ins"] as? Int, 2)
        XCTAssertEqual((json?["totals"] as? [String: Any])?["leverage"] as? Double, 5)
        XCTAssertTrue(stats.contains("5.0× leverage"))
        XCTAssertEqual(LapExport.totals([]).leverageText, "\u{2014}", "no hands-on time: leverage is missing, not guessed")
        let full = try JSONSerialization.jsonObject(with: Data(LapExport.render([lap], level: .replay, format: .json).utf8)) as? [String: Any]
        XCTAssertEqual(((full?["laps"] as? [[String: Any]])?.first?["steps"] as? [Any])?.count, 2)
        XCTAssertFalse(LapExport.render([lap], level: .replay, format: .json).contains("ghp_"))
    }

    func testAwaySummaryAppearsOnlyAfterAnAbsenceWithActivity() {
        var clock = Date(timeIntervalSince1970: 6_000_000)
        let hub = AgentHub(defaults: TestDefaults.make().defaults, now: { clock })
        hub.noteIdle(AwaySummary.threshold - 1)
        clock += 60
        hub.noteIdle(5)
        XCTAssertNil(hub.awaySummary, "not idle long enough")

        hub.noteIdle(AwaySummary.threshold + 5)
        clock += 1
        hub.handle(telemetry("a", "PostToolUse", tool: "Bash", command: "npm test"), connection: nil)
        hub.handle(telemetry("a", "PostToolUse", tool: "Bash", command: "git commit -m ship"), connection: nil)
        hub.handle(.approvalRequest(ApprovalRequest(requestId: "r", agentId: "b", agentType: .codex, repoPath: "/r/api", tool: "Bash", command: "psql")), connection: nil)
        clock += 300
        hub.noteIdle(2)
        let summary = hub.awaySummary
        XCTAssertEqual(summary?.lines.first?.project, "shop")
        XCTAssertEqual(summary?.commits, 1)
        XCTAssertEqual(summary?.waiting, 1)
        XCTAssertEqual(summary?.headline, "2 agents ran · 1 commit · 1 waiting for you")
        XCTAssertEqual(summary?.sentences, "Claude shipped 1 commit in shop. Codex worked in api (1 step). Codex needs your approval.")

        hub.awaySummary = nil
        hub.noteIdle(AwaySummary.threshold + 1)
        clock += 60
        hub.decide("r", .deny)
        hub.noteIdle(1)
        XCTAssertNil(AwaySummary.make(sessions: [], pending: 0, since: clock, now: clock), "nothing happened, nothing waits")
    }
}
