import XCTest
@testable import DroppyApp

/// The open-latency trigger cannot be driven by a UI test (there is no keyboard
/// and no visible frame to assert on), so the gating and event-shape helpers are
/// tested as pure functions. Posting the real Darwin notification is the lead's
/// job; see docs/open-latency.md.
final class OpenLatencyTests: XCTestCase {
    func testProbeIsOffInANormalLaunch() {
        XCTAssertFalse(OpenLatencyProbe.isEnabled(isolated: false, environment: [:]))
    }

    func testProbeIsOffInAnIsolatedOrReviewRunWithoutItsOwnOptIn() {
        let armed = ["DROPPY_OPEN_PROBE": "1", "DROPPY_VALIDATION_LOG": "/tmp/probe"]
        XCTAssertFalse(OpenLatencyProbe.isEnabled(isolated: true, environment: armed))
    }

    func testProbeCanRunInAnExplicitlyOptedInIsolatedReview() {
        let armed = ["DROPPY_OPEN_PROBE": "1", "DROPPY_VALIDATION_LOG": "/tmp/probe",
                     "DROPPY_OPEN_PROBE_ISOLATED": "1"]
        XCTAssertTrue(OpenLatencyProbe.isEnabled(isolated: true, environment: armed))
    }

    func testProbeIsOffWithoutAnExplicitDebugFlag() {
        XCTAssertFalse(OpenLatencyProbe.isEnabled(
            isolated: false,
            environment: ["DROPPY_VALIDATION_LOG": "/tmp/probe"]
        ))
    }

    func testProbeIsOffWithAnEmptyValidationLog() {
        XCTAssertFalse(OpenLatencyProbe.isEnabled(
            isolated: false,
            environment: ["DROPPY_OPEN_PROBE": "1", "DROPPY_VALIDATION_LOG": ""]
        ))
    }

    func testProbeIsArmedForAnOptedInRealLaunch() {
        let armed = ["DROPPY_OPEN_PROBE": "1", "DROPPY_VALIDATION_LOG": "/tmp/probe"]
        XCTAssertTrue(OpenLatencyProbe.isEnabled(isolated: false, environment: armed))
    }

    func testProbeNotificationNameIsDistinctFromTheRegularOpenNotification() {
        XCTAssertEqual(OpenLatencyProbe.notificationName, "droppy.probeOpenIsland")
        XCTAssertNotEqual(OpenLatencyProbe.notificationName, Notification.Name.droppyOpenNotch.rawValue)
    }

    func testOpenTriggerFieldsCarrySequenceAndSourceForTheParser() {
        let fields = ValidationRecorder.openTriggerFields(sequence: 7)
        XCTAssertEqual(fields["sequence"], "7")
        XCTAssertEqual(fields["source"], "probe")
        XCTAssertEqual(Set(fields.keys), ["sequence", "source"])
    }

    // MARK: - Both stop signals

    func testOpenedAndCommittedEventNamesAreDistinctAndStable() {
        XCTAssertEqual(ValidationRecorder.islandOpenedEvent, "island-opened")
        XCTAssertEqual(ValidationRecorder.islandOpenCommittedEvent, "island-open-committed")
        XCTAssertNotEqual(ValidationRecorder.islandOpenedEvent, ValidationRecorder.islandOpenCommittedEvent)
        XCTAssertNotEqual(ValidationRecorder.islandOpenCommittedEvent, ValidationRecorder.openTriggerEvent)
    }

    func testBothOpenStopSignalsCarryTheSameDisplayField() {
        let opened = ValidationRecorder.islandOpenFields(display: 42)
        let committed = ValidationRecorder.islandOpenFields(display: 42)
        XCTAssertEqual(opened, committed)
        XCTAssertEqual(opened["display"], "42")
        XCTAssertEqual(Set(opened.keys), ["display"])
    }

    func testOpenStopSignalDisplayFieldTracksTheDisplayID() {
        XCTAssertEqual(ValidationRecorder.islandOpenFields(display: 0)["display"], "0")
        XCTAssertEqual(ValidationRecorder.islandOpenFields(display: 12_345)["display"], "12345")
    }

    func testCalendarRefreshInsideTheDuplicateWindowIsSkipped() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(IslandCalendarRefreshPolicy.shouldRefresh(
            lastRefresh: now.addingTimeInterval(-1.9), now: now
        ))
        XCTAssertTrue(IslandCalendarRefreshPolicy.shouldRefresh(
            lastRefresh: now.addingTimeInterval(-2.0), now: now
        ))
        XCTAssertTrue(IslandCalendarRefreshPolicy.shouldRefresh(lastRefresh: .distantPast, now: now))
    }

    func testIslandPrewarmDefaultsOnAndZeroOptsOutForMeasurement() {
        XCTAssertTrue(IslandPrewarmPolicy.enabled(environment: [:]))
        XCTAssertTrue(IslandPrewarmPolicy.enabled(environment: ["DROPPY_ISLAND_PREWARM": "1"]))
        XCTAssertFalse(IslandPrewarmPolicy.enabled(environment: ["DROPPY_ISLAND_PREWARM": "0"]))
        XCTAssertFalse(IslandPrewarmPolicy.enabled(environment: ["DROPPY_SNAPSHOT_DIR": "/tmp/snapshots"]))
    }
}
