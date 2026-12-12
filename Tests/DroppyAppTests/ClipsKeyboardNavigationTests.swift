import SwiftUI
import XCTest
@testable import DroppyApp

/// Clips' primary activation is copy-on-click. Keyboard users need the same
/// first-class path: arrows move a visible selection through the visible order,
/// Return/Space copy that clip, and Escape backs out. The movement rules are
/// pure because the card grid's vertical step depends on its Dynamic Type
/// column count while the classic list moves one row at a time.
final class ClipsKeyboardNavigationTests: XCTestCase {
    func testArrowStepFollowsGridGeometry() {
        XCTAssertEqual(ClipKeyboardNavigation.step(for: .downArrow, columns: 3), 3)
        XCTAssertEqual(ClipKeyboardNavigation.step(for: .upArrow, columns: 3), -3)
        XCTAssertEqual(ClipKeyboardNavigation.step(for: .rightArrow, columns: 3), 1)
        XCTAssertEqual(ClipKeyboardNavigation.step(for: .leftArrow, columns: 3), -1)
        XCTAssertNil(ClipKeyboardNavigation.step(for: .rightArrow, columns: 1))
        XCTAssertNil(ClipKeyboardNavigation.step(for: .leftArrow, columns: 1))
        XCTAssertEqual(ClipKeyboardNavigation.step(for: .downArrow, columns: 1), 1)
    }

    func testTargetEntersAtAnEdgeAndClampsInsideTheVisibleOrder() {
        let ids = [UUID(), UUID(), UUID(), UUID(), UUID()]
        XCTAssertEqual(ClipKeyboardNavigation.targetID(ids: ids, selected: nil, key: .downArrow, columns: 3), ids[0])
        XCTAssertEqual(ClipKeyboardNavigation.targetID(ids: ids, selected: nil, key: .upArrow, columns: 3), ids[4])
        XCTAssertEqual(ClipKeyboardNavigation.targetID(ids: ids, selected: ids[1], key: .downArrow, columns: 3), ids[4])
        XCTAssertEqual(ClipKeyboardNavigation.targetID(ids: ids, selected: ids[4], key: .rightArrow, columns: 3), ids[4])
        XCTAssertEqual(ClipKeyboardNavigation.targetID(ids: ids, selected: ids[0], key: .leftArrow, columns: 3), ids[0])
    }

    func testResultsListAndRowsAreWiredToTheKeyboardSelection() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let view = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Views/IslandClipboardView.swift"), encoding: .utf8)
        let rows = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Views/IslandClipboardView+Rows.swift"), encoding: .utf8)
        let cards = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Views/IslandClipboardView+Cards.swift"), encoding: .utf8)
        XCTAssertTrue(view.contains("ClipKeyboardNavigation.targetID"))
        XCTAssertTrue(view.contains(".focused($focus, equals: .results)"))
        XCTAssertTrue(view.contains("selectedClipID = target"))
        XCTAssertFalse(view.contains(".focusEffectDisabled()"), "the focused results viewport must keep its visible focus ring")
        XCTAssertTrue(rows.contains("keyboardSelected: selectedClipID == item.id"))
        XCTAssertTrue(cards.contains("keyboardSelected: selectedClipID == item.id"))
    }
}
