import XCTest
@testable import DroppyApp

/// OpenCode and Antigravity readers, against small temporary databases built
/// with the system sqlite3. The real stores in the home folder are never read.
final class AgentStoreReaderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-stores-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func sqlite(_ database: URL, _ script: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, script]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testOpenCodeWorkingDoneAndHidden() throws {
        let now = Date()
        let ms = { (ago: TimeInterval) in Int64(now.addingTimeInterval(-ago).timeIntervalSince1970 * 1000) }
        let database = root.appendingPathComponent("opencode.db")
        try sqlite(database, """
        CREATE TABLE session (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text NOT NULL,
          time_created integer NOT NULL, time_updated integer NOT NULL, time_archived integer);
        CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL);
        CREATE TABLE part (id text PRIMARY KEY, message_id text NOT NULL, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL);
        INSERT INTO session VALUES ('work', NULL, '/Users/me/shop', 'Fix checkout', \(ms(600)), \(ms(5)), NULL);
        INSERT INTO message VALUES ('m1', 'work', \(ms(60)), \(ms(5)), '{"role":"user","time":{"created":1}}');
        INSERT INTO message VALUES ('m2', 'work', \(ms(50)), \(ms(5)), '{"role":"assistant","time":{"created":1}}');
        INSERT INTO part VALUES ('p1', 'm2', 'work', \(ms(10)), \(ms(5)), '{"type":"tool","tool":"edit","state":{"status":"running","input":{"filePath":"/Users/me/shop/checkout.ts"}}}');
        INSERT INTO session VALUES ('done', NULL, '/Users/me/site', 'New session - 2026-11-11T10:00:00.000Z', \(ms(3000)), \(ms(300)), NULL);
        INSERT INTO message VALUES ('m3', 'done', \(ms(400)), \(ms(300)), '{"role":"assistant","time":{"created":1,"completed":2}}');
        INSERT INTO session VALUES ('old', NULL, '/Users/me/old', 'Old work', \(ms(9000)), \(ms(5000)), NULL);
        INSERT INTO session VALUES ('child', 'work', '/Users/me/shop', 'Subagent', \(ms(60)), \(ms(5)), NULL);
        INSERT INTO session VALUES ('crashed', NULL, '/Users/me/crash', 'Crashed run', \(ms(3000)), \(ms(700)), NULL);
        INSERT INTO message VALUES ('m4', 'crashed', \(ms(800)), \(ms(700)), '{"role":"assistant","time":{"created":1}}');
        """)
        let rows = SQLiteJSON.rows(database, OpenCodeReader.query(since: now.addingTimeInterval(-900)))
        let sessions = OpenCodeReader.sessions(rows: rows, now: now, doneFor: 900)
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        XCTAssertEqual(Set(byID.keys), ["opencode-work", "opencode-done", "opencode-crashed"], "old and child sessions stay out")
        let work = try XCTUnwrap(byID["opencode-work"])
        XCTAssertTrue(work.isWorking)
        XCTAssertEqual(work.tool, .opencode)
        XCTAssertEqual(work.activity, "Editing checkout.ts")
        XCTAssertEqual(work.project, "shop")
        XCTAssertEqual(work.task, "Fix checkout")
        let done = try XCTUnwrap(byID["opencode-done"])
        XCTAssertFalse(done.isWorking)
        XCTAssertEqual(done.task, "Working in site", "the placeholder title isn't shown")
        // An open turn whose session went quiet 11+ minutes ago is a crash, not work.
        XCTAssertFalse(try XCTUnwrap(byID["opencode-crashed"]).isWorking)
    }

    func testAntigravityWorkingDoneAndThrowawayWorkspaces() throws {
        let now = Date()
        let stamp = { (ago: TimeInterval) in AntigravityReader.stamp(now.addingTimeInterval(-ago)) + ".123456+00:00" }
        let database = root.appendingPathComponent("conversation_summaries.db")
        try sqlite(database, """
        CREATE TABLE conversation_summaries (conversation_id text PRIMARY KEY, title text NOT NULL DEFAULT '', preview text NOT NULL DEFAULT '',
          last_modified_time datetime NOT NULL, workspace_uris text NOT NULL, status text NOT NULL DEFAULT '',
          parent_conversation_id text NOT NULL DEFAULT '', not_fully_idle numeric NOT NULL DEFAULT false,
          killed numeric NOT NULL DEFAULT false, last_user_input_time datetime NOT NULL);
        INSERT INTO conversation_summaries VALUES ('run', 'Add dark mode', '', '\(stamp(20))', '["file:///Users/me/notes-app"]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, '\(stamp(200))');
        INSERT INTO conversation_summaries VALUES ('idle', '', 'Tidy the README', '\(stamp(300))', '["file:///Users/me/docs/"]', 'CASCADE_RUN_STATUS_IDLE', '', 0, 0, '\(stamp(400))');
        INSERT INTO conversation_summaries VALUES ('busy', 'Busy one', '', '\(stamp(30))', '["file:///Users/me/app"]', 'CASCADE_RUN_STATUS_IDLE', '', 1, 0, '\(stamp(60))');
        INSERT INTO conversation_summaries VALUES ('temp', 'Test run', '', '\(stamp(10))', '["file:///private/var/folders/k_/x/T/run"]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, '\(stamp(20))');
        INSERT INTO conversation_summaries VALUES ('sub', 'Sub', '', '\(stamp(10))', '["file:///Users/me/app"]', 'CASCADE_RUN_STATUS_RUNNING', 'run', 0, 0, '\(stamp(20))');
        INSERT INTO conversation_summaries VALUES ('old', 'Old', '', '\(stamp(5000))', '["file:///Users/me/app"]', 'CASCADE_RUN_STATUS_IDLE', '', 0, 0, '\(stamp(6000))');
        """)
        let rows = SQLiteJSON.rows(database, AntigravityReader.query(since: now.addingTimeInterval(-900)))
        let sessions = AntigravityReader.sessions(rows: rows, now: now, doneFor: 900)
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        XCTAssertEqual(Set(byID.keys), ["antigravity-run", "antigravity-idle", "antigravity-busy"])
        let run = try XCTUnwrap(byID["antigravity-run"])
        XCTAssertTrue(run.isWorking)
        XCTAssertEqual(run.project, "notes-app")
        XCTAssertEqual(run.tool, .antigravity)
        XCTAssertTrue(run.tool.isObserveOnly)
        let idle = try XCTUnwrap(byID["antigravity-idle"])
        XCTAssertFalse(idle.isWorking)
        XCTAssertEqual(idle.task, "Tidy the README", "the preview stands in for a missing title")
        XCTAssertEqual(idle.project, "docs")
        XCTAssertTrue(try XCTUnwrap(byID["antigravity-busy"]).isWorking, "not_fully_idle counts as working")
    }

    func testAntigravityDatesAndActivityWords() {
        let date = AntigravityReader.date("2026-11-10 12:19:26.450792+00:00")
        XCTAssertEqual(date?.timeIntervalSince1970 ?? 0, 1_794_313_166, accuracy: 1)
        XCTAssertEqual(AntigravityReader.date("2026-11-10 14:19:26.1+02:00"), date.map { Date(timeIntervalSince1970: floor($0.timeIntervalSince1970)) })
        XCTAssertNil(AntigravityReader.date("yesterday"))
        XCTAssertEqual(OpenCodeReader.activity(tool: "bash", status: "running", file: nil), "Running a command")
        XCTAssertEqual(OpenCodeReader.activity(tool: "read", status: "running", file: "/a/b/api.ts"), "Reading api.ts")
        XCTAssertEqual(OpenCodeReader.activity(tool: "bash", status: "completed", file: nil), "Thinking")
    }

    func testOpenCodeReplyRedactsSecretsAndT3StepsConvertToReplaySteps() throws {
        let now = Date()
        let ms = { (ago: TimeInterval) in Int64(now.addingTimeInterval(-ago).timeIntervalSince1970 * 1000) }
        let database = root.appendingPathComponent("opencode.db")
        try sqlite(database, """
        CREATE TABLE session (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text NOT NULL,
          time_created integer NOT NULL, time_updated integer NOT NULL, time_archived integer);
        CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL);
        CREATE TABLE part (id text PRIMARY KEY, message_id text NOT NULL, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL);
        INSERT INTO session VALUES ('s1', NULL, '/Users/me/shop', 'Check token handling', \(ms(300)), \(ms(10)), NULL);
        INSERT INTO message VALUES ('m1', 's1', \(ms(20)), \(ms(10)), '{"role":"assistant","time":{"created":1,"completed":2}}');
        INSERT INTO part VALUES ('p1', 'm1', 's1', \(ms(10)), \(ms(10)), '{"type":"text","text":"Masked key sk-proj-1234567890abcdef1234567890 and finished."}');
        """)
        let rows = SQLiteJSON.rows(database, OpenCodeReader.query(since: now.addingTimeInterval(-900)))
        let sessions = OpenCodeReader.sessions(rows: rows, now: now, doneFor: 900)
        let reply = try XCTUnwrap(sessions.first?.lastReply)
        XCTAssertFalse(reply.contains("1234567890abcdef"))
        XCTAssertTrue(reply.contains("Masked key"))

        let rawSteps: [[String: Any]] = [
            ["type": "dynamic_tool", "status": "completed", "title": "Read /Users/me/shop/Package.swift", "at": "2026-11-11T16:12:10.000Z"],
            ["type": "command_execution", "status": "completed", "input": "swift test", "at": "2026-11-11T16:12:00.000Z"],
            ["type": "file_change", "status": "completed", "file": "/Users/me/shop/Auth.swift", "op": "update", "at": "2026-11-11T16:11:29.544Z"],
        ]
        let stepsJSON = String(decoding: try JSONSerialization.data(withJSONObject: rawSteps), as: UTF8.self)
        let steps = T3Step.replaySteps(from: stepsJSON, fallbackDate: now)
        XCTAssertEqual(steps.count, 3)
        XCTAssertEqual(steps.map(\.kind), [.edit, .ran, .read])
        XCTAssertEqual(steps[0].text, "Edited Auth.swift")
        XCTAssertEqual(steps[1].text, "Ran swift test")
        XCTAssertEqual(steps[2].text, "Read Package.swift")
    }
}
