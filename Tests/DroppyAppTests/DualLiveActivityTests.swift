import XCTest
@testable import DroppyApp

final class DualLiveActivityTests: XCTestCase {
    private func activity(_ title: String) -> LiveActivityCenter.Activity {
        LiveActivityCenter.Activity(symbol: "circle.fill", tint: "#FFFFFF", title: title)
    }

    func testNoActivitiesHasEmptySides() {
        let split = DualLiveActivityLayout.split([])
        XCTAssertNil(split.left)
        XCTAssertNil(split.right)
    }

    func testOneActivityKeepsOnlyTheLeftSeat() {
        let split = DualLiveActivityLayout.split([activity("Music")])
        XCTAssertEqual(split.left?.title, "Music")
        XCTAssertNil(split.right)
    }

    func testTwoSimultaneousActivitiesSplitAcrossTheNotch() {
        let split = DualLiveActivityLayout.split([activity("Music"), activity("Timer"), activity("Extra")])
        XCTAssertEqual(split.left?.title, "Music")
        XCTAssertEqual(split.right?.title, "Timer")
        XCTAssertNotEqual(split.left?.id, split.right?.id)
    }
}
