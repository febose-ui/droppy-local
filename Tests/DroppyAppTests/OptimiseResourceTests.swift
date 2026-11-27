import XCTest
@testable import DroppyApp

final class OptimiseResourceTests: XCTestCase {
    func testDisplaySyncBacksOffAfterAStableMinute() {
        XCTAssertEqual(DisplaySyncSchedule.interval(stableChecks: 0), 5)
        XCTAssertEqual(DisplaySyncSchedule.interval(stableChecks: 11), 5)
        XCTAssertEqual(DisplaySyncSchedule.interval(stableChecks: 12), 30)
        XCTAssertEqual(DisplaySyncSchedule.interval(stableChecks: 120), 30)
    }

    func testDisplaySyncToleranceScalesWithCadence() {
        XCTAssertEqual(DisplaySyncSchedule.tolerance(forInterval: 5), 1)
        XCTAssertEqual(DisplaySyncSchedule.tolerance(forInterval: 30), 5)
    }
}
