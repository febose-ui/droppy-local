import AppKit
import Combine
import CoreAudio
import XCTest
@testable import DroppyApp

@MainActor
extension SettingsTests {
    func testBundleCarriesItsOwnIdentity() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DroppyApp/Resources/Info.plist")
        let plist = try XCTUnwrap(NSDictionary(contentsOf: url))
        XCTAssertEqual(plist["CFBundleIdentifier"] as? String, AppIdentity.bundleID)
        XCTAssertEqual(plist["CFBundleName"] as? String, AppIdentity.displayName)
        XCTAssertNotEqual(AppIdentity.bundleID, AppIdentity.legacyBundleID)
    }

    func testAgentPollBacksOffWhenNothingRuns() {
        XCTAssertEqual(AgentMonitor.pollInterval(working: 0, idle: 0, pageVisible: true, quietPolls: 9), 3)
        XCTAssertEqual(AgentMonitor.pollInterval(working: 2, idle: 1, pageVisible: false, quietPolls: 0), 10)
        XCTAssertEqual(AgentMonitor.pollInterval(working: 0, idle: 3, pageVisible: false, quietPolls: 0), 30)
        let quiet = (1...8).map { AgentMonitor.pollInterval(working: 0, idle: 0, pageVisible: false, quietPolls: $0) }
        XCTAssertEqual(quiet.first, 20)
        XCTAssertEqual(quiet, quiet.sorted(), "never speeds up while nothing runs")
        XCTAssertEqual(quiet.last, 60)
    }

    func testAgentSummaryCountsWorkingAndShowsRequestedTask() {
        XCTAssertNil(AgentSummary([agent("a", working: false)]))
        let summary = AgentSummary([
            agent("a", working: true, task: "Add an agents page", activity: "Editing ShelfPanel.swift"),
            agent("b", .codex, working: true),
            agent("c", working: false),
        ])
        XCTAssertEqual(summary?.working, 2)
        XCTAssertEqual(summary?.task, "Add an agents page")
        XCTAssertEqual(AgentSummary([agent("b", .t3, working: true, task: "Fix the build")])?.task, "Fix the build")
    }

    func testAgentMonitorPublishesOnlyRealChanges() {
        let monitor = AgentMonitor(defaults: freshDefaults())
        var summaries = 0
        let observation = monitor.$summary.dropFirst().sink { _ in summaries += 1 }
        let first = [agent("a", working: true, activity: "Reading a file")]
        monitor.apply(first, announce: false)
        monitor.apply(first, announce: false)
        XCTAssertEqual(summaries, 1)
        XCTAssertEqual(monitor.summary?.working, 1)
        XCTAssertEqual(AgentMonitor.finished(from: first, to: [agent("a", working: false)]).map(\.id), ["a"])
        XCTAssertEqual(AgentMonitor.finished(from: first, to: []).map(\.id), ["a"])
        XCTAssertTrue(AgentMonitor.finished(from: first, to: first).isEmpty)
        withExtendedLifetime(observation) {}
    }

    func testT3AndItsNativeProviderCountOnce() {
        var provider = agent("codex-native", .codex, working: true)
        provider.nativeSessionID = "native-session"
        var t3 = agent("t3-thread", .t3, working: true)
        t3.nativeSessionID = "native-session"
        let independent = agent("codex-other", .codex, working: true)
        XCTAssertEqual(AgentActivityReader.uniqueSessions([provider, t3, independent]).map(\.id), ["t3-thread", "codex-other"])
    }

    func testAgentMenuBarPresenceIsOptInSoDroppyKeepsOneCleanStatusItem() {
        XCTAssertEqual(AgentMenuBarItem.enabledKey, "settings.agents.menuBarItem")
        XCTAssertFalse(AgentMenuBarItem.enabledByDefault,
                       "agent activity belongs in the island unless the owner explicitly asks for menu-bar presence")
    }

    func testAgentMenuReadsWell() {
        let long = agent("a", working: true, task: String(repeating: "word ", count: 30), activity: "Running a command")
        let title = AgentMenuBarItem.title(for: long)
        XCTAssertTrue(title.hasPrefix("Claude Code \u{00B7} droppy \u{2014} word"))
        XCTAssertTrue(title.hasSuffix("\u{2026}"))
        XCTAssertLessThan(title.count, 80)
        let now = Date(timeIntervalSince1970: 1_800_000_600 + 252)
        XCTAssertEqual(AgentMenuBarItem.subtitle(for: long, now: now), "Running a command \u{00B7} working 4m")
        XCTAssertEqual(AgentMenuBarItem.subtitle(for: agent("b", working: false), now: now), "Idle 4m")
        XCTAssertEqual(AgentMenuBarItem.headline([long, agent("b", working: false)]), "1 working \u{00B7} 1 idle")
        var waiting = agent("w", .t3, working: true)
        waiting.waitingFor = "needs your approval"
        XCTAssertEqual(AgentMenuBarItem.headline([waiting, agent("b", working: false)]), "1 needs you \u{00B7} 1 working \u{00B7} 1 idle")
    }

    func testPillMakesRoomForAWorkingAgent() {
        let store = DroppyStore(defaults: freshDefaults())
        store.notes = []
        let plain = store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false)
        let plainStandard = store.compactExtraWidth(hasPhysicalNotch: false, isPlaying: false)
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false, agentsWorking: true), 200,
                       "working agents are compact icons and a count, not a task-length text wing")
        XCTAssertGreaterThan(store.compactExtraWidth(hasPhysicalNotch: false, isPlaying: false, agentsWorking: true), plainStandard)
        XCTAssertGreaterThan(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false, agentsWorking: true), plain)
        // Agents lead the pill (NotchAgent pass 2); music moves to the right wing,
        // so working agents keep the same compact allowance while music plays.
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: true, agentsWorking: true),
                       store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false, agentsWorking: true))
        // A waiting approval outranks everything, Live Activities included.
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: false, isPlaying: true, isLive: true, approvalPending: true), 320)
    }

    func testT3CodeRunsAreReadWithoutTouchingItsDatabase() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("droppy-t3-\(UUID().uuidString)", isDirectory: true)
        let folder = home.appendingPathComponent(".t3/userdata", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let database = folder.appendingPathComponent("statev2.sqlite")

        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func stamp(_ minutesAgo: Double) -> String { formatter.string(from: now.addingTimeInterval(-minutesAgo * 60)) }
        let setup = """
        CREATE TABLE orchestration_v2_projection_messages (run_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, status TEXT, provider TEXT, requested_at TEXT, completed_at TEXT);
        INSERT INTO projection_projects VALUES ('p1', 'chalktutor', '/Users/x/chalktutor');
        INSERT INTO orchestration_v2_projection_threads VALUES ('t1', 'p1', 'Fix the login form', '\(stamp(90))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t2', 'p1', 'Old finished thread', '\(stamp(300))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t3', NULL, 'Just finished', '\(stamp(40))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t4', 'p1', 'Deleted', '\(stamp(40))', '\(stamp(1))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r1', 't1', 'completed', 'opencode', '\(stamp(60))', '\(stamp(55))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r2', 't1', 'running', 'claudeAgent_proxy', '\(stamp(3))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r3', 't2', 'completed', 'opencode', '\(stamp(200))', '\(stamp(190))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r4', 't3', 'completed', 'opencode', '\(stamp(9))', '\(stamp(2))');
        INSERT INTO orchestration_v2_projection_runs VALUES ('r5', 't4', 'running', 'opencode', '\(stamp(2))', NULL);
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, setup]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let before = try Data(contentsOf: database)

        let reader = AgentActivityReader(home: home, isAlive: { _ in false })
        let sessions = await reader.sessions(now: now)
        XCTAssertEqual(sessions.map(\.id), ["t3-t1", "t3-t3"], "working first; the stale and deleted threads are left out")
        XCTAssertEqual(sessions[0].tool, .t3)
        XCTAssertTrue(sessions[0].isWorking)
        XCTAssertEqual(sessions[0].project, "chalktutor")
        XCTAssertEqual(sessions[0].task, "Fix the login form")
        XCTAssertEqual(sessions[0].activity, "Via Claude")
        XCTAssertFalse(sessions[1].isWorking)
        XCTAssertEqual(sessions[1].project, "T3 Code")

        // Read-only: same bytes, and no journal, WAL or shared-memory file beside it.
        XCTAssertEqual(try Data(contentsOf: database), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["statev2.sqlite"])
    }

    func testT3LiveRunsSayWhatTheyAreDoingAndWhenTheyWaitOnYou() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("t3-live-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".t3/userdata", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = folder.appendingPathComponent("statev2.sqlite")
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = { (ago: TimeInterval) in formatter.string(from: now.addingTimeInterval(-ago)) }
        let setup = """
        CREATE TABLE orchestration_v2_projection_messages (run_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT, workspace_root TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, created_at TEXT, deleted_at TEXT);
        CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, status TEXT, provider TEXT, requested_at TEXT, completed_at TEXT);
        CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, run_id TEXT, ordinal INTEGER, type TEXT, status TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, kind TEXT, status TEXT, created_at TEXT);
        INSERT INTO projection_projects VALUES ('p1', 'shop', '/Users/x/shop');
        INSERT INTO orchestration_v2_projection_threads VALUES ('t1', 'p1', 'Fix checkout', '\(stamp(600))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t2', 'p1', 'Ship it', '\(stamp(600))', NULL);
        INSERT INTO orchestration_v2_projection_threads VALUES ('t3', 'p1', 'Gone quiet', '\(stamp(3000))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r1', 't1', 'running', 'codex', '\(stamp(300))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r2', 't2', 'running', 'claudeAgent', '\(stamp(300))', NULL);
        INSERT INTO orchestration_v2_projection_runs VALUES ('r3', 't3', 'running', 'claudeAgent', '\(stamp(2400))', NULL);
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t1', 'r1', 1, 'command_execution', 'completed', '\(stamp(200))', '{"input":"ls"}');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t1', 'r1', 2, 'file_change', 'running', '\(stamp(20))', '{"changes":[{"operation":"update","path":"/Users/x/shop/cart.ts"}]}');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t1', 'r1', 3, 'todo_list', 'running', '\(stamp(10))', '{}');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t2', 'r2', 1, 'reasoning', 'completed', '\(stamp(100))', '{}');
        INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('t2', 'command', 'pending', '\(stamp(90))');
        INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('t1', 'command', 'pending', '\(stamp(5000))');
        INSERT INTO orchestration_v2_projection_turn_items VALUES ('t3', 'r3', 1, 'reasoning', 'completed', '\(stamp(1800))', '{}');
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, setup]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let sessions = await AgentActivityReader(home: home, isAlive: { _ in false }).sessions(now: now)
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        let editing = try XCTUnwrap(byID["t3-t1"])
        XCTAssertEqual(editing.activity, "Editing cart.ts", "the running step, not the todo list that never finishes")
        XCTAssertNil(editing.waitingFor, "a request from before this run doesn't count")
        XCTAssertEqual(try XCTUnwrap(byID["t3-t2"]).waitingFor, "needs your approval")

        let rows = AgentBoard.rows(sessions: sessions, hook: [:], pending: [], now: now)
        let state = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.state) })
        XCTAssertEqual(state["t3-t1"], .running)
        XCTAssertEqual(state["t3-t2"], .waiting)
        XCTAssertEqual(state["t3-t3"], .stuck, "nothing new for half an hour")
    }

    func testClaudeCodexAndT3ExtractRecentStepsAndRedactedReplies() async throws {
        let home = try agentHome()
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = { (ago: TimeInterval) in formatter.string(from: now.addingTimeInterval(-ago)) }

        try writeClaudeSession(home: home, pid: 10, id: "c1", status: "busy", startedAt: now.addingTimeInterval(-600), since: now.addingTimeInterval(-20))
        try writeLines([
            ["type": "user", "timestamp": stamp(500), "message": ["content": "Fix auth flow"]],
            ["type": "assistant", "timestamp": stamp(300), "message": ["content": [["type": "tool_use", "name": "Read", "input": ["file_path": "/r/Auth.swift"]]]]],
            ["type": "assistant", "timestamp": stamp(200), "message": ["content": [["type": "tool_use", "name": "Edit", "input": ["file_path": "/r/Auth.swift"]]]]],
            ["type": "assistant", "timestamp": stamp(100), "message": ["content": [["type": "tool_use", "name": "Bash", "input": ["command": "swift test"]]]]],
            ["type": "assistant", "timestamp": stamp(20), "message": ["content": [["type": "text", "text": "Updated Auth.swift; rotated Bearer ghp_1234567890abcdef1234567890abcdef1234."]]]],
        ], to: home.appendingPathComponent(".claude/projects/-Users-x-my-app/c1.jsonl"))

        let parts = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let codexDir = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
        try writeLines([
            ["type": "session_meta", "timestamp": stamp(400), "payload": ["cwd": "/Users/x/proj", "timestamp": stamp(400)]],
            ["type": "response_item", "timestamp": stamp(350), "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "Check status"]]]],
            ["type": "response_item", "timestamp": stamp(200), "payload": ["type": "function_call", "name": "exec_command", "arguments": #"{"cmd":"git status"}"#]],
            ["type": "event_msg", "timestamp": stamp(40), "payload": ["type": "agent_message", "message": "Repository is clean with token sk-proj-1234567890abcdef1234567890."]],
            ["type": "event_msg", "timestamp": stamp(30), "payload": ["type": "task_complete"]],
        ], to: codexDir.appendingPathComponent("rollout-steps.jsonl"))

        let sessions = await AgentActivityReader(home: home, isAlive: { _ in true }).sessions(now: now)
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        let claude = try XCTUnwrap(byID["claude-c1"])
        XCTAssertEqual(claude.recentSteps.map(\.kind), [.prompt, .read, .edit, .ran])
        XCTAssertEqual(claude.recentSteps.map(\.text), ["You asked: Fix auth flow", "Read Auth.swift", "Edited Auth.swift", "Ran swift test"])
        let claudeReply = try XCTUnwrap(claude.lastReply)
        XCTAssertFalse(claudeReply.contains("ghp_1234567890"))
        XCTAssertTrue(claudeReply.contains("Updated Auth.swift"))

        let codex = try XCTUnwrap(byID["codex-rollout-steps"])
        XCTAssertEqual(codex.recentSteps.map(\.text), ["You asked: Check status", "Ran git status"])
        let codexReply = try XCTUnwrap(codex.lastReply)
        XCTAssertFalse(codexReply.contains("1234567890abcdef"))
        XCTAssertTrue(codexReply.contains("Repository is clean"))
    }

    /// Every control we kept for parity is classified once, with an honest
    /// reason and a pointer to the reader (or the absence of one).
    func testDeadControlAuditIsCompleteAndLabelled() throws {
        XCTAssertEqual(Set(SettingsControlAudit.controls.map(\.id)).count, SettingsControlAudit.controls.count)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/DroppyApp")
        let names = Set((try FileManager.default.subpathsOfDirectory(atPath: root.path)).map { ($0 as NSString).lastPathComponent })
        for control in SettingsControlAudit.controls {
            XCTAssertFalse(control.reason.isEmpty, "\(control.id) needs a one-line reason")
            XCTAssertFalse(control.evidence.isEmpty, "\(control.id) needs a reader/absence citation")
            // An evidence line that names a renamed file is worse than none:
            // it sends the next reader looking for a reader that isn't there.
            let pattern = try NSRegularExpression(pattern: #"([A-Za-z0-9_]+\.swift)"#)
            for match in pattern.matches(in: control.evidence, range: NSRange(control.evidence.startIndex..., in: control.evidence)) {
                guard let range = Range(match.range(at: 1), in: control.evidence) else { continue }
                XCTAssertTrue(names.contains(String(control.evidence[range])),
                              "\(control.id) cites a file that is not in the tree: \(control.evidence[range])")
            }
        }
        // The two pages still coming later each carry a "Coming later" notice
        // that names the missing API and says it isn't in the build.
        let notices = [ComingLater.lockScreen, ComingLater.audioControl]
        for notice in notices {
            XCTAssertEqual(notice.title, "Coming later")
            XCTAssertTrue(notice.detail.localizedCaseInsensitiveContains("build"))
            XCTAssertTrue(notice.detail.localizedCaseInsensitiveContains("yet"))
        }
    }

    /// The lock screen page stays Coming later, while the inert master switch
    /// stays out of the toolbar rather than looking like a broken control.
    func testLockScreenControlsStayComingLaterWithoutAnInertToolbarSwitch() {
        XCTAssertEqual(SettingsControlAudit.state(for: "lockScreen.controls"), .comingLater)
        XCTAssertNil(SettingsControlAudit.state(for: "lockScreen.toolbar"))
        XCTAssertTrue(ComingLater.lockScreen.detail.contains("SkyLight"))
        let defaults = freshDefaults()
        for key in ["lock.highAlert", "lock.artwork", "lock.awake", "lock.screensaver", "settings.lock.enabled"] {
            XCTAssertNil(defaults.object(forKey: key), "\(key) has no reader and no stored value")
        }
    }

    /// dd8f864 made the system-output part real on BOTH surfaces. The footnote
    /// must not claim the whole page is dead while "Use" buttons switch output.
    func testAudioControlWorksForOutputAndIsComingLaterOnlyForApps() {
        XCTAssertEqual(SettingsControlAudit.state(for: "audioControl.systemOutput"), .works)
        XCTAssertEqual(SettingsControlAudit.state(for: "audioControl.perApp"), .comingLater)
        XCTAssertTrue(SettingsControlAudit.audioDetailAdmitsSystemOutputWorks,
                      "the footnote must acknowledge the working system output")
        let evidence = SettingsControlAudit.controls.first { $0.id == "audioControl.systemOutput" }?.evidence ?? ""
        XCTAssertTrue(evidence.contains("AudioControlDetail"))
        XCTAssertTrue(evidence.contains("DropletDetailSheet"), "pane and sheet share the one working view")
    }

    /// Wi-Fi network names are implemented: WifiReader supplies the read and
    /// the audit must not keep claiming no reader exists. The card's states
    /// are only a name, or the honest permission prompt.
    func testWiFiNameStatusTextMapsHonestly() {
        XCTAssertEqual(WiFiNameStatus.text(for: .needsLocationAccess),
                       "Location access needed to read the network name")
        XCTAssertEqual(WiFiNameStatus.text(for: .showingName("Studio")), "Studio")
        XCTAssertEqual(SettingsControlAudit.state(for: "wifiNetworkNames"), .works)
        let record = SettingsControlAudit.controls.first { $0.id == "wifiNetworkNames" }
        XCTAssertTrue(record?.evidence.contains("WifiReader") == true)
        XCTAssertTrue(record?.evidence.contains("NSLocationWhenInUseUsageDescription") == true)
    }
}
