import AppKit
import XCTest
@testable import DroppyApp

/// Section 6: Ask shows the exact actions, runs nothing before approval,
/// then leaves receipts with undo. The Messages API is stubbed.
@MainActor
final class AskTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testDirectCommandsNeedNoAI() {
        XCTAssertEqual(AskCommandParser.parse("timer 10m review the PR")?.first?.input, ["minutes": "10.0", "label": "review the PR"])
        XCTAssertEqual(AskCommandParser.parse("set a timer for 5 minutes for tea")?.first?.input["label"], "tea")
        XCTAssertEqual(AskCommandParser.parse("note call the dentist")?.first?.kind, .saveNote)
        XCTAssertEqual(AskCommandParser.parse("open github.com/anthropics")?.first?.input["url"], "https://github.com/anthropics")
        XCTAssertEqual(AskCommandParser.parse("open Safari")?.first?.kind, .openApp)
        XCTAssertNil(AskCommandParser.parse("grab the standup notes from that page"))
        XCTAssertEqual(AskAction(kind: .startTimer, input: ["minutes": "10", "label": "Review the PR"]).detail, "10 minutes \u{00B7} Review the PR")
        XCTAssertEqual(AskAction(kind: .readWebPage, input: ["url": "https://acme.dev/notes/standup"]).detail, "acme.dev/notes/standup")
    }

    func testToolsAreStrictAndApprovalListsGateShortcutsAndScripts() {
        let none = AskAction.toolDefinitions(shortcuts: [], scripts: [])
        XCTAssertFalse(none.contains { $0["name"] as? String == "run_shortcut" }, "no approved shortcuts, no tool")
        XCTAssertTrue(none.allSatisfy { $0["strict"] as? Bool == true })
        let some = AskAction.toolDefinitions(shortcuts: ["Focus"], scripts: [])
        let shortcut = some.first { $0["name"] as? String == "run_shortcut" }
        let name = ((shortcut?["input_schema"] as? [String: Any])?["properties"] as? [String: Any])?["name"] as? [String: Any]
        XCTAssertEqual(name?["enum"] as? [String], ["Focus"])
    }

    private func response(_ content: [[String: Any]], stop: String = "tool_use") -> Data {
        try! JSONSerialization.data(withJSONObject: ["id": "msg", "type": "message", "role": "assistant", "content": content, "stop_reason": stop])
    }

    final class Calls: @unchecked Sendable {
        var bodies: [[String: Any]] = []
        var headers: [[String: String]] = []
        var queue: [Data] = []
        let lock = NSLock()

        func take(_ request: URLRequest) -> Data {
            lock.withLock {
                bodies.append((try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:])
                headers.append(request.allHTTPHeaderFields ?? [:])
                return queue.isEmpty ? Data() : queue.removeFirst()
            }
        }
    }

    private func session(replies: [Data], calls: Calls) -> (AskSession, DroppyStore) {
        let store = DroppyStore(defaults: TestDefaults.make().defaults)
        let session = AskSession()
        session.store = store
        session.defaults = TestDefaults.make().defaults
        calls.queue = replies
        session.planner = AskPlanner(key: { "sk-ant-test" }, send: { request in
            (calls.take(request), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        return (session, store)
    }

    private func waitFor(_ condition: @escaping () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testClaudeProposesNothingRunsUntilApprovedThenReceiptsUndo() async {
        let calls = Calls()
        let (session, store) = session(replies: [response([
            ["type": "text", "text": "Here's the plan."],
            ["type": "tool_use", "id": "t1", "name": "save_note", "input": ["text": "Standup: ship onboarding Friday"]],
            ["type": "tool_use", "id": "t2", "name": "start_timer", "input": ["minutes": 10, "label": "Review the PR"]],
        ])], calls: calls)
        session.submit("Save the standup and give me ten minutes to review the PR")
        await waitFor { session.phase == .needsYou }
        XCTAssertEqual(session.proposed.map(\.kind), [.saveNote, .startTimer])
        XCTAssertTrue(store.notes.isEmpty, "nothing runs before approval")

        let body = calls.bodies.first ?? [:]
        XCTAssertEqual(body["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual((body["tool_choice"] as? [String: Any])?["type"] as? String, "auto")
        XCTAssertEqual(body["fallbacks"] as? String, "default")
        XCTAssertEqual(calls.headers.first?["anthropic-version"], "2026-10-21")
        XCTAssertEqual(calls.headers.first?["x-api-key"], "sk-ant-test")

        session.approveAll()
        await waitFor { session.phase == .done }
        XCTAssertEqual(session.receipts.map(\.text), ["Saved note in Notes", "Timer running"])
        XCTAssertEqual(store.notes.map(\.text), ["Standup: ship onboarding Friday"])
        XCTAssertEqual(AskTimerCenter.shared.timers.count, 1)

        session.undo(session.receipts[0])
        session.undo(session.receipts[1])
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertTrue(AskTimerCenter.shared.timers.isEmpty)
        XCTAssertTrue(session.receipts.allSatisfy(\.undone))
    }

    func testDenyRunsNothingAndRefusalsSayNo() async {
        let calls = Calls()
        let (session, store) = session(replies: [response([["type": "tool_use", "id": "t", "name": "save_note", "input": ["text": "x"]]]),
                                                 response([], stop: "refusal")], calls: calls)
        session.submit("save x as a note please")
        await waitFor { session.phase == .needsYou }
        session.deny()
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertEqual(session.phase, .idle)
        session.submit("something it won't do")
        await waitFor { if case .failed = session.phase { return true } else { return false } }
        XCTAssertEqual(session.phase, .failed("Claude declined this one."))
    }

    func testWithoutAKeyOnlyDirectCommandsWork() async {
        let (session, store) = session(replies: [], calls: Calls())
        session.planner.key = { nil }
        session.submit("grab the notes from that page")
        guard case .failed = session.phase else { return XCTFail("needs a key") }
        session.submit("note buy milk")
        XCTAssertEqual(session.phase, .needsYou)
        session.approveAll()
        await waitFor { session.phase == .done }
        XCTAssertEqual(store.notes.map(\.text), ["buy milk"])
    }

    func testPlainTextStripsScriptsAndTags() {
        let html = "<html><head><style>p{}</style><script>alert(1)</script></head><body><h1>Standup</h1><p>Ship &amp; test</p></body></html>"
        XCTAssertEqual(AskRunner.plainText(html), "Standup\nShip & test")
    }

    func testCopyUndoRestoresTheClipboard() async {
        let board = TestDefaults.pasteboard()
        board.clearContents()
        board.setString("before", forType: .string)
        let runner = AskRunner(store: DroppyStore(defaults: TestDefaults.make().defaults), approvedShortcuts: [], approvedScripts: [:], pasteboard: board)
        let receipt = await runner.run(AskAction(kind: .copyToClipboard, input: ["text": "after"]))
        XCTAssertEqual(board.string(forType: .string), "after")
        receipt.undo?()
        XCTAssertEqual(board.string(forType: .string), "before")
        let blocked = await runner.run(AskAction(kind: .runShortcut, input: ["name": "Delete Everything"]))
        XCTAssertFalse(blocked.succeeded, "unapproved shortcuts never run")
        let unsafe = await runner.run(AskAction(kind: .openURL, input: ["url": "file:///etc/passwd"]))
        XCTAssertFalse(unsafe.succeeded, "web links only")
    }
}

/// Hold to talk: a configurable shortcut whose release ends listening.
@MainActor
final class HoldToTalkTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testHoldToTalkHasADefaultThatCanBeChangedOrCleared() {
        XCTAssertEqual(ShortcutAction.holdToTalk.title, "Hold to talk to Ask")
        XCTAssertEqual(ShortcutAction.holdToTalk.group, .shelf)
        XCTAssertNotNil(ShortcutAction.holdToTalk.defaultCombo)
        let defaults = TestDefaults.make().defaults
        XCTAssertEqual(ShortcutCenter.load(from: defaults)[.holdToTalk], ShortcutAction.holdToTalk.defaultCombo)
        defaults.set(ShortcutCenter.none, forKey: ShortcutAction.holdToTalk.storageKey)
        XCTAssertNil(ShortcutCenter.load(from: defaults)[.holdToTalk], "cleared stays cleared")
    }

    func testLettingGoWithoutListeningDoesNothing() {
        let session = AskSession()
        session.finishListening()
        XCTAssertEqual(session.phase, .idle)
        XCTAssertTrue(session.request.isEmpty)
    }
}
