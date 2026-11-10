import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class MenuTrackingTests: XCTestCase {
    func testNestedMenusHoldUntilBothFinishAndStopReleasesObservers() {
        let tracker = IslandMenuTracking()
        defer { tracker.stop() }
        let parent = NSMenu(), child = NSMenu()
        let center = NotificationCenter.default
        center.post(name: NSMenu.didBeginTrackingNotification, object: parent)
        center.post(name: NSMenu.didBeginTrackingNotification, object: child)
        XCTAssertTrue(tracker.isTracking)
        center.post(name: NSMenu.didEndTrackingNotification, object: child)
        XCTAssertTrue(tracker.isTracking)
        center.post(name: NSMenu.didEndTrackingNotification, object: parent)
        XCTAssertFalse(tracker.isTracking)
        tracker.stop()
        center.post(name: NSMenu.didBeginTrackingNotification, object: parent)
        XCTAssertFalse(tracker.isTracking)
    }
}
