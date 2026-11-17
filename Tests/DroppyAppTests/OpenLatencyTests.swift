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

    func testProbeIsOffInAnIsolatedOrReviewRunEvenWithFlags() {
        let armed = ["DROPPY_OPEN_PROBE": "1", "DROPPY_VALIDATION_LOG": "/tmp/probe"]
        XCTAssertFalse(OpenLatencyProbe.isEnabled(isolated: true, environment: armed))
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

    func testProbeIsArmedOnlyForAnOptedInRealLaunch() {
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
}
