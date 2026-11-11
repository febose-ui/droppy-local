import XCTest
@testable import DroppyApp

/// Pass 3 observation: Gemini CLI, Cursor Agent and Copilot CLI found from
/// their processes, observe-only.
final class ProcessAgentScannerTests: XCTestCase {
    private let all = Set(AgentSession.Tool.allCases)
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func proc(_ pid: Int32, parent: Int32 = 1, comm: String, argv: [String], cwd: String? = "/Users/me/shop", cpu: TimeInterval = 0) -> ProcessSnapshot {
        ProcessSnapshot(pid: pid, ppid: parent, comm: comm, argv: argv, cwd: cwd, cpu: cpu, started: t0)
    }

    func testMatchesTheThreeCLIsAndNothingElse() {
        XCTAssertEqual(ProcessAgentScanner.tool(comm: "node", argv: ["node", "/opt/homebrew/bin/gemini"]), .gemini)
        XCTAssertEqual(ProcessAgentScanner.tool(comm: "node", argv: ["node", "/x/lib/node_modules/@google/gemini-cli/dist/index.js"]), .gemini)
        XCTAssertEqual(ProcessAgentScanner.tool(comm: "cursor-agent", argv: ["cursor-agent"]), .cursor)
        XCTAssertEqual(ProcessAgentScanner.tool(comm: "node", argv: ["node", "/Users/me/.local/share/cursor-agent/versions/1/index.js"]), .cursor)
        XCTAssertEqual(ProcessAgentScanner.tool(comm: "node", argv: ["node", "/x/node_modules/@github/copilot/index.js"]), .copilot)
        XCTAssertEqual(ProcessAgentScanner.tool(comm: "copilot", argv: ["copilot"]), .copilot)

        XCTAssertNil(ProcessAgentScanner.tool(comm: "node", argv: ["node", "/x/node_modules/@github/copilot-language-server/dist/language-server.js"]))
        XCTAssertNil(ProcessAgentScanner.tool(comm: "node", argv: ["node", "server.js", "--gemini-key=abc"]))
        XCTAssertNil(ProcessAgentScanner.tool(comm: "claude", argv: ["claude"]))
        XCTAssertNil(ProcessAgentScanner.tool(comm: "Cursor Helper", argv: ["/Applications/Cursor.app/Contents/MacOS/Cursor Helper"]))
    }

    func testRelaunchedChildCountsOnceAndToolRunsMakeItWork() {
        var scanner = ProcessAgentScanner()
        let gemini = proc(100, comm: "node", argv: ["node", "/opt/homebrew/bin/gemini"])
        let relaunch = proc(101, parent: 100, comm: "node", argv: ["node", "/opt/homebrew/bin/gemini"])
        let idle = scanner.sessions(from: [gemini, relaunch], now: t0, tools: all)
        XCTAssertEqual(idle.map(\.id), ["proc-gemini-100"])
        XCTAssertEqual(idle.first?.project, "shop")
        XCTAssertEqual(idle.first?.isWorking, false)
        XCTAssertTrue(AgentSession.Tool.gemini.isObserveOnly)

        let git = proc(102, parent: 100, comm: "git", argv: [])
        let busy = scanner.sessions(from: [gemini, relaunch, git], now: t0.addingTimeInterval(3), tools: all)
        XCTAssertEqual(busy.first?.isWorking, true)
        XCTAssertEqual(busy.first?.activity, "Running git")
        XCTAssertEqual(busy.first?.statusSince, t0.addingTimeInterval(3))
    }

    func testCPUShareDecidesWorkingAndHiddenToolsAreSkipped() {
        var scanner = ProcessAgentScanner()
        let first = proc(200, comm: "cursor-agent", argv: ["cursor-agent"], cpu: 10)
        _ = scanner.sessions(from: [first], now: t0, tools: all)

        let thinking = proc(200, comm: "cursor-agent", argv: ["cursor-agent"], cpu: 10.5)
        let busy = scanner.sessions(from: [thinking], now: t0.addingTimeInterval(5), tools: all)
        XCTAssertEqual(busy.first?.isWorking, true, "10% of a core over 5s")
        XCTAssertEqual(busy.first?.activity, "Thinking")

        let quiet = proc(200, comm: "cursor-agent", argv: ["cursor-agent"], cpu: 10.55)
        let idle = scanner.sessions(from: [quiet], now: t0.addingTimeInterval(10), tools: all)
        XCTAssertEqual(idle.first?.isWorking, false, "1% isn't working")

        XCTAssertTrue(scanner.sessions(from: [quiet], now: t0.addingTimeInterval(15), tools: [.claude, .codex]).isEmpty)
    }

    func testLiveScanReadsThisProcess() {
        let me = ProcessAgentScanner.liveProcesses().first { $0.pid == getpid() }
        XCTAssertNotNil(me, "sysctl lists this test process")
        XCTAssertGreaterThan(me?.started.timeIntervalSince1970 ?? 0, 1_600_000_000)
    }
}
