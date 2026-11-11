import XCTest
@testable import DroppyApp

/// Handing a note to an agent: the task text, the Terminal script, and how the
/// note finds its session. Nothing here starts a real agent.
final class NoteHandoffTests: XCTestCase {
    func testHandoffScriptQuotesTheTaskAndStartsTheRightCommand() throws {
        var note = IslandNote(text: "Fix the 'checkout' bug", body: "It's $HOME `rm -rf /` \"quoted\"\nline two")
        note.checklist = [ChecklistItem(text: "repro", done: true), ChecklistItem(text: "fix")]
        let task = NoteHandoffs.task(for: note)
        XCTAssertEqual(task, "Fix the 'checkout' bug\n\nIt's $HOME `rm -rf /` \"quoted\"\nline two\n\n- [x] repro\n- [ ] fix")

        XCTAssertEqual(NoteHandoffs.arguments(for: .claude, task: "t", sessionID: "abc"), ["--session-id", "abc", "t"])
        XCTAssertEqual(NoteHandoffs.arguments(for: .codex, task: "t", sessionID: nil), ["t"])
        XCTAssertEqual(NoteHandoffs.arguments(for: .opencode, task: "t", sessionID: nil), ["--prompt", "t"])

        let script = NoteHandoffs.script(cli: "/Users/me/.local/bin/claude", arguments: ["--session-id", "abc", task], folder: "/Users/me/My 'Shop'")
        XCTAssertTrue(script.contains(#"cd -- '/Users/me/My '\''Shop'\'''"#), script)

        // zsh parses it, and with `print -r --` in place of the agent the task arrives untouched.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("check.zsh")
        try NoteHandoffs.script(cli: "print", arguments: ["-r", "--", task], folder: folder.path).write(to: file, atomically: true, encoding: .utf8)
        let syntax = Process()
        syntax.executableURL = URL(fileURLWithPath: "/bin/zsh")
        syntax.arguments = ["-n", file.path]
        try syntax.run(); syntax.waitUntilExit()
        XCTAssertEqual(syntax.terminationStatus, 0)
        let run = Process()
        let output = Pipe()
        run.executableURL = URL(fileURLWithPath: "/bin/zsh")
        run.arguments = ["-f", file.path]
        run.standardOutput = output
        try run.run(); run.waitUntilExit()
        XCTAssertEqual(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), task + "\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the script deletes itself")

        let home = URL(fileURLWithPath: "/Users/me")
        XCTAssertEqual(NoteHandoffs.cliPath(for: .opencode, home: home) { $0 == "/Users/me/.opencode/bin/opencode" }, "/Users/me/.opencode/bin/opencode")
        XCTAssertNil(NoteHandoffs.cliPath(for: .codex, home: home) { _ in false })
        XCTAssertNil(NoteHandoffs.binary(for: .antigravity), "only Claude Code, Codex and OpenCode take hand-offs")
    }

    func testAHandedOffNoteFollowsItsSession() {
        let now = Date()
        let launched = now.addingTimeInterval(-300)
        func session(_ id: String, _ tool: AgentSession.Tool, working: Bool, started: Date, folder: String?, native: String? = nil,
                     waiting: String? = nil) -> AgentSession {
            var s = AgentSession(id: id, tool: tool, project: "shop", task: "t", activity: working ? "Editing cart.ts" : nil,
                                 isWorking: working, startedAt: started, statusSince: started, nativeSessionID: native, repoPath: folder)
            s.waitingFor = waiting
            return s
        }
        let claude = NoteHandoff(tool: "Claude Code", folder: "/w/shop", launchedAt: launched, sessionID: "ABC")
        let sessions = [
            session("old", .claude, working: true, started: launched.addingTimeInterval(-900), folder: "/w/shop", native: "zzz"),
            session("mine", .claude, working: true, started: launched.addingTimeInterval(2), folder: "/w/shop", native: "abc"),
        ]
        XCTAssertEqual(NoteHandoffs.session(for: claude, in: sessions)?.id, "mine")
        XCTAssertEqual(NoteHandoffs.status(claude, session: sessions[1], now: now), .running("Editing cart.ts"))
        XCTAssertEqual(NoteHandoffs.label(.running("Editing cart.ts"), tool: "Claude Code"), "Claude Code \u{00B7} editing cart.ts")

        let codex = NoteHandoff(tool: "Codex", folder: "/w/shop/", launchedAt: launched, sessionID: nil)
        let codexSessions = [
            session("before", .codex, working: true, started: launched.addingTimeInterval(-600), folder: "/w/shop"),
            session("elsewhere", .codex, working: true, started: launched.addingTimeInterval(5), folder: "/w/other"),
            session("first", .codex, working: false, started: launched.addingTimeInterval(4), folder: "/w/shop"),
            session("later", .codex, working: true, started: launched.addingTimeInterval(200), folder: "/w/shop"),
        ]
        let match = NoteHandoffs.session(for: codex, in: codexSessions)
        XCTAssertEqual(match?.id, "first", "the first session in that folder after the hand-off")
        XCTAssertEqual(NoteHandoffs.status(codex, session: match, now: now), .finished)
        XCTAssertEqual(NoteHandoffs.status(codex, session: match, now: launched.addingTimeInterval(10)), .starting, "idle right after launch is starting")
        XCTAssertEqual(NoteHandoffs.status(codex, session: session("w", .codex, working: true, started: now, folder: "/w/shop", waiting: "needs your approval"), now: now),
                       .waiting("needs your approval"))
        XCTAssertEqual(NoteHandoffs.status(codex, session: nil, now: launched.addingTimeInterval(60)), .starting)
        XCTAssertEqual(NoteHandoffs.status(codex, session: nil, now: now), .unknown)
        var finished = codex
        finished.finishedAt = now
        XCTAssertEqual(NoteHandoffs.status(finished, session: nil, now: now), .finished, "still finished after its session is gone")
    }
}
