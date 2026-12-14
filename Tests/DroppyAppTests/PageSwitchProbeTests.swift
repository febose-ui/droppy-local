import XCTest
@testable import DroppyApp

/// The page-switch probe is a measurement route, not a feature. It must fail
/// closed outside an isolated review launch and accept only the fixed tab
/// spellings, because its target file is cross-process input.
final class PageSwitchProbeTests: XCTestCase {
    private let armed: [String: String] = [
        "DROPPY_PAGE_PROBE": "1",
        "DROPPY_PAGE_PROBE_ISOLATED": "1",
        "DROPPY_VALIDATION_LOG": "/tmp/page-probe",
    ]

    func testProbeIsNeverEnabledInARealLaunch() {
        XCTAssertFalse(PageSwitchProbe.isEnabled(isolated: false, environment: armed))
    }

    func testProbeRequiresBothIsolatedOptInsAndALog() {
        XCTAssertTrue(PageSwitchProbe.isEnabled(isolated: true, environment: armed))
        for key in ["DROPPY_PAGE_PROBE", "DROPPY_PAGE_PROBE_ISOLATED", "DROPPY_VALIDATION_LOG"] {
            var environment = armed
            environment[key] = nil
            XCTAssertFalse(PageSwitchProbe.isEnabled(isolated: true, environment: environment), key)
        }
        var emptyLog = armed
        emptyLog["DROPPY_VALIDATION_LOG"] = ""
        XCTAssertFalse(PageSwitchProbe.isEnabled(isolated: true, environment: emptyLog))
    }

    func testNotificationNameIsDistinctFromOpenProbeAndRegularPageRouting() {
        XCTAssertEqual(PageSwitchProbe.notificationName, "droppy.probePageSwitch")
        XCTAssertNotEqual(PageSwitchProbe.notificationName, OpenLatencyProbe.notificationName)
        XCTAssertNotEqual(PageSwitchProbe.notificationName, Notification.Name.droppyOpenPage.rawValue)
    }

    func testTargetParsingAcceptsOnlyExactAllowlistedTabNames() {
        XCTAssertEqual(PageSwitchProbe.target(from: "agents"), .agents)
        XCTAssertEqual(PageSwitchProbe.target(from: "clipboard\n"), .clipboard)
        XCTAssertEqual(PageSwitchProbe.target(from: " shelf "), .shelf)
        for raw in ["", "agents;rm", "../agents", "AGENTS", "music", "agents clipboard", "%@"] {
            XCTAssertNil(PageSwitchProbe.target(from: raw), raw)
        }
    }

    func testTargetFileStaysInsideTheIsolatedRoot() {
        let root = URL(fileURLWithPath: "/tmp/DroppyReview-test")
        XCTAssertEqual(PageSwitchProbe.targetURL(root: root).path, "/tmp/DroppyReview-test/page-switch-target")
        XCTAssertEqual(PageSwitchProbe.targetFileName, "page-switch-target")
    }

    func testValidationEventNamesAndFieldsAreStableForTheParser() {
        XCTAssertEqual(ValidationRecorder.pageSwitchTriggerEvent, "page-switch-trigger")
        XCTAssertEqual(ValidationRecorder.pageSwitchCommittedEvent, "page-switch-committed")

        let trigger = ValidationRecorder.pageSwitchTriggerFields(sequence: 11, target: "notes")
        XCTAssertEqual(trigger, ["sequence": "11", "source": "probe", "target": "notes"])
        let committed = ValidationRecorder.pageSwitchCommittedFields(tab: "notes")
        XCTAssertEqual(committed, ["tab": "notes"])
    }
}
