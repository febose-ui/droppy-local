import XCTest
@testable import DroppyApp

final class SwipeNavigationTests: XCTestCase {
    /// Music is the shelf's one page, so the journey starts at the shelf tab.
    func testSwipeOrderIsMusicFilesThenClipboard() {
        XCTAssertEqual(IslandSwipeOrder.tabs, [.shelf, .files, .clipboard])
    }

    func testHorizontalSwipeMovesOnlyWithinTheThreePageJourney() {
        XCTAssertEqual(IslandSwipeOrder.target(from: .shelf, horizontalTranslation: -60)?.tab, .files)
        XCTAssertEqual(IslandSwipeOrder.target(from: .files, horizontalTranslation: -60)?.tab, .clipboard)
        XCTAssertNil(IslandSwipeOrder.target(from: .clipboard, horizontalTranslation: -60))
        XCTAssertEqual(IslandSwipeOrder.target(from: .clipboard, horizontalTranslation: 60)?.tab, .files)
        XCTAssertEqual(IslandSwipeOrder.target(from: .files, horizontalTranslation: 60)?.tab, .shelf)
        XCTAssertNil(IslandSwipeOrder.target(from: .shelf, horizontalTranslation: 60))
        XCTAssertNil(IslandSwipeOrder.target(from: .agents, horizontalTranslation: -100))
        XCTAssertNil(IslandSwipeOrder.target(from: .files, horizontalTranslation: 20))
    }

    func testFilesPageShowsOnlyFileClipsFromToday() {
        let now = Date()
        let today = ClipboardItem(type: .files, text: "/tmp/a.pdf", date: now)
        let old = ClipboardItem(type: .files, text: "/tmp/old.pdf", date: now.addingTimeInterval(-90_000))
        let text = ClipboardItem(type: .all, text: "hello", date: now)
        XCTAssertEqual(IslandFilesView.todaysFiles(from: [today, old, text], now: now).map(\.id), [today.id])
    }

    func testSwipeDirectionEdgesMatchTravel() {
        XCTAssertEqual(IslandSwipeOrder.insertionEdge(.forward), .trailing)
        XCTAssertEqual(IslandSwipeOrder.removalEdge(.forward), .leading)
        XCTAssertEqual(IslandSwipeOrder.insertionEdge(.backward), .leading)
        XCTAssertEqual(IslandSwipeOrder.removalEdge(.backward), .trailing)
    }
}
