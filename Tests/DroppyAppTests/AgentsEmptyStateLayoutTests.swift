import XCTest
@testable import DroppyApp

/// The Agents empty state has more instructional content than the shared
/// empty-state molecule. At accessibility type its fixed 280 pt frame is
/// smaller than the content, so SwiftUI centres the overflow and the title
/// escapes upward underneath the pinned page header. The frame must reserve
/// type-dependent room while keeping the default geometry unchanged.
final class AgentsEmptyStateLayoutTests: XCTestCase {
    func testEmptyStateHeightKeepsDefaultGeometryAndGrowsForLargeType() {
        XCTAssertEqual(AgentsEmptyStateLayout.frameHeight(scale: 1.0), 280)
        XCTAssertEqual(AgentsEmptyStateLayout.frameHeight(scale: DroppyUI.typeScale(for: .xxLarge)), 296.8, accuracy: 0.001)
        XCTAssertEqual(AgentsEmptyStateLayout.frameHeight(scale: DroppyUI.typeScale(for: .accessibility3)), 336.4, accuracy: 0.001)
        XCTAssertEqual(AgentsEmptyStateLayout.frameHeight(scale: DroppyUI.typeScale(for: .accessibility5)), 356.8, accuracy: 0.001)
    }

    func testAgentsAndLoadingStatesUseTheAdaptiveFrame() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: url.appendingPathComponent("Sources/DroppyApp/Views/IslandAgentsView.swift"), encoding: .utf8)
        XCTAssertEqual(source.components(separatedBy: "AgentsEmptyStateLayout.frameHeight(scale: DroppyUI.typeScale)").count - 1, 2,
                       "both the populated-empty and initial-scan placeholder frames must use the same adaptive height")
    }
}
