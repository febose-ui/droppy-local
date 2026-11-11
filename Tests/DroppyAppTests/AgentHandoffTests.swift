import XCTest
@testable import DroppyApp

/// Hand to…: the next agent's task, and the link between the two sessions.
@MainActor
final class AgentHandoffTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testTaskCarriesWhatItDidAndChangedButNotSecretsOrNoise() {
        let now = Date()
        let steps = [ReplayStep(id: 1, kind: .prompt, text: "You asked: Migrate orders", date: now),
                     ReplayStep(id: 2, kind: .allowed, text: "You allowed it", date: now),
                     ReplayStep(id: 3, kind: .other, text: "Checkpoint saved · Before: x", date: now),
                     ReplayStep(id: 4, kind: .ran, text: "Ran export DB_PASSWORD=hunter2 && npm run migrate", date: now)]
        let task = AgentHandoffs.task(fromTool: "Codex", project: "shop", task: "Migrate orders", steps: steps, changedFiles: ["db/schema.sql"])
        XCTAssertTrue(task.hasPrefix("Picking up from Codex in shop.\n\nTask: Migrate orders"))
        XCTAssertTrue(task.contains("- You asked: Migrate orders"))
        XCTAssertFalse(task.contains("You allowed it"))
        XCTAssertFalse(task.contains("Checkpoint saved"))
        XCTAssertFalse(task.contains("hunter2"), "secrets are masked")
        XCTAssertTrue(task.contains("Files it changed:\n- db/schema.sql"))
        XCTAssertEqual(AgentHandoffs.changedFiles(repo: "/r/shop", edited: ["/r/shop/a.ts"]), ["a.ts"])
    }

    func testBothSessionsSeeTheLinkAndItSurvivesARestart() {
        let defaults = TestDefaults.make().defaults
        let handoffs = AgentHandoffs(defaults: defaults)
        let launched = Date()
        let source = AgentSession(id: "codex-1", tool: .codex, project: "shop", task: "Migrate", activity: nil, isWorking: false,
                                  startedAt: launched.addingTimeInterval(-600), statusSince: launched, nativeSessionID: "src", repoPath: "/r/shop")
        let target = AgentSession(id: "claude-2", tool: .claude, project: "shop", task: "Picking up", activity: nil, isWorking: true,
                                  startedAt: launched.addingTimeInterval(5), statusSince: launched, nativeSessionID: "abc", repoPath: "/r/shop")
        let rows = AgentBoard.rows(sessions: [source, target], hook: [:], pending: [], now: launched.addingTimeInterval(10))
        handoffs.add(AgentHandoff(id: "h1", fromKey: "src", fromTool: "Codex",
                                  launch: AgentLaunch(tool: "Claude Code", folder: "/r/shop", launchedAt: launched, sessionID: "ABC"),
                                  task: "Picking up from Codex in shop.\n\nTask: Migrate"))

        let fromSource = handoffs.links(for: "src", rows: rows, sessions: [source, target])
        XCTAssertEqual(fromSource.map(\.direction), [.to])
        XCTAssertEqual(fromSource.first?.tool, "Claude Code")
        XCTAssertEqual(fromSource.first?.task, "Picking up from Codex in shop.")
        XCTAssertEqual(fromSource.first?.rowID, "claude-2")

        let fromTarget = AgentHandoffs(defaults: defaults).links(for: "abc", rows: rows, sessions: [source, target])
        XCTAssertEqual(fromTarget.map(\.direction), [.from])
        XCTAssertEqual(fromTarget.first?.tool, "Codex")
        XCTAssertEqual(fromTarget.first?.rowID, "codex-1")
        XCTAssertTrue(handoffs.links(for: nil, rows: rows, sessions: []).isEmpty)
    }
}
