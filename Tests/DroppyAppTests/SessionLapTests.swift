import XCTest
@testable import DroppyApp

/// Section 5: laps from Claude Code and Codex logs, cards with lanes, trims,
/// splits, hides, honest numbers and masked sharing.
final class SessionLapTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("laps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func isoDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private func iso(_ offset: TimeInterval) -> String {
        isoDate(t0.addingTimeInterval(offset))
    }

    private func write(_ name: String, _ lines: [[String: Any]]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try write(lines, to: url)
        return url
    }

    private func write(_ lines: [[String: Any]], to url: URL) throws {
        let text = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testClaudeLogBecomesALapWithStepInsCommitsAndNoGuessedHandsOn() throws {
        let base: [String: Any] = ["cwd": "/Users/me/shop", "sessionId": "ABC"]
        func user(_ offset: TimeInterval, _ content: Any) -> [String: Any] {
            base.merging(["type": "user", "timestamp": iso(offset), "message": ["role": "user", "content": content]]) { $1 }
        }
        func tool(_ offset: TimeInterval, _ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] {
            base.merging(["type": "assistant", "timestamp": iso(offset),
                          "message": ["role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]]]) { $1 }
        }
        func result(_ offset: TimeInterval, _ id: String, _ output: String, error: Bool = false) -> [String: Any] {
            user(offset, [["type": "tool_result", "tool_use_id": id, "content": output, "is_error": error]])
        }
        let file = try write("ABC.jsonl", [
            ["type": "custom-title", "customTitle": "# Task: Fix double checkout submission", "sessionId": "ABC"],
            user(0, "Fix double checkout submission"),
            tool(10, "r1", "Read", ["file_path": "/Users/me/shop/src/checkout.ts"]),
            tool(40, "e1", "Edit", ["file_path": "/Users/me/shop/src/checkout.ts"]),
            tool(60, "b1", "Bash", ["command": "export STRIPE_KEY=sk_live_abcdefgh1234 && npm test"]),
            result(90, "b1", "1 failing", error: true),
            user(900, "use the staging database"),
            tool(960, "e2", "Write", ["file_path": "/Users/me/shop/src/db.ts"]),
            tool(1000, "b2", "Bash", ["command": "git commit -am 'Fix checkout'"]),
            result(1010, "b2", "[main 1a2b3c4] Fix checkout\n 2 files changed"),
        ])
        let lap = try XCTUnwrap(SessionLapReader.claudeLap(file, since: t0.addingTimeInterval(-60)))
        XCTAssertEqual(lap.id, "claude-abc")
        XCTAssertEqual(lap.source, .log)
        XCTAssertEqual(lap.task, "Fix double checkout submission")
        XCTAssertEqual(lap.repoPath, "/Users/me/shop")
        XCTAssertEqual(lap.stepIns, 1, "the second prompt is a step-in")
        XCTAssertEqual(lap.commits, ["1a2b3c4"])
        XCTAssertEqual(lap.filesModified, 2)
        XCTAssertNil(lap.handsOnSeconds, "logs don't measure hands-on time")
        // 10+30+30 (+result 30) agent seconds, the 810s wait for you isn't agent time, then 60+40+10.
        XCTAssertEqual(lap.agentSeconds, 90 + 110, accuracy: 0.5)
        let texts = lap.steps.map(\.text)
        XCTAssertEqual(texts.first, "You asked: Fix double checkout submission")
        XCTAssertTrue(texts.contains("You: use the staging database"))
        XCTAssertTrue(texts.contains { $0.hasPrefix("Failed: export STRIPE_KEY=\(SecretRedactor.mask)") }, "\(texts)")
        XCTAssertEqual(texts.last, "Committed \u{00B7} 2 files")
        XCTAssertFalse(texts.joined().contains("sk_live"))
    }

    func testMetricsOnlyLapKeepsCountsWithoutBuildingSteps() throws {
        let events = [
            LogEvent(kind: .prompt("Fix it"), date: t0),
            LogEvent(kind: .agent, date: t0.addingTimeInterval(10)),
            LogEvent(kind: .prompt("Use staging"), date: t0.addingTimeInterval(20)),
            LogEvent(kind: .edit(["/r/a.swift"]), date: t0.addingTimeInterval(30)),
            LogEvent(kind: .ran("git commit -m fix", exitCode: 0, output: "[main 1a2b3c4] fix"), date: t0.addingTimeInterval(40)),
        ]
        let lap = try XCTUnwrap(LapBuilder.lap(id: "claude-a", kind: .claude, repo: "/r", title: "Fix it", events: events, source: .log, recordsSteps: false))
        XCTAssertEqual(lap.stepIns, 1)
        XCTAssertEqual(lap.commits, ["1a2b3c4"])
        XCTAssertEqual(lap.filesModified, 1)
        XCTAssertEqual(lap.agentSeconds, 30, accuracy: 0.001, "prompt events themselves start a wait, but following work counts")
        XCTAssertTrue(lap.steps.isEmpty, "AI Stats does not need replay text")
        XCTAssertTrue(lap.editedPaths.isEmpty, "metrics-only laps do not pay for overlap bookkeeping")
    }

    func testCodexLogBecomesALap() throws {
        func item(_ offset: TimeInterval, _ item: [String: Any]) -> [String: Any] {
            ["timestamp": iso(offset), "type": "event_msg", "payload": ["type": "item_completed", "item": item]]
        }
        let file = try write("rollout.jsonl", [
            ["timestamp": iso(0), "type": "session_meta", "payload": ["id": "01A1", "cwd": "/Users/me/api"]],
            item(1, ["type": "UserMessage", "content": [["type": "text", "text": "# AGENTS.md instructions for /Users/me/api"]]]),
            item(2, ["type": "UserMessage", "content": [["type": "text", "text": "Migrate billing API to v2"]]]),
            item(30, ["type": "CommandExecution", "command": ["/bin/zsh", "-lc", "psql staging -f migrate.sql"], "exit_code": 0]),
            item(60, ["type": "FileChange", "changes": ["/Users/me/api/a.ts": ["type": "update"], "/Users/me/api/b.ts": ["type": "add"]]]),
            item(80, ["type": "CommandExecution", "command": ["/bin/zsh", "-lc", "git commit -m v2"], "exit_code": 0,
                      "aggregated_output": "[main (root-commit) 9f8e7d6] v2"]),
        ])
        let lap = try XCTUnwrap(SessionLapReader.codexLap(file, since: t0.addingTimeInterval(-60)))
        XCTAssertEqual(lap.id, "codex-01a1")
        XCTAssertEqual(lap.kind, .codex)
        XCTAssertEqual(lap.task, "Migrate billing API to v2", "injected AGENTS.md isn't the task")
        XCTAssertEqual(lap.commits, ["9f8e7d6"])
        XCTAssertEqual(lap.steps.map(\.text), ["You asked: Migrate billing API to v2", "Ran psql staging -f migrate.sql",
                                                "Edited a.ts, b.ts", "Committed \u{00B7} 2 files"])
        XCTAssertNil(SessionLapReader.codexLap(file, since: t0.addingTimeInterval(3600)), "nothing in the window")
    }

    private func lap(_ id: String, repo: String = "/r/shop", start: TimeInterval, end: TimeInterval, handsOn: Double? = nil,
                     steps: [Lap.Step] = [], commits: [String] = []) -> Lap {
        Lap(id: id, kind: .claude, repoPath: repo, task: id, startedAt: t0.addingTimeInterval(start), endedAt: t0.addingTimeInterval(end),
            agentSeconds: end - start, handsOnSeconds: handsOn, stepIns: steps.filter(\.isStepIn).count, commits: commits,
            filesModified: 0, steps: steps)
    }

    func testCardsGroupOverlappingSessionsInOneRepoAndHookLapsWin() {
        let hook = lap("abc", start: 0, end: 600, handsOn: 60)
        let logged = [lap("claude-abc", start: 0, end: 600), lap("codex-x", start: 300, end: 1500), lap("claude-y", start: 9000, end: 9600),
                      lap("claude-z", repo: "/r/api", start: 100, end: 200)]
        let merged = LapBoard.merge(hook: [hook], log: logged)
        XCTAssertEqual(merged.map(\.id), ["abc", "codex-x", "claude-y", "claude-z"])
        let cards = LapBoard.cards(merged)
        XCTAssertEqual(cards.count, 3)
        let shop = cards.first { $0.lanes.count == 2 }!
        XCTAssertEqual(shop.lanes.map(\.id), ["abc", "codex-x"])
        XCTAssertEqual(shop.span, 1500)
        XCTAssertEqual(shop.handsOnSeconds, 60)
        XCTAssertNil(cards.first { $0.id == "claude-y" }?.handsOnSeconds, "missing stays missing")
    }

    func testTrimSplitAndHide() {
        let steps: [Lap.Step] = [.init(kind: .prompt, text: "You asked: x", date: t0), .init(kind: .edit, text: "Edited a", date: t0.addingTimeInterval(100)),
                                 .init(kind: .steered, text: "You: y", date: t0.addingTimeInterval(1000)), .init(kind: .committed, text: "Committed", date: t0.addingTimeInterval(1100))]
        let card = LapBoard.cards([lap("a", start: 0, end: 1200, handsOn: 30, steps: steps, commits: ["1a2b3c4"])])
        var edits = LapEdits()
        edits.splits["a"] = [t0.addingTimeInterval(600)]
        let parts = LapBoard.apply(edits, to: card)
        XCTAssertEqual(parts.map(\.id), ["a#1", "a#2"])
        XCTAssertEqual(parts[1].stepIns, 1)
        XCTAssertEqual(parts[1].commits, ["1a2b3c4"])
        XCTAssertEqual(parts[0].commits, [])
        XCTAssertNil(parts[0].handsOnSeconds, "a cut can't keep hands-on time honestly")

        edits.hidden = ["a#2"]
        XCTAssertEqual(LapBoard.apply(edits, to: card).map(\.id), ["a#1"])
        XCTAssertEqual(LapBoard.apply(edits, to: card, showHidden: true).count, 2)

        var trim = LapEdits()
        trim.trims["a"] = .init(start: t0.addingTimeInterval(50), end: t0.addingTimeInterval(500))
        let trimmed = LapBoard.apply(trim, to: card)
        XCTAssertEqual(trimmed.first?.span, 450)
        XCTAssertEqual(trimmed.first?.lanes.first?.steps.map(\.text), ["Edited a"])
        XCTAssertLessThanOrEqual(trimmed.first?.agentSeconds ?? .infinity, 450)
    }

    func testASliceKeepsTheCommitsThatHappenedInsideItNotTheFirstOnes() {
        let steps: [Lap.Step] = [.init(kind: .prompt, text: "You asked: x", date: t0),
                                 .init(kind: .committed, text: "Committed", date: t0.addingTimeInterval(100)),
                                 .init(kind: .edit, text: "Edited b", date: t0.addingTimeInterval(700)),
                                 .init(kind: .committed, text: "Committed", date: t0.addingTimeInterval(1100))]
        let card = LapBoard.cards([lap("a", start: 0, end: 1200, steps: steps, commits: ["1a2b3c4", "5e6f7a8"])])

        var edits = LapEdits()
        edits.splits["a"] = [t0.addingTimeInterval(600)]
        let parts = LapBoard.apply(edits, to: card)
        XCTAssertEqual(parts[0].lanes.flatMap(\.commits), ["1a2b3c4"])
        XCTAssertEqual(parts[1].lanes.flatMap(\.commits), ["5e6f7a8"],
                       "the second part committed the second hash, not the first again")

        var trim = LapEdits()
        trim.trims["a"] = .init(start: t0.addingTimeInterval(600), end: t0.addingTimeInterval(1200))
        let trimmed = LapBoard.apply(trim, to: card)
        XCTAssertEqual(trimmed.first?.lanes.flatMap(\.commits), ["5e6f7a8"],
                       "a leading trim keeps the later commit, not the one it cut away")
    }

    func testFocusAndDriftComeFromTheTimeline() {
        let steps: [Lap.Step] = [.init(kind: .edit, text: "", date: t0.addingTimeInterval(60)), .init(kind: .ran, text: "", date: t0.addingTimeInterval(120)),
                                 .init(kind: .ran, text: "", date: t0.addingTimeInterval(1320))]
        let card = LapBoard.cards([lap("a", start: 0, end: 1500, steps: steps)])[0]
        XCTAssertEqual(card.driftSeconds, 1200)
        XCTAssertEqual(card.focus ?? 0, 0.2, accuracy: 0.001)
        XCTAssertNil(LapBoard.cards([lap("b", start: 0, end: 60)])[0].focus, "too little to judge")
    }

    func testSharingMasksSecretsPathsLoginsAndHosts() {
        let masked = ShareMask.mask("export STRIPE_KEY=sk_live_7f3a9c21abcd; ssh arush@build-01.local; open /Users/arush/acme; ping 10.0.0.12")
        XCTAssertFalse(masked.contains("sk_live"))
        XCTAssertFalse(masked.contains("arush"))
        XCTAssertFalse(masked.contains("build-01"))
        XCTAssertFalse(masked.contains("10.0.0.12"))
        XCTAssertTrue(masked.contains("open ~/acme"), masked)
        let laps = [lap("a", repo: "/Users/arush/acme", start: 0, end: 600)]
        let json = LapExport.render(laps, level: .replay, format: .json)
        XCTAssertTrue(json.contains("\"hands_on_minutes\" : null"), json)
        XCTAssertEqual(LapExport.totals(laps).handsOnText, "\u{2014}")
    }

    func testSharePreviewShowsOnlyTheMaskedTextAndMarksWhatChanged() {
        let raw = "export STRIPE_KEY=sk_live_7f3a9c21abcd; ssh arush@build-01.local; open /Users/arush/acme; ping 10.0.0.12"
        let segments = ShareMask.segments(raw)
        // The preview is exactly what gets copied, never the original.
        XCTAssertEqual(segments.map(\.text).joined(), ShareMask.mask(raw))
        XCTAssertTrue(segments.filter(\.masked).map(\.text).allSatisfy { !$0.contains("sk_live") && !$0.contains("arush") })
        XCTAssertTrue(segments.contains { $0.masked && $0.text == "~" })
        XCTAssertTrue(segments.contains { !$0.masked && $0.text.contains("export STRIPE_KEY=") })
        XCTAssertEqual(ShareMask.segments("Ran npm test"), [ShareMask.Segment(text: "Ran npm test", masked: false)])

        var lane = lap("a", repo: "/Users/arush/acme", start: 0, end: 600)
        lane.steps = [
            .init(kind: .ran, text: "Ran npm test", date: Date()),
            .init(kind: .ran, text: SecretRedactor.redact("Ran export STRIPE_KEY=sk_live_7f3a9c21abcd"), date: Date()),
            .init(kind: .read, text: "Read /Users/arush/acme/a.ts", date: Date()),
            .init(kind: .read, text: "Read /Users/arush/acme/a.ts", date: Date()),
        ]
        let lines = ShareMask.previewLines([lane])
        XCTAssertEqual(lines.count, 2, "only lines sharing changes, once each")
        XCTAssertEqual(lines.first?.map(\.text).joined(), "Ran export STRIPE_KEY=\u{2022}\u{2022}\u{2022}\u{2022}")
    }

    func testIncrementalReadCompletesPendingCommandsWithoutDuplicatingThem() async throws {
        let home = folder.appendingPathComponent("home")
        let claudeFolder = home.appendingPathComponent(".claude/projects/-Users-me-shop")
        try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
        let file = claudeFolder.appendingPathComponent("ABC.jsonl")
        let now = Date()
        let base: [String: Any] = ["cwd": "/Users/me/shop", "sessionId": "ABC"]
        let prompt = base.merging(["type": "user", "timestamp": isoDate(now), "message": ["role": "user", "content": "Run the tests"]]) { $1 }
        let bash = base.merging(["type": "assistant", "timestamp": isoDate(now.addingTimeInterval(1)),
                                 "message": ["role": "assistant", "content": [["type": "tool_use", "id": "b1", "name": "Bash", "input": ["command": "npm test"]]]]]) { $1 }
        try write([prompt, bash], to: file)

        let reader = SessionLapReader(home: home)
        let beforeLaps = await reader.laps(since: now.addingTimeInterval(-10), hidden: [])
        let before = try XCTUnwrap(beforeLaps.first)
        XCTAssertEqual(before.steps.filter { $0.kind == .ran || $0.kind == .failed }.count, 1, "the running command counts once")

        let result = base.merging(["type": "user", "timestamp": isoDate(now.addingTimeInterval(5)),
                                   "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "b1", "content": "ok", "is_error": false]]]]) { $1 }
        let resultLine = String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self) + "\n"
        try ((try String(contentsOf: file, encoding: .utf8)) + resultLine).write(to: file, atomically: true, encoding: .utf8)
        let afterLaps = await reader.laps(since: now.addingTimeInterval(-10), hidden: [])
        let after = try XCTUnwrap(afterLaps.first)
        let runs = after.steps.filter { $0.kind == .ran || $0.kind == .failed }
        XCTAssertEqual(runs.map(\.text), ["Ran npm test"], "the completed command replaces the pending one instead of duplicating it")
    }

    func testIncrementalReadDoesNotLoseAPartiallyWrittenLine() async throws {
        let home = folder.appendingPathComponent("home")
        let claudeFolder = home.appendingPathComponent(".claude/projects/-Users-me-shop")
        try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
        let file = claudeFolder.appendingPathComponent("ABC.jsonl")
        let now = Date()
        func user(_ date: Date, _ text: String) -> [String: Any] {
            ["type": "user", "timestamp": isoDate(date), "cwd": "/Users/me/shop", "sessionId": "ABC",
             "message": ["role": "user", "content": text]]
        }
        try write([user(now, "First request")], to: file)
        let reader = SessionLapReader(home: home)
        _ = await reader.laps(since: now.addingTimeInterval(-10), hidden: [])

        let secondLine = String(decoding: try JSONSerialization.data(withJSONObject: user(now.addingTimeInterval(10), "Second request")), as: UTF8.self)
        let split = secondLine.index(secondLine.startIndex, offsetBy: secondLine.count / 2)
        try ((try String(contentsOf: file, encoding: .utf8)) + String(secondLine[..<split])).write(to: file, atomically: true, encoding: .utf8)
        let partialLaps = await reader.laps(since: now.addingTimeInterval(-10), hidden: [])
        let partial = try XCTUnwrap(partialLaps.first)
        XCTAssertEqual(partial.stepIns, 0, "half a JSON record is not a prompt yet")

        try ((try String(contentsOf: file, encoding: .utf8)) + String(secondLine[split...]) + "\n").write(to: file, atomically: true, encoding: .utf8)
        let completedLaps = await reader.laps(since: now.addingTimeInterval(-10), hidden: [])
        let completed = try XCTUnwrap(completedLaps.first)
        XCTAssertEqual(completed.stepIns, 1, "the completed record is read once its newline arrives")
        XCTAssertTrue(completed.steps.map(\.text).contains("You: Second request"))
    }

    func testCachedParsedLogIsRecutForEachWindowWithoutReparsing() async throws {
        let home = folder.appendingPathComponent("home")
        let claudeFolder = home.appendingPathComponent(".claude/projects/-Users-me-shop")
        try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
        let file = claudeFolder.appendingPathComponent("ABC.jsonl")
        let now = Date()
        func user(_ date: Date, _ text: String) -> [String: Any] {
            ["type": "user", "timestamp": isoDate(date), "cwd": "/Users/me/shop", "sessionId": "ABC",
             "message": ["role": "user", "content": text]]
        }
        func agent(_ date: Date) -> [String: Any] {
            ["type": "assistant", "timestamp": isoDate(date), "cwd": "/Users/me/shop", "sessionId": "ABC",
             "message": ["role": "assistant", "content": [["type": "text", "text": "Working"]]]]
        }
        try write([
            user(now.addingTimeInterval(-100), "First request"),
            agent(now.addingTimeInterval(-90)),
            user(now.addingTimeInterval(-20), "Second request"),
            agent(now.addingTimeInterval(-10)),
        ], to: file)

        let reader = SessionLapReader(home: home)
        let wide = await reader.laps(since: now.addingTimeInterval(-120), hidden: [])
        let wideLap = try XCTUnwrap(wide.first)
        XCTAssertEqual(wideLap.stepIns, 1)
        XCTAssertEqual(wideLap.agentSeconds, 20, accuracy: 0.5)
        XCTAssertEqual(wideLap.startedAt.timeIntervalSince1970, now.addingTimeInterval(-100).timeIntervalSince1970, accuracy: 0.01)

        // chmod changes neither the file's content nor its content-modification
        // date. If the second read reparsed instead of using the cached events,
        // it would see no lines and produce no lap at all.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        let narrow = await reader.laps(since: now.addingTimeInterval(-30), hidden: [])
        let narrowLap = try XCTUnwrap(narrow.first, "the unchanged file should come from cached parsed events")
        XCTAssertEqual(narrowLap.stepIns, 0, "the second prompt starts the narrower window, so it is not a step-in")
        XCTAssertEqual(narrowLap.agentSeconds, 10, accuracy: 0.5)
        XCTAssertEqual(narrowLap.startedAt.timeIntervalSince1970, now.addingTimeInterval(-20).timeIntervalSince1970, accuracy: 0.01)
    }

    func testReaderMergesClaudeAndCodexLogsFromOneHomeInOrder() async throws {
        let home = folder.appendingPathComponent("home")
        let claudeFolder = home.appendingPathComponent(".claude/projects/-Users-me-shop")
        try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
        let claudeLines = [
            ["type": "user", "timestamp": iso(0), "cwd": "/Users/me/shop", "sessionId": "ABC",
             "message": ["role": "user", "content": "Fix the stats"]],
            ["type": "assistant", "timestamp": iso(10), "cwd": "/Users/me/shop", "sessionId": "ABC",
             "message": ["role": "assistant", "content": [["type": "text", "text": "Working"]]]],
        ]
        let claudeText = try claudeLines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
        try claudeText.write(to: claudeFolder.appendingPathComponent("ABC.jsonl"), atomically: true, encoding: .utf8)

        let day = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let codexFolder = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0))
        try FileManager.default.createDirectory(at: codexFolder, withIntermediateDirectories: true)
        let codexLines: [[String: Any]] = [
            ["timestamp": iso(0), "type": "session_meta", "payload": ["id": "X", "cwd": "/Users/me/api"]],
            ["timestamp": iso(1), "type": "event_msg", "payload": ["type": "item_completed", "item": ["type": "UserMessage", "content": [["type": "text", "text": "Ship it"]]]]],
            ["timestamp": iso(2), "type": "event_msg", "payload": ["type": "item_completed", "item": ["type": "AgentMessage"]]],
        ]
        let codexText = try codexLines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
        try codexText.write(to: codexFolder.appendingPathComponent("rollout.jsonl"), atomically: true, encoding: .utf8)

        let laps = await SessionLapReader(home: home).laps(since: Date().addingTimeInterval(-3600), hidden: [])
        XCTAssertEqual(laps.map(\.id), ["claude-abc", "codex-x"])
        XCTAssertEqual(laps.map(\.task), ["Fix the stats", "Ship it"])
    }

    func testHiddenFoldersMatchWholePathComponents() {
        XCTAssertTrue(LapPrivacy.isHidden("/Users/me/secret/app", hidden: ["/Users/me/secret"]))
        XCTAssertTrue(LapPrivacy.isHidden("/Users/me/secret", hidden: ["/Users/me/secret/"]))
        XCTAssertFalse(LapPrivacy.isHidden("/Users/me/secrets", hidden: ["/Users/me/secret"]))
    }

    func testCommitDetection() {
        XCTAssertTrue(LapBuilder.isCommit("git add . && git commit -m x"))
        XCTAssertTrue(LapBuilder.isCommit("git -C /r commit -am x"))
        XCTAssertFalse(LapBuilder.isCommit("git log --grep commit"))
        XCTAssertEqual(LapBuilder.commitHash("[feature/x 0123abc] msg"), "0123abc")
    }
}
