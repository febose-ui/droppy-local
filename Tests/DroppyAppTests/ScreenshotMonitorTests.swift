import XCTest
@testable import DroppyApp

/// The screenshot folder is watched by a dispatch source whose event handler
/// used to enumerate, stat and decode a large image on the main run loop.
/// These cover the pure selection the off-main worker now performs.
final class ScreenshotMonitorTests: XCTestCase {
    func testOnlyScreenshotNamesAreConsidered() {
        XCTAssertTrue(ScreenshotMonitorService.isScreenshotName("Screenshot 2026-11-17 at 08.00.00.png"))
        XCTAssertTrue(ScreenshotMonitorService.isScreenshotName("Screen Shot 2026-11-17.png"))
        XCTAssertFalse(ScreenshotMonitorService.isScreenshotName("notes.txt"))
        XCTAssertFalse(ScreenshotMonitorService.isScreenshotName("my-Screenshot.png"))
    }

    func testNewestPicksTheLatestRecentScreenshotAndIgnoresStaleOnes() {
        let now = Date()
        let old = URL(fileURLWithPath: "/tmp/Screenshot old.png")
        let recent = URL(fileURLWithPath: "/tmp/Screenshot recent.png")
        let newest = URL(fileURLWithPath: "/tmp/Screen Shot latest.png")
        let unrelated = URL(fileURLWithPath: "/tmp/notes.txt")
        let entries = [
            (old, now.addingTimeInterval(-3600)),
            (recent, now.addingTimeInterval(-2)),
            (newest, now.addingTimeInterval(-1)),
            (unrelated, now),
        ]
        XCTAssertEqual(ScreenshotMonitorService.newest(entries, now: now)?.0, newest)
        XCTAssertNil(ScreenshotMonitorService.newest([(old, now.addingTimeInterval(-3600))], now: now))
        XCTAssertNil(ScreenshotMonitorService.newest([], now: now))
    }
}
