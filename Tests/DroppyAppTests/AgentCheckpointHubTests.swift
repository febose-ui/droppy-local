import XCTest
@testable import DroppyApp

/// Checkpoints in the hub: kept for approved commands, dropped otherwise,
/// whichever comes first, the snapshot or the decision.
@MainActor
final class AgentCheckpointHubTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func request(_ id: String, agent: String = "s1") -> ApprovalRequest {
        ApprovalRequest(requestId: id, agentId: agent, agentType: .claude, repoPath: "/r/shop", tool: "Bash", command: "npm run migrate")
    }

    private func checkpoint(_ id: String) -> AgentCheckpoint {
        AgentCheckpoint(id: id, repo: "/r/shop", commit: "abc\(id)", date: Date(), label: "Before: npm run migrate")
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
    }

    func testApprovedCommandKeepsItsCheckpointDeniedOneDropsIt() async {
        let hub = AgentHub(defaults: TestDefaults.make().defaults)
        var discarded: [String] = []
        var count = 0
        hub.checkpointer = { _, label in
            count += 1
            XCTAssertEqual(label, "Before: npm run migrate")
            return AgentCheckpoint(id: "c\(count)", repo: "/r/shop", commit: "abc", date: Date(), label: label)
        }
        hub.discardCheckpoint = { discarded.append($0.id) }

        hub.handle(.approvalRequest(request("r1")), connection: nil)
        await settle()
        hub.decide("r1", .allow)
        XCTAssertEqual(hub.sessions["s1"]?.checkpoints.map(\.id), ["c1"])
        XCTAssertTrue(hub.sessions["s1"]?.steps.contains { $0.text == "Checkpoint saved \u{00B7} Before: npm run migrate" } ?? false)

        hub.handle(.approvalRequest(request("r2")), connection: nil)
        await settle()
        hub.decide("r2", .deny)
        XCTAssertEqual(discarded, ["c2"])
        XCTAssertEqual(hub.sessions["s1"]?.checkpoints.count, 1)
    }

    func testADecisionBeforeTheSnapshotFinishesStillCounts() async {
        let hub = AgentHub(defaults: TestDefaults.make().defaults)
        let gate = AsyncStream<Void>.makeStream()
        hub.checkpointer = { _, _ in
            for await _ in gate.stream { break }
            return self.checkpoint("late")
        }
        hub.handle(.approvalRequest(request("r1")), connection: nil)
        hub.decide("r1", .alwaysAllow)
        XCTAssertTrue(hub.sessions["s1"]?.checkpoints.isEmpty ?? true)
        gate.continuation.yield()
        // The snapshot's task finishes on its own schedule; wait for it, up to a second.
        for _ in 0..<100 where hub.sessions["s1"]?.checkpoints.isEmpty ?? true { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(hub.sessions["s1"]?.checkpoints.map(\.id), ["late"])
    }

    func testUndoMarksTheCheckpointAndKeepsASafetyOne() async {
        let hub = AgentHub(defaults: TestDefaults.make().defaults)
        hub.checkpointer = { _, _ in self.checkpoint("c1") }
        hub.handle(.approvalRequest(request("r1")), connection: nil)
        await settle()
        hub.decide("r1", .allow)
        let saved = hub.sessions["s1"]!.checkpoints[0]
        let safety = checkpoint("safety")
        hub.undo(to: saved, agent: "s1", restore: { _ in safety })
        for _ in 0..<100 where hub.sessions["s1"]?.checkpoints.count != 2 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(hub.sessions["s1"]?.checkpoints.map(\.id), ["c1", "safety"])
        XCTAssertEqual(hub.sessions["s1"]?.checkpoints.first?.undone, true)
        XCTAssertEqual(hub.confirmation?.text, "Undone \u{00B7} files are back to before: npm run migrate")
    }

    func testWithoutACheckpointerNothingIsTaken() {
        let hub = AgentHub(defaults: TestDefaults.make().defaults)
        hub.handle(.approvalRequest(request("r1")), connection: nil)
        hub.decide("r1", .allow)
        XCTAssertTrue(hub.sessions["s1"]?.checkpoints.isEmpty ?? true)
    }
}
