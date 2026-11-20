import Darwin
import XCTest
@testable import DroppyApp

/// Regressions for the 2026-11-20 agents bug hunt. All pure or temp-socket;
/// no live agents, no real hook config, no owner preferences.
@MainActor
final class Hunt1120AgentsTests: XCTestCase {
    override func tearDown() { TestDefaults.removeAll(); super.tearDown() }

    private func hub(now: @escaping () -> Date = Date.init) -> AgentHub {
        AgentHub(defaults: TestDefaults.make().defaults, now: now)
    }

    private func request(_ id: String = "r", _ agent: String = "s1") -> ApprovalRequest {
        ApprovalRequest(requestId: id, agentId: agent, agentType: .codex,
                        repoPath: "/repo/app", tool: "Bash", command: "npm test")
    }

    private func socketPath() -> String {
        NSTemporaryDirectory() + "hunt1120-\(UUID().uuidString.prefix(8)).sock"
    }

    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// H-AGENTS-1: an approval wait was banked twice — once as hands-on time
    /// and again as agent working time on the next telemetry event, because
    /// `decide` left `lastEventAt` at the moment the card arrived.
    func testApprovalWaitCountsOnceAsHandsOnNotAgentTime() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let h = hub(now: { clock })
        h.handle(.approvalRequest(request()), connection: nil)
        XCTAssertEqual(h.sessions["s1"]?.state, .waitingApproval)

        clock += 300 // person reads the card for five minutes
        h.decide("r", .allow)
        XCTAssertEqual(h.sessions["s1"]?.handsOnSeconds, 300)
        XCTAssertEqual(h.sessions["s1"]?.agentSeconds, 0)

        clock += 10 // agent works ten seconds after resuming
        h.handle(.telemetry(AgentTelemetry(agentId: "s1", agentType: .codex, repoPath: "/repo/app",
                                            state: .running, event: "PostToolUse", tool: "Read",
                                            files: ["/repo/app/a.swift"])), connection: nil)
        XCTAssertEqual(h.sessions["s1"]?.agentSeconds, 10,
                       "the five-minute approval wait must not be counted as agent working time")
        XCTAssertEqual(h.sessions["s1"]?.handsOnSeconds, 300)
    }

    /// H-AGENTS-1 (board state): the stale heartbeat also made a just-approved
    /// agent read "Stuck · quiet for 12m" the moment it resumed.
    func testAgentDoesNotReadStuckRightAfterALongApprovalWait() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let h = hub(now: { clock })
        h.handle(.approvalRequest(request()), connection: nil)
        clock += 12 * 60
        h.decide("r", .allow)
        let rows = AgentBoard.rows(sessions: [], hook: h.sessions, pending: h.pending, now: clock)
        XCTAssertEqual(rows.first?.state, .running,
                       "a just-approved agent is not Stuck because its card sat for 12 minutes")
    }

    /// H-AGENTS-1 (timeout path): when the hook hangs up, the same accounting
    /// rule applies — the wait is hands-on, the following work is agent time.
    func testHookTimeoutWaitIsHandsOnAndDoesNotPoisonAgentTime() async throws {
        let path = socketPath()
        let h = hub()
        XCTAssertTrue(h.startServer(path: path))
        defer { h.stopServer() }

        var fd: Int32 = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { if fd >= 0 { Darwin.close(fd) } }
        var address = try AgentIPCServer.address(for: path)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(connected, 0)

        let bytes = Data(AgentWire.encode(.approvalRequest(request("timeout-r", "timeout-agent"))))
        _ = bytes.withUnsafeBytes { raw in write(fd, raw.baseAddress, raw.count) }
        await waitFor { !h.pending.isEmpty }
        XCTAssertEqual(h.pending.first?.request.command, "npm test")

        // The hook times out and hangs up without an answer.
        Darwin.close(fd)
        fd = -1
        await waitFor { h.pending.isEmpty }
        XCTAssertTrue(h.pending.isEmpty)
        let waited = h.sessions["timeout-agent"]?.handsOnSeconds ?? 0
        XCTAssertGreaterThan(waited, 0, "the approval wait is hands-on time")
        XCTAssertEqual(h.sessions["timeout-agent"]?.agentSeconds, 0,
                       "no work happened, so no agent time was banked")
    }
}
