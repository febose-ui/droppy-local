import CoreGraphics
import XCTest

/// Environmental precondition for the hosted self-pid AX audits. WindowServer
/// intentionally withholds window accessibility objects while the console
/// session is locked; polling longer cannot make the audit meaningful there.
enum AccessibilityAuditEnvironment {
    static var screenIsLocked: Bool {
        screenIsLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    static func screenIsLocked(session: [String: Any]?) -> Bool {
        (session?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }

    static func skipIfScreenLocked() throws {
        try XCTSkipIf(screenIsLocked,
                      "WindowServer withholds self-pid AX windows while the session screen is locked")
    }
}

final class AccessibilityAuditEnvironmentTests: XCTestCase {
    func testLockStateReadsOnlyTheSessionScreenLockedFlag() {
        XCTAssertTrue(AccessibilityAuditEnvironment.screenIsLocked(session: ["CGSSessionScreenIsLocked": true]))
        XCTAssertTrue(AccessibilityAuditEnvironment.screenIsLocked(session: ["CGSSessionScreenIsLocked": NSNumber(value: 1)]))
        XCTAssertFalse(AccessibilityAuditEnvironment.screenIsLocked(session: ["CGSSessionScreenIsLocked": false]))
        XCTAssertFalse(AccessibilityAuditEnvironment.screenIsLocked(session: ["CGSSessionScreenIsLocked": NSNumber(value: 0)]))
        XCTAssertFalse(AccessibilityAuditEnvironment.screenIsLocked(session: ["CGSSessionScreenIsLocked": "1"]))
        XCTAssertFalse(AccessibilityAuditEnvironment.screenIsLocked(session: [:]))
        XCTAssertFalse(AccessibilityAuditEnvironment.screenIsLocked(session: nil))
    }
}
