import XCTest
@testable import DroppyApp

/// Regressions from the 2026-11-18 agents audit. Every fixture lives in a
/// temporary home; no real agent store, hook config or socket is touched.
final class AgentsAuditTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A T3 thread in the middle of a twelve-minute test run. Both its own
    /// turn-item clock and its hook's heartbeat are old because a running
    /// command emits no events; that is not "Stuck".
    func testT3ReaderMarksARunningCommandAndTheBoardKeepsItRunning() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("agents-audit-t3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".t3/userdata", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = folder.appendingPathComponent("statev2.sqlite")

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = self.now
        let stamp = { (secondsAgo: TimeInterval) in formatter.string(from: now.addingTimeInterval(-secondsAgo)) }
        let setup = """
        CREATE TABLE orchestration_v2_projection_messages (run_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, status TEXT, provider TEXT, requested_at TEXT, completed_at TEXT);
        CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, run_id TEXT, ordinal INTEGER, type TEXT, status TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, kind TEXT, status TEXT, created_at TEXT);
        INSERT INTO projection_projects VALUES ('p1', 'shop', '/Users/x/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('t1', 'p1', 'Run the suite', '\(stamp(1200))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r1', 't1', 'running', 'claudeAgent', '\(stamp(1200))', NULL);
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('t1', 'claudeAgent', '\(stamp(1200))', '{"nativeThreadRef":{"nativeId":"hook-1"}}');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t1', 'r1', 1, 'command_execution', 'running', '\(stamp(720))', '{"input":"swift test"}');
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, setup]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let sessions = await AgentActivityReader(home: home, isAlive: { _ in false })
            .sessions(now: now, tools: [.t3])
        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.id, "t3-t1")
        XCTAssertEqual(session.activity, "Running swift test")
        XCTAssertTrue(session.isRunningCommand, "the reader carries the running command to the board")
        XCTAssertNil(session.lastActivityAt)

        let hooked: [String: HookSession] = [
            "hook-1": HookSession(id: "hook-1", kind: .claude, repoPath: "/Users/x/shop", state: .running,
                                  startedAt: now.addingTimeInterval(-1200), lastEventAt: now.addingTimeInterval(-720))
        ]
        let row = try XCTUnwrap(AgentBoard.rows(sessions: [session], hook: hooked, pending: [], now: now).first)
        XCTAssertEqual(row.state, .running, "a twelve minute test run is not Stuck just because the hook went quiet")
        XCTAssertEqual(row.detail, "running swift test")
    }

    /// Hand-to excludes the row's own tool. A hook-only row resolves its tool
    /// through AgentKind, so every kind the monitor knows must map — not just
    /// the ones whose display name happens to equal the tool's raw value
    /// ("Cursor" vs "Cursor Agent", "Copilot" vs "Copilot CLI").
    func testHookKindResolvesToTheMonitorToolForHandOff() {
        XCTAssertEqual(AgentKind.claude.sessionTool, .claude)
        XCTAssertEqual(AgentKind.codex.sessionTool, .codex)
        XCTAssertEqual(AgentKind.gemini.sessionTool, .gemini)
        XCTAssertEqual(AgentKind.cursor.sessionTool, .cursor)
        XCTAssertEqual(AgentKind.copilot.sessionTool, .copilot)
        XCTAssertEqual(AgentKind.opencode.sessionTool, .opencode)
        XCTAssertEqual(AgentKind.antigravity.sessionTool, .antigravity)
        XCTAssertEqual(AgentKind.devin.sessionTool, .devin)
        XCTAssertNil(AgentKind.other.sessionTool, "an unknown kind has no monitor tool")
    }
}
