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

    func testAntigravityTasksReadHistoryAndSelectedProgress() async throws {
        let database = AntigravityReader.database(home: root)
        try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        let id = "19cab4fb-a306-4c75-92b8-d29af2020a5b"
        let now = Date()
        let stamp = AntigravityReader.stamp(now.addingTimeInterval(-12))
        let first = "Já verifiquei.\n"
        let secret = String(repeating: "a", count: 36)
        let second = "See token ghp_\(secret)."
        try sqlite(database, """
        CREATE TABLE conversation_summaries (conversation_id TEXT, title TEXT, preview TEXT, status TEXT,
            not_fully_idle INTEGER, killed INTEGER, last_modified_time TEXT, last_user_input_time TEXT,
            workspace_uris TEXT, parent_conversation_id TEXT, step_count INTEGER);
        CREATE VIRTUAL TABLE conversations_fts USING fts5(conversation_id UNINDEXED, chunk_last_step UNINDEXED,
            agent_body, agent_step_byte_offsets UNINDEXED);
        INSERT INTO conversation_summaries VALUES ('\(id)', 'Inspect layout', '', 'CASCADE_RUN_STATUS_RUNNING',
            1, 0, '\(stamp)', '\(stamp)', '["file:///Users/example/project"]', '', 9);
        INSERT INTO conversation_summaries VALUES ('child', 'Child', '', 'CASCADE_RUN_STATUS_IDLE',
            0, 0, '\(stamp)', '\(stamp)', '[]', '\(id)', 2);
        INSERT INTO conversations_fts VALUES ('\(id)', 8, '\(first)\(second)', '[[2,0],[8,\(first.utf8.count)]]');
        """)
        let reader = AntigravityTaskReader(home: root)
        let tasks = await reader.tasks(now: now)
        XCTAssertEqual(tasks.map(\.id), [id])
        XCTAssertEqual(tasks.first?.stepCount, 9)
        XCTAssertEqual(tasks.first?.session.isWorking, true)
        let later = await reader.tasks(now: now.addingTimeInterval(1000))
        XCTAssertEqual(later.map(\.id), [id], "Idle tasks still belong in task history")
        XCTAssertEqual(later.first?.session.isWorking, false)
        let updates = await reader.updates(for: id)
        XCTAssertEqual(updates.map(\.id), [3, 9])
        XCTAssertEqual(updates.first?.text, "Já verifiquei.")
        XCTAssertFalse(updates.last?.text.contains(secret) ?? true)
        let invalid = await reader.updates(for: "other")
        XCTAssertTrue(invalid.isEmpty)
    }

    func testAntigravityTasksDeduplicateHostsAndRespectHiddenFolders() {
        let now = Date()
        let native = AgentSession(id: "local-a", tool: .antigravity, project: "test", task: "Native title",
                                  activity: nil, isWorking: false, startedAt: now, statusSince: now,
                                  nativeSessionID: "shared", repoPath: "/Users/example/project")
        let hosted = AgentSession(id: "host-a", tool: .t3, project: "test", task: "Hosted title",
                                  activity: nil, isWorking: true, startedAt: now, statusSince: now,
                                  nativeSessionID: "SHARED", via: .antigravity)
        let task = AntigravityTask(session: native, updated: now, stepCount: 12)
        let merged = AntigravityTask.visible([task], hosted: [hosted], hidden: [])
        XCTAssertEqual(merged.map(\.session.id), ["host-a"])
        XCTAssertEqual(merged.first?.stepCount, 12)
        XCTAssertTrue(AntigravityTask.visible([task], hosted: [hosted], hidden: ["/Users/example/project"]).isEmpty)
    }

    func testAntigravityExcerptRejectsInvalidOffsets() {
        XCTAssertTrue(AntigravityTaskReader.excerpts(body: "Olá", offsets: "[[2,3],[3,15]]").isEmpty)
        XCTAssertTrue(AntigravityTaskReader.excerpts(body: "Olá", offsets: "[[1,-1]]").isEmpty)
        XCTAssertTrue(AntigravityTaskReader.excerpts(body: "Olá", offsets: "[[1]]").isEmpty)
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

    /// Devin's own fixtures: sessions.db rows plus `session_locks/<id>.lock`
    /// files holding owner pids, all inside a temporary home. The real CLI
    /// data root is never touched.
    private func devinFixture(_ script: String) throws -> (home: URL, database: URL) {
        let home = root.appendingPathComponent("home-\(UUID().uuidString)", isDirectory: true)
        let database = DevinAgentReader.database(home: home)
        try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: DevinAgentReader.locksDirectory(home: home), withIntermediateDirectories: true)
        try sqlite(database, """
        CREATE TABLE sessions (id TEXT PRIMARY KEY, working_directory TEXT NOT NULL, backend_type TEXT NOT NULL,
          model TEXT NOT NULL, agent_mode TEXT NOT NULL, created_at INTEGER NOT NULL, last_activity_at INTEGER NOT NULL,
          title TEXT, main_chain_id INTEGER, shell_last_seen_index INTEGER DEFAULT 0, cogs_json TEXT,
          workspace_dirs TEXT, hidden INTEGER NOT NULL DEFAULT 0, metadata TEXT);
        CREATE TABLE live_row_times (session_id TEXT NOT NULL, row_key TEXT NOT NULL, started_at TEXT NOT NULL,
          PRIMARY KEY (session_id, row_key));
        \(script)
        """)
        return (home, database)
    }

    private func lock(_ id: String, pid: Int32, home: URL) throws {
        try "\(pid)".write(to: DevinAgentReader.locksDirectory(home: home).appendingPathComponent("\(id).lock"), atomically: true, encoding: .utf8)
    }

    func testDevinWorkingIdleAndStaleLocks() throws {
        let now = Date()
        let sec = { (ago: TimeInterval) in Int64(now.addingTimeInterval(-ago).timeIntervalSince1970) }
        let (home, database) = try devinFixture("""
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden) VALUES
          ('calm-fox', '/Users/me/droppy', 'windsurf', 'swe-2-max', 'bypass', \(sec(3600)), \(sec(20)), 'Fix the tile click', 0),
          ('quiet-owl', '/Users/me/site', 'windsurf', 'swe-2-max', 'bypass', \(sec(7200)), \(sec(300)), 'Tidy the README', 0),
          ('stale-cat', '/Users/me/old', 'windsurf', 'swe-2-max', 'bypass', \(sec(8000)), \(sec(1800)), 'Old work', 0),
          ('gone-dog', '/Users/me/closed', 'windsurf', 'swe-2-max', 'bypass', \(sec(8000)), \(sec(60)), 'Closed session', 0),
          ('secret-bat', '/Users/me/hidden', 'windsurf', 'swe-2-max', 'bypass', \(sec(8000)), \(sec(60)), 'Hidden', 1);
        INSERT INTO live_row_times VALUES ('calm-fox', 'tool:exec:0#b1f7b4', '2026-11-22T18:00:00.120000+00:00');
        """)
        try lock("calm-fox", pid: 4242, home: home)
        try lock("quiet-owl", pid: 4343, home: home)
        try lock("stale-cat", pid: 4545, home: home)
        // gone-dog has no lock: the session was closed. secret-bat is hidden.

        let rows = SQLiteJSON.rows(database, DevinAgentReader.query(since: now.addingTimeInterval(-900)))
        let sessions = DevinAgentReader.sessions(rows: rows, now: now, doneFor: 900, home: home) { [4242, 4343, 4545].contains($0) }
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        XCTAssertEqual(Set(byID.keys), ["devin-calm-fox", "devin-quiet-owl"],
                       "expired, un-locked and hidden sessions stay out")
        let work = try XCTUnwrap(byID["devin-calm-fox"])
        XCTAssertTrue(work.isWorking)
        XCTAssertEqual(work.tool, .devin)
        XCTAssertEqual(work.activity, "Running a command")
        XCTAssertEqual(work.project, "droppy")
        XCTAssertEqual(work.task, "Fix the tile click")
        XCTAssertEqual(work.nativeSessionID, "calm-fox")
        XCTAssertEqual(work.processID, 4242)
        XCTAssertEqual(work.repoPath, "/Users/me/droppy")
        XCTAssertTrue(work.tool.isObserveOnly, "no hook exists, so observe only")
        XCTAssertEqual(work.statusSince, DevinAgentReader.isoDate("2026-11-22T18:00:00.120000+00:00"))

        let idle = try XCTUnwrap(byID["devin-quiet-owl"])
        XCTAssertFalse(idle.isWorking)
        XCTAssertNil(idle.activity)
        XCTAssertEqual(idle.task, "Tidy the README")
    }

    func testDevinLiveRowBeatsAnOldHorizonAndMissingTitles() throws {
        let now = Date()
        let sec = { (ago: TimeInterval) in Int64(now.addingTimeInterval(-ago).timeIntervalSince1970) }
        // A >15-minute command writes no new rows, so last_activity_at goes
        // stale while the work is still real — the EXISTS clause must keep it.
        let (home, database) = try devinFixture("""
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden) VALUES
          ('long-run', '/Users/me/app', 'windsurf', 'swe-2-max', 'bypass', \(sec(3600)), \(sec(2000)), NULL, 0);
        INSERT INTO live_row_times VALUES ('long-run', 'tool:exec:0#fff', '2026-11-22T17:30:00+00:00');
        """)
        try lock("long-run", pid: 5151, home: home)

        let rows = SQLiteJSON.rows(database, DevinAgentReader.query(since: now.addingTimeInterval(-900)))
        let sessions = DevinAgentReader.sessions(rows: rows, now: now, doneFor: 900, home: home) { $0 == 5151 }
        let session = try XCTUnwrap(sessions.first)
        XCTAssertTrue(session.isWorking, "a live row keeps a stale-timestamp session working")
        XCTAssertEqual(session.task, "Working in app", "a NULL title falls back to the project")
    }

    func testDevinRecycledPidIsNotTheSession() throws {
        let now = Date()
        let sec = { (ago: TimeInterval) in Int64(now.addingTimeInterval(-ago).timeIntervalSince1970) }
        let (home, database) = try devinFixture("""
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden) VALUES
          ('zombie-owl', '/Users/me/app', 'windsurf', 'swe-2-max', 'bypass', \(sec(3600)), \(sec(30)), 'Came back to life', 0),
          ('real-fox', '/Users/me/app', 'windsurf', 'swe-2-max', 'bypass', \(sec(3600)), \(sec(30)), 'Still here', 0),
          ('mystery-bat', '/Users/me/app', 'windsurf', 'swe-2-max', 'bypass', \(sec(3600)), \(sec(30)), 'Unreadable start', 0);
        """)
        try lock("zombie-owl", pid: 7777, home: home)
        try lock("real-fox", pid: 8888, home: home)
        try lock("mystery-bat", pid: 9999, home: home)
        let lockTime = { (id: String) in
            (try? DevinAgentReader.locksDirectory(home: home).appendingPathComponent("\(id).lock")
                .resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
        }
        let rows = SQLiteJSON.rows(database, DevinAgentReader.query(since: now.addingTimeInterval(-900)))
        let sessions = DevinAgentReader.sessions(rows: rows, now: now, doneFor: 900, home: home,
            isAlive: { [7777, 8888, 9999].contains($0) },
            procStarted: { pid in
                // 7777: an unrelated process started an hour after the lock was
                // written — a recycled pid. 8888: the session's real owner,
                // started with the lock. 9999: start time unreadable —
                // liveness alone must decide, so it stays.
                pid == 7777 ? lockTime("zombie-owl").addingTimeInterval(3600) : (pid == 8888 ? lockTime("real-fox") : nil)
            })
        XCTAssertEqual(Set(sessions.map(\.id)), ["devin-real-fox", "devin-mystery-bat"],
                       "a live process that recycled the dead owner's pid isn't the session")
    }

    func testDevinLockPidRejectsBadIdsAndWords() throws {
        let home = root.appendingPathComponent("locks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: DevinAgentReader.locksDirectory(home: home), withIntermediateDirectories: true)
        try lock("fine-cat", pid: 4242, home: home)
        XCTAssertEqual(DevinAgentReader.lockPID(session: "fine-cat", home: home), 4242)
        XCTAssertNil(DevinAgentReader.lockPID(session: "missing", home: home))
        XCTAssertNil(DevinAgentReader.lockPID(session: "../escape", home: home),
                     "a hostile id can't leave the locks folder")
        XCTAssertEqual(DevinAgentReader.activity("tool:exec:0#a"), "Running a command")
        XCTAssertEqual(DevinAgentReader.activity("tool:read:0#a"), "Reading")
        XCTAssertEqual(DevinAgentReader.activity("tool:web_search:0#a"), "Searching the web")
        XCTAssertEqual(DevinAgentReader.activity("text:2#a"), "Writing a reply")
        XCTAssertEqual(DevinAgentReader.activity("thought:0#a"), "Thinking")
        XCTAssertNotNil(DevinAgentReader.isoDate("2026-11-22T18:08:04.884834+00:00"))
        XCTAssertNil(DevinAgentReader.isoDate("not a date"))
        XCTAssertEqual(AgentActivityReader.t3Tool("devin"), .devin, "a Devin run inside T3 is named")
        XCTAssertEqual(AgentVisibility.key(.devin), "settings.agents.show.devin")
    }

    func testT3QueryLimitsRunsBeforeThePerRowColumns() {
        // The live columns are nine correlated subqueries; the LIMIT must trim
        // the candidate set first or they evaluate for every run in the window.
        let query = AgentActivityReader.t3Query(since: Date(), liveColumns: "NULL AS item")
        guard let limit = query.range(of: "LIMIT 60) r"),
              let join = query.range(of: "JOIN orchestration_v2_projection_threads") else {
            return XCTFail("t3Query lost its inner limit or its threads join")
        }
        XCTAssertLessThan(limit.lowerBound, join.lowerBound,
                          "LIMIT 60 must sit inside the runs subquery, before the join")
        XCTAssertTrue(query.contains("t.deleted_at IS NULL"), "deleted threads still filtered out")
    }

    func testDropHapticFollowsTheHapticsSetting() {
        let domain = "haptics-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        XCTAssertTrue(DroppyHaptics.shouldPerform(in: defaults), "on by default")
        defaults.set(false, forKey: SettingsKey.hapticFeedback)
        XCTAssertFalse(DroppyHaptics.shouldPerform(in: defaults), "off silences the tick")
        defaults.set(true, forKey: SettingsKey.hapticFeedback)
        XCTAssertTrue(DroppyHaptics.shouldPerform(in: defaults))
    }

    func testStoreAndT3ReadsMergeFromOneHome() async throws {
        // Provider reads run in parallel; a home with both stores must still
        // yield both sessions, not one side of the race.
        let fixture = try devinFixture("""
        INSERT INTO sessions (id, working_directory, backend_type, model, agent_mode, created_at, last_activity_at, title, hidden)
          VALUES ('a1b2c3', '/tmp/proj', 'cli', 'swe', 'auto', 1, 9999999999, 'Fix login', 0);
        """)
        try lock("a1b2c3", pid: getpid(), home: fixture.home)
        let t3dir = fixture.home.appendingPathComponent(".t3/userdata", isDirectory: true)
        try FileManager.default.createDirectory(at: t3dir, withIntermediateDirectories: true)
        let now = ISO8601DateFormatter()
        now.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        try sqlite(t3dir.appendingPathComponent("statev2.sqlite"), """
        CREATE TABLE orchestration_v2_projection_messages (run_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, status TEXT, provider TEXT, requested_at TEXT, completed_at TEXT);
        CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, run_id TEXT, ordinal INTEGER, type TEXT, status TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, kind TEXT, status TEXT, created_at TEXT);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t9', NULL, 'Ship it', '\(now.string(from: Date()))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r9', 't9', 'running', 'codex', '\(now.string(from: Date()))', NULL);
        """)
        let ids = await AgentActivityReader(home: fixture.home, isAlive: { _ in true }).sessions(now: Date()).map(\.id)
        XCTAssertTrue(ids.contains("devin-a1b2c3"), "Devin session survives the parallel merge")
        XCTAssertTrue(ids.contains("t3-t9"), "T3 session survives the parallel merge")
    }
}
