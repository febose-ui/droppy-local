import XCTest
@testable import DroppyApp

/// T3 Code's projection store is a read-only historical lap source. These use
/// small temporary SQLite fixtures; the real home database is never read.
final class T3LapReaderTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("t3-laps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func iso(_ offset: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: t0.addingTimeInterval(offset))
    }

    private func json(_ object: [String: Any]) throws -> String {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        return text.replacingOccurrences(of: "'", with: "''")
    }

    private func sqlite(_ database: URL, _ script: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, script]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func schema() -> String {
        """
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, provider_thread_id TEXT, provider TEXT, status TEXT, requested_at TEXT, completed_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, run_id TEXT, ordinal INTEGER, type TEXT, status TEXT, updated_at TEXT, payload_json TEXT);
        """
    }


    private func sqliteRows(_ database: URL, _ query: String) throws -> [[String: Any]] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-readonly", "-json", database.path, query]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        if data.isEmpty { return [] }
        return (try JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }

    private func makeHome(_ inserts: String) throws -> URL {
        let home = root.appendingPathComponent("home-\(UUID().uuidString)", isDirectory: true)
        let data = home.appendingPathComponent(".t3/userdata", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let database = data.appendingPathComponent("statev2.sqlite")
        try sqlite(database, schema() + inserts)
        return home
    }

    private func item(start: TimeInterval, end: TimeInterval?, type: String, extra: [String: Any] = [:]) throws -> String {
        var payload: [String: Any] = ["startedAt": iso(start)]
        if let end { payload["completedAt"] = iso(end) }
        for (key, value) in extra { payload[key] = value }
        return try json(payload)
    }

    func testT3StoreBecomesAProviderLapWithStepsCommitsAndHiddenFiltering() async throws {
        let home = try makeHome("""
        INSERT INTO projection_projects VALUES ('p1', 'Shop', '/Users/me/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('thread1', 'p1', 'Fix checkout', '\(iso(-1100))', NULL, '{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('pt1', '\(try json(["nativeThreadRef": ["nativeId": "calm-fox"]]))');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('r1', 'thread1', 'pt1', 'devin', 'completed', '\(iso(-995))', '\(iso(-600))', '\(try json(["startedAt": iso(-990)]))'),
          ('r2', 'thread1', 'pt1', 'devin', 'completed', '\(iso(-495))', '\(iso(-100))', '\(try json(["startedAt": iso(-490)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('thread1', 'r1', 1, 'user_message', 'completed', '\(iso(-995))', '\(try item(start: -995, end: -995, type: "user_message", extra: ["text": "Fix checkout", "inputIntent": "turn_start"]))'),
          ('thread1', 'r1', 2, 'reasoning', 'completed', '\(iso(-980))', '\(try item(start: -989, end: -980, type: "reasoning"))'),
          ('thread1', 'r1', 3, 'command_execution', 'failed', '\(iso(-940))', '\(try item(start: -970, end: -940, type: "command_execution", extra: ["input": "npm test", "exitCode": 1, "output": "1 failing"]))'),
          ('thread1', 'r1', 4, 'file_change', 'completed', '\(iso(-920))', '\(try item(start: -930, end: -920, type: "file_change", extra: ["changes": [["path": "/Users/me/shop/src/a.ts"], ["path": "/Users/me/shop/src/b.ts"]]]))'),
          ('thread1', 'r1', 5, 'dynamic_tool', 'completed', '\(iso(-900))', '\(try item(start: -910, end: -900, type: "dynamic_tool", extra: ["toolName": "Read", "input": ["file_path": "/Users/me/shop/Package.swift"]]))'),
          ('thread1', 'r1', 6, 'dynamic_tool', 'completed', '\(iso(-890))', '\(try item(start: -899, end: -890, type: "dynamic_tool", extra: ["title": "Write file", "input": ["file_path": "/Users/me/shop/src/c.ts"]]))'),
          ('thread1', 'r2', 6, 'user_message', 'completed', '\(iso(-495))', '\(try item(start: -495, end: -495, type: "user_message", extra: ["text": "Use staging", "inputIntent": "turn_start"]))'),
          ('thread1', 'r2', 7, 'command_execution', 'completed', '\(iso(-420))', '\(try item(start: -480, end: -420, type: "command_execution", extra: ["input": "git commit -m fix", "exitCode": 0, "output": "[main 1a2b3c4] fix\\n 3 files changed"]))'),
          ('thread1', 'r2', 8, 'assistant_message', 'completed', '\(iso(-110))', '\(try item(start: -410, end: -110, type: "assistant_message"))');
        """)

        let reader = T3LapReader(home: home)
        let laps = await reader.laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [])
        let lap = try XCTUnwrap(laps.first)
        XCTAssertEqual(laps.count, 1)
        XCTAssertEqual(lap.id, "t3-calm-fox")
        XCTAssertEqual(lap.kind, .devin)
        XCTAssertEqual(lap.nativeSessionID, "calm-fox")
        XCTAssertEqual(lap.repoPath, "/Users/me/shop")
        XCTAssertEqual(lap.task, "Fix checkout")
        XCTAssertEqual(lap.stepIns, 1)
        XCTAssertEqual(lap.commits, ["1a2b3c4"])
        XCTAssertEqual(lap.filesModified, 3)
        XCTAssertNil(lap.handsOnSeconds)
        XCTAssertEqual(lap.agentSeconds, 780, accuracy: 2)
        XCTAssertEqual(lap.startedAt.timeIntervalSince1970, t0.addingTimeInterval(-995).timeIntervalSince1970, accuracy: 0.01,
                       "the lap starts with the user's request; queue time is excluded only from agent time")
        XCTAssertEqual(lap.endedAt.timeIntervalSince1970, t0.addingTimeInterval(-100).timeIntervalSince1970, accuracy: 0.01)
        let texts = lap.steps.map(\.text)
        XCTAssertTrue(texts.contains("You asked: Fix checkout"), "\(texts)")
        XCTAssertTrue(texts.contains("You: Use staging"), "\(texts)")
        XCTAssertTrue(texts.contains("Failed: npm test"), "\(texts)")
        XCTAssertTrue(texts.contains("Read Package.swift"), "\(texts)")
        XCTAssertTrue(texts.contains("Committed · 3 files"), "\(texts)")

        let metrics = await reader.laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [], recordsSteps: false)
        XCTAssertEqual(metrics.first?.commits, ["1a2b3c4"])
        XCTAssertEqual(metrics.first?.filesModified, 3)
        XCTAssertTrue(metrics.first?.steps.isEmpty == true)
        let hiddenLaps = await reader.laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: ["/Users/me/shop"])
        XCTAssertTrue(hiddenLaps.isEmpty)
    }

    func testQueuedPromptCountsFromRunStartNotQueueTime() async throws {
        let home = try makeHome("""
        INSERT INTO projection_projects VALUES ('p1', 'Shop', '/Users/me/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('threadq', 'p1', 'Queued work', '\(iso(-1100))', NULL, '{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('ptq', '{}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('rq', 'threadq', 'ptq', 'codex', 'completed', '\(iso(-1000))', '\(iso(-100))', '\(try json(["startedAt": iso(-500)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('threadq', 'rq', 1, 'user_message', 'completed', '\(iso(-1000))', '\(try item(start: -1000, end: -1000, type: "user_message", extra: ["text": "Queued while busy", "inputIntent": "queued_turn"]))'),
          ('threadq', 'rq', 2, 'assistant_message', 'completed', '\(iso(-200))', '\(try item(start: -490, end: -200, type: "assistant_message"))');
        """)
        let queuedLaps = await T3LapReader(home: home).laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [])
        let lap = try XCTUnwrap(queuedLaps.first)
        XCTAssertEqual(lap.agentSeconds, 400, accuracy: 2, "queue waiting is not agent work")
        XCTAssertEqual(lap.startedAt.timeIntervalSince1970, t0.addingTimeInterval(-1000).timeIntervalSince1970, accuracy: 0.01,
                       "the request's own timestamp stays honest even though its queue wait is not work")
    }

    func testHostedLapsDoNotDoubleCountNativeLogsHooksOrEachOther() {
        let start = t0
        func lap(_ id: String, kind: AgentKind, native: String? = nil, source: Lap.Source = .log) -> Lap {
            Lap(id: id, kind: kind, repoPath: "/r/shop", task: id, startedAt: start, endedAt: start.addingTimeInterval(600),
                agentSeconds: 600, handsOnSeconds: nil, stepIns: 0, commits: [], filesModified: 0, steps: [], source: source,
                nativeSessionID: native)
        }
        let hook = lap("abc", kind: .claude, source: .hook)
        let nativeLog = lap("codex-native1", kind: .codex)
        let hosted = [
            lap("t3-hook-copy", kind: .claude, native: "abc"),
            lap("t3-log-copy", kind: .codex, native: "native1"),
            lap("t3-unique", kind: .devin, native: "calm-fox"),
            lap("t3-unique-copy", kind: .devin, native: "calm-fox"),
        ]
        let merged = LapBoard.merge(hook: [hook], log: [nativeLog], hosted: hosted)
        XCTAssertEqual(merged.map(\.id), ["abc", "codex-native1", "t3-unique"])

        let summary = AgentStatsSummary.from(hook: [hook], log: [nativeLog], hosted: hosted)
        XCTAssertEqual(summary.sessions, 3)
        XCTAssertEqual(summary.agentMinutes, 30)
    }

    func testDelegatedStartIsAutomaticButTheFirstHumanSteerCounts() async throws {
        let home = try makeHome("""
        INSERT INTO projection_projects VALUES ('p1', 'Shop', '/Users/me/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('threadauto', 'p1', 'Delegated audit', '\(iso(-1100))', NULL, '{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('ptauto', '{}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('rauto1', 'threadauto', 'ptauto', 'devin', 'completed', '\(iso(-1000))', '\(iso(-950))', '\(try json(["startedAt": iso(-1000)]))'),
          ('rautoResume', 'threadauto', 'ptauto', 'devin', 'completed', '\(iso(-800))', '\(iso(-750))', '\(try json(["startedAt": iso(-800)]))'),
          ('rauto2', 'threadauto', 'ptauto', 'devin', 'completed', '\(iso(-500))', '\(iso(-450))', '\(try json(["startedAt": iso(-500)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('threadauto', 'rauto1', 1, 'user_message', 'completed', '\(iso(-1000))', '\(try item(start: -1000, end: -1000, type: "user_message", extra: ["text": "Audit this project for the parent agent", "senderThreadId": "parent-thread", "creationSource": "provider", "inputIntent": "turn_start"]))'),
          ('threadauto', 'rauto1', 2, 'assistant_message', 'completed', '\(iso(-950))', '\(try item(start: -990, end: -950, type: "assistant_message"))'),
          ('threadauto', 'rautoResume', 20, 'user_message', 'completed', '\(iso(-800))', '\(try item(start: -800, end: -800, type: "user_message", extra: ["text": "Continue where you left off.", "creationSource": "server", "createdBy": "agent", "inputIntent": "turn_start"]))'),
          ('threadauto', 'rautoResume', 21, 'assistant_message', 'completed', '\(iso(-750))', '\(try item(start: -790, end: -750, type: "assistant_message"))'),
          ('threadauto', 'rauto2', 3, 'user_message', 'completed', '\(iso(-500))', '\(try item(start: -500, end: -500, type: "user_message", extra: ["text": "Focus on the database layer", "creationSource": "web", "inputIntent": "steer"]))'),
          ('threadauto', 'rauto2', 4, 'assistant_message', 'completed', '\(iso(-450))', '\(try item(start: -490, end: -450, type: "assistant_message"))');
        """)
        let laps = await T3LapReader(home: home).laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [])
        let lap = try XCTUnwrap(laps.first)
        XCTAssertEqual(lap.stepIns, 1, "steering a delegated agent is hands-on even when no human prompt started it")
        XCTAssertEqual(lap.agentSeconds, 150, accuracy: 2)
        XCTAssertEqual(lap.steps.first?.kind, .steered)
        XCTAssertFalse(lap.steps.contains { $0.text.contains("parent agent") }, "the delegated instruction is not a human step")
        XCTAssertFalse(lap.steps.contains { $0.text.contains("Continue where") }, "an automatic usage-limit resume is not a human step")
    }

    func testCachedRowsAreRecutForALaterWindowWithoutRereading() async throws {
        let home = try makeHome("""
        INSERT INTO projection_projects VALUES ('p1', 'Shop', '/Users/me/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('threadc', 'p1', 'Cached work', '\(iso(-1100))', NULL, '{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('ptc', '{}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('rc1', 'threadc', 'ptc', 'devin', 'completed', '\(iso(-1000))', '\(iso(-950))', '\(try json(["startedAt": iso(-1000)]))'),
          ('rc2', 'threadc', 'ptc', 'devin', 'completed', '\(iso(-500))', '\(iso(-450))', '\(try json(["startedAt": iso(-500)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('threadc', 'rc1', 1, 'user_message', 'completed', '\(iso(-1000))', '\(try item(start: -1000, end: -1000, type: "user_message", extra: ["text": "First request"]))'),
          ('threadc', 'rc1', 2, 'assistant_message', 'completed', '\(iso(-950))', '\(try item(start: -990, end: -950, type: "assistant_message"))'),
          ('threadc', 'rc2', 3, 'user_message', 'completed', '\(iso(-500))', '\(try item(start: -500, end: -500, type: "user_message", extra: ["text": "Second request"]))'),
          ('threadc', 'rc2', 4, 'assistant_message', 'completed', '\(iso(-450))', '\(try item(start: -490, end: -450, type: "assistant_message"))');
        """)
        let reader = T3LapReader(home: home)
        let wide = await reader.laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [])
        XCTAssertEqual(wide.first?.stepIns, 1)

        let database = home.appendingPathComponent(".t3/userdata/statev2.sqlite")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: database.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: database.path) }
        let narrow = await reader.laps(since: t0.addingTimeInterval(-600), now: t0, hidden: [])
        let lap = try XCTUnwrap(narrow.first, "an unchanged database should use the rows already read")
        XCTAssertEqual(lap.stepIns, 0, "the second request starts this narrower window, so it is not a step-in here")
        XCTAssertEqual(lap.agentSeconds, 50, accuracy: 2)
    }

    func testDeletedThreadItemsDoNotLeaveTheDatabase() async throws {
        let home = try makeHome("""
        INSERT INTO projection_projects VALUES ('p1', 'Shop', '/Users/me/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('threadgone', 'p1', 'Deleted', '\(iso(-1100))', '\(iso(-100))', '{}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('rgone', 'threadgone', NULL, 'devin', 'completed', '\(iso(-1000))', '\(iso(-900))', '\(try json(["startedAt": iso(-1000)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('threadgone', 'rgone', 1, 'user_message', 'completed', '\(iso(-1000))', '\(try item(start: -1000, end: -1000, type: "user_message", extra: ["text": "Deleted thread", "inputIntent": "turn_start"]))');
        """)
        let database = home.appendingPathComponent(".t3/userdata/statev2.sqlite")
        let rows = try sqliteRows(database, T3LapReader.itemQuery(since: t0.addingTimeInterval(-1100)))
        XCTAssertTrue(rows.isEmpty, "item reads should not even extract rows whose thread has been deleted")
        let laps = await T3LapReader(home: home).laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [])
        XCTAssertTrue(laps.isEmpty)
    }

    func testMetricsQueryWithholdsOrdinaryCommandTextButKeepsCommitEvidence() async throws {
        let home = try makeHome("""
        INSERT INTO projection_projects VALUES ('p1', 'Shop', '/Users/me/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('threadm', 'p1', 'Metrics work', '\(iso(-1100))', NULL, '{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('ptm', '{}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('rm', 'threadm', 'ptm', 'devin', 'completed', '\(iso(-1000))', '\(iso(-100))', '\(try json(["startedAt": iso(-1000)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('threadm', 'rm', 1, 'user_message', 'completed', '\(iso(-1000))', '\(try item(start: -1000, end: -1000, type: "user_message", extra: ["text": "Measure me", "inputIntent": "turn_start"]))'),
          ('threadm', 'rm', 2, 'command_execution', 'completed', '\(iso(-900))', '\(try item(start: -950, end: -900, type: "command_execution", extra: ["input": "printf a-long-secret-build-command", "exitCode": 0]))'),
          ('threadm', 'rm', 3, 'command_execution', 'completed', '\(iso(-500))', '\(try item(start: -550, end: -500, type: "command_execution", extra: ["input": "git commit -m fix", "exitCode": 0, "output": "[main abc1234] fix"]))');
        """)
        let database = home.appendingPathComponent(".t3/userdata/statev2.sqlite")
        let rows = try sqliteRows(database, T3LapReader.itemQuery(since: t0.addingTimeInterval(-1100), recordsSteps: false))
        let commands = rows.filter { ($0["type"] as? String) == "command_execution" }.map { $0["command"] as? String }
        XCTAssertEqual(commands, ["-", "git commit -m fix"], "metrics need command shape and commit evidence, not ordinary command text")
        let fullRows = try sqliteRows(database, T3LapReader.itemQuery(since: t0.addingTimeInterval(-1100), recordsSteps: true))
        XCTAssertTrue(fullRows.contains { ($0["command"] as? String) == "printf a-long-secret-build-command" })

        let laps = await T3LapReader(home: home).laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [], recordsSteps: false)
        XCTAssertEqual(laps.first?.commits, ["abc1234"])
    }

    func testMetricsRowsAreNotReusedWhenFullStepsAreNeeded() async throws {
        let home = try makeHome("""
        INSERT INTO projection_projects VALUES ('p1', 'Shop', '/Users/me/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('threadmode', 'p1', 'Cache modes', '\(iso(-1100))', NULL, '{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('ptmode', '{}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('rmode', 'threadmode', 'ptmode', 'devin', 'completed', '\(iso(-1000))', '\(iso(-900))', '\(try json(["startedAt": iso(-1000)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('threadmode', 'rmode', 1, 'user_message', 'completed', '\(iso(-1000))', '\(try item(start: -1000, end: -1000, type: "user_message", extra: ["text": "Run it", "inputIntent": "turn_start"]))'),
          ('threadmode', 'rmode', 2, 'command_execution', 'completed', '\(iso(-900))', '\(try item(start: -950, end: -900, type: "command_execution", extra: ["input": "echo ordinary", "exitCode": 0]))');
        """)
        let reader = T3LapReader(home: home)
        let metrics = await reader.laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [], recordsSteps: false)
        XCTAssertEqual(metrics.count, 1)

        let database = home.appendingPathComponent(".t3/userdata/statev2.sqlite")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: database.path)
        let unreadableFull = await reader.laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [], recordsSteps: true)
        XCTAssertTrue(unreadableFull.isEmpty, "metrics rows intentionally lack ordinary command text, so a full read must query again")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: database.path)

        let full = await reader.laps(since: t0.addingTimeInterval(-1100), now: t0, hidden: [], recordsSteps: true)
        XCTAssertTrue(full.first?.steps.contains { $0.text == "Ran echo ordinary" } == true)
    }

    func testMissingDatabaseAndMissingRootProduceNoInventedLap() async throws {
        let missing = await T3LapReader(home: root.appendingPathComponent("none")).laps(since: t0.addingTimeInterval(-100), now: t0, hidden: [])
        XCTAssertTrue(missing.isEmpty)

        let home = try makeHome("""
        INSERT INTO orchestration_v2_projection_threads VALUES ('thread-no-project', NULL, 'No project', '\(iso(-100))', NULL, '{}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('rn', 'thread-no-project', NULL, 'devin', 'completed', '\(iso(-90))', '\(iso(-10))', '\(try json(["startedAt": iso(-90)]))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES
          ('thread-no-project', 'rn', 1, 'assistant_message', 'completed', '\(iso(-10))', '\(try item(start: -80, end: -10, type: "assistant_message"))');
        """)
        let laps = await T3LapReader(home: home).laps(since: t0.addingTimeInterval(-100), now: t0, hidden: [])
        XCTAssertTrue(laps.isEmpty, "a hidden-folder decision can't be made without the workspace path")
    }
}
