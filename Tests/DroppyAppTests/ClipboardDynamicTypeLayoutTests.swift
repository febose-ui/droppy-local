import XCTest
@testable import DroppyApp

/// The three-column Clips card grid fits default type, but at accessibility
/// sizes the same fixed-width cards leave only a few characters per line. The
/// grid must trade columns for readable measure and give the scaled text more
/// vertical room instead of clipping every card identically.
final class ClipboardDynamicTypeLayoutTests: XCTestCase {
    func testCardGridDropsColumnsAsTypeGrows() {
        XCTAssertEqual(ClipboardCardLayout.columnCount(scale: DroppyUI.typeScale(for: .large)), 3)
        XCTAssertEqual(ClipboardCardLayout.columnCount(scale: DroppyUI.typeScale(for: .xLarge)), 3)
        XCTAssertEqual(ClipboardCardLayout.columnCount(scale: DroppyUI.typeScale(for: .xxLarge)), 3)
        XCTAssertEqual(ClipboardCardLayout.columnCount(scale: DroppyUI.typeScale(for: .xxxLarge)), 2)
        XCTAssertEqual(ClipboardCardLayout.columnCount(scale: DroppyUI.typeScale(for: .accessibility1)), 1)
        XCTAssertEqual(ClipboardCardLayout.columnCount(scale: DroppyUI.typeScale(for: .accessibility3)), 1)
    }

    func testCardHeightGrowsOnlyWhenLargeTypeNeedsIt() {
        XCTAssertEqual(ClipboardCardLayout.cardHeight(scale: 1.0), 108)
        XCTAssertEqual(ClipboardCardLayout.cardHeight(scale: DroppyUI.typeScale(for: .xxLarge)), 108)
        XCTAssertEqual(ClipboardCardLayout.cardHeight(scale: DroppyUI.typeScale(for: .xxxLarge)), 122)
        XCTAssertEqual(ClipboardCardLayout.cardHeight(scale: DroppyUI.typeScale(for: .accessibility3)), 136)
        XCTAssertEqual(ClipboardCardLayout.cardHeight(scale: DroppyUI.typeScale(for: .accessibility5)), 148)
    }

    func testGridAndCardUseTheSameScaleSource() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let view = try String(contentsOf: url.appendingPathComponent("Sources/DroppyApp/Views/IslandClipboardView.swift"), encoding: .utf8)
        let cards = try String(contentsOf: url.appendingPathComponent("Sources/DroppyApp/Views/IslandClipboardView+Cards.swift"), encoding: .utf8)
        XCTAssertTrue(view.contains("ClipboardCardLayout.gridColumns(scale: DroppyUI.typeScale)"))
        XCTAssertTrue(cards.contains("ClipboardCardLayout.cardHeight(scale: DroppyUI.typeScale)"))
    }
}
