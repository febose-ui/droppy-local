import XCTest
@testable import DroppyApp

final class IntroTests: XCTestCase {
    func testFirstRunIntroUsesExistingShownKeyAndOnlyShowsOnce() {
        let name = "DroppyAppTests.Intro.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(IntroCenter.shownKey, "didShowIntro")
        XCTAssertTrue(IntroCenter.shouldShow(defaults: defaults))
        IntroCenter.markShown(defaults: defaults)
        XCTAssertFalse(IntroCenter.shouldShow(defaults: defaults))
    }

    func testIntroRowsCoverTheCoreDailyWorkflows() {
        let rows = IntroContent.rows
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows.map(\.title), [
            "Open the island",
            "Files and clipboard",
            "Shake for a Basket",
            "Pulse quick actions",
            "Settings and permissions",
        ])
        let details = rows.map(\.detail).joined(separator: "\n")
        XCTAssertTrue(details.contains("Hover the notch"))
        XCTAssertTrue(details.contains("Drop files"))
        XCTAssertTrue(details.contains("Shake while dragging"))
        XCTAssertTrue(details.contains("Pulse shortcut"))
        XCTAssertTrue(details.contains("Permissions"))
        XCTAssertTrue(IntroContent.privacyNote.contains("on this Mac"))
    }
}
