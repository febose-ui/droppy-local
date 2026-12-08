import XCTest
@testable import DroppyApp

final class AgentsPageStabilityTests: XCTestCase {
    private func row(_ id: String, detail: String, since: Date) -> AgentRowModel {
        AgentRowModel(id: id, title: "task \(id)", project: "project", toolName: "Codex",
                      state: .running, detail: detail, since: since, hookID: nil,
                      canSteer: false, monitor: nil)
    }

    /// The one-second TimelineView changes elapsed captions and details. Those
    /// are body updates inside the same identified row, not list identity
    /// changes; otherwise every tick rebuilds/flickers the whole Agents list.
    func testTimelineTickDoesNotChangeAgentRowDiffKeys() {
        let first = Date()
        let before = [
            IslandAgentsView.Item.heading("Working", count: 1, tint: DroppyUI.textTertiary),
            IslandAgentsView.Item.row(row("a", detail: "editing one", since: first), approval: nil),
        ]
        let afterTick = [
            IslandAgentsView.Item.heading("Working", count: 1, tint: DroppyUI.textTertiary),
            IslandAgentsView.Item.row(row("a", detail: "editing two", since: first.addingTimeInterval(1)), approval: nil),
        ]
        XCTAssertEqual(IslandAgentsView.Item.animationKeys(before), IslandAgentsView.Item.animationKeys(afterTick))
    }

    func testReorderingRowsDoesChangeAgentDiffKeysOnce() {
        let now = Date()
        let a = IslandAgentsView.Item.row(row("a", detail: "a", since: now), approval: nil)
        let b = IslandAgentsView.Item.row(row("b", detail: "b", since: now), approval: nil)
        XCTAssertNotEqual(IslandAgentsView.Item.animationKeys([a, b]), IslandAgentsView.Item.animationKeys([b, a]))
    }
}
