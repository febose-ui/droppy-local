import XCTest
@testable import DroppyApp

final class OptimiseResourceTests: XCTestCase {
    func testDisplaySyncStopsAfterAStableMinute() {
        XCTAssertEqual(DisplaySyncSchedule.interval(stableChecks: 0), 5)
        XCTAssertEqual(DisplaySyncSchedule.interval(stableChecks: 11), 5)
        XCTAssertNil(DisplaySyncSchedule.interval(stableChecks: 12))
        XCTAssertNil(DisplaySyncSchedule.interval(stableChecks: 120))
    }

    func testDisplaySyncToleranceScalesWithCadence() {
        XCTAssertEqual(DisplaySyncSchedule.tolerance(forInterval: 5), 1)
        XCTAssertEqual(DisplaySyncSchedule.tolerance(forInterval: 30), 5)
    }
}
