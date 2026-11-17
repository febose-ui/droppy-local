import XCTest
@testable import DroppyApp

/// New agent, Resume and Open terminal: the commands and scripts they use.
final class AgentTerminalLauncherTests: XCTestCase {
    func testStartAndResumeArgumentsPerAgent() {
        XCTAssertEqual(AgentTerminalLauncher.startArguments(for: .claude, task: "fix it", sessionID: "abc"), ["--session-id", "abc", "fix it"])
        XCTAssertEqual(AgentTerminalLauncher.startArguments(for: .codex, task: "fix it", sessionID: nil), ["fix it"])
        XCTAssertEqual(AgentTerminalLauncher.startArguments(for: .opencode, task: "fix it", sessionID: nil), ["--prompt", "fix it"])
        XCTAssertEqual(AgentTerminalLauncher.resumeArguments(for: .claude, sessionID: "abc"), ["--resume", "abc"])
        XCTAssertEqual(AgentTerminalLauncher.resumeArguments(for: .codex, sessionID: "abc"), ["resume", "abc"])
        XCTAssertEqual(AgentTerminalLauncher.resumeArguments(for: .opencode, sessionID: "abc"), ["--session", "abc"])
        XCTAssertNil(AgentTerminalLauncher.resumeArguments(for: .t3, sessionID: "abc"))
    }

    func testScriptQuotesEverythingAndCleansUp() {
        let script = AgentTerminalLauncher.script(cli: "/x/claude", arguments: ["--resume", "it's; rm -rf ~"], folder: "/tmp/a b")
        XCTAssertTrue(script.contains("rm -f -- \"$0\""))
        XCTAssertTrue(script.contains("cd -- '/tmp/a b'"))
        XCTAssertTrue(script.contains("exec '/x/claude' '--resume' 'it'\\''s; rm -rf ~'"))
    }

    func testMissingFolderErrorDoesNotEvaluateShellSubstitutions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = directory.appendingPathComponent("launch.command")
        let folder = directory.path + "/missing-$(touch injected)-`touch injected2`"
        try AgentTerminalLauncher.script(cli: "/usr/bin/true", arguments: [], folder: folder)
            .write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", script.path]
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("injected").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("injected2").path))
    }

    func testOnlyFinishedSessionsWithAnIdAndFolderCanResume() {
        let now = Date()
        func session(_ tool: AgentSession.Tool, working: Bool = false, id: String? = "s1", repo: String? = "/tmp") -> AgentSession {
            AgentSession(id: "x", tool: tool, project: "p", task: "t", activity: nil, isWorking: working, startedAt: now, statusSince: now,
                         nativeSessionID: id, repoPath: repo)
        }
        let installed = AgentTerminalLauncher.cliPath(for: .claude) != nil
        XCTAssertEqual(AgentTerminalLauncher.canResume(session(.claude)), installed)
        XCTAssertFalse(AgentTerminalLauncher.canResume(session(.claude, working: true)), "a running session is already open")
        XCTAssertFalse(AgentTerminalLauncher.canResume(session(.claude, id: nil)))
        XCTAssertFalse(AgentTerminalLauncher.canResume(session(.claude, repo: nil)))
        XCTAssertFalse(AgentTerminalLauncher.canResume(session(.t3)))
    }

    func testTerminalTabIsFoundByTTY() {
        XCTAssertTrue(AgentTerminalLauncher.terminalScript(tty: "/dev/ttys004").contains("tty of t is \"/dev/ttys004\""))
        XCTAssertTrue(AgentTerminalLauncher.itermScript(tty: "/dev/ttys004").contains("tty of s is \"/dev/ttys004\""))
        XCTAssertNil(AgentTerminalLauncher.ttyName(of: 999_999), "no such process")
    }

    /// 2026-11-13 crash: Open terminal on an agent with no terminal trapped
    /// converting NODEV (0xFFFFFFFF) to the signed dev_t.
    func testAProcessWithoutATerminalHasNoTTYInsteadOfCrashing() {
        XCTAssertNil(AgentTerminalLauncher.terminalDevice(UInt32.max), "NODEV")
        XCTAssertNil(AgentTerminalLauncher.terminalDevice(0))
        XCTAssertEqual(AgentTerminalLauncher.terminalDevice(0x1000_0004), 0x1000_0004)
        XCTAssertEqual(AgentTerminalLauncher.terminalDevice(0x8000_0001), dev_t(bitPattern: 0x8000_0001))
        _ = AgentTerminalLauncher.ttyName(of: getpid()) // with or without a terminal, never traps
    }
}
