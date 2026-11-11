import XCTest
@testable import DroppyApp

/// Only an installed copy may register itself to open at login.
@MainActor
final class InstallTests: XCTestCase {
    func testOnlyInstalledCopiesCountAsInstalled() {
        XCTAssertTrue(AppDelegate.isInstalledCopy(URL(fileURLWithPath: "/Applications/Droppy Local.app")))
        XCTAssertTrue(AppDelegate.isInstalledCopy(URL(fileURLWithPath: NSHomeDirectory() + "/Applications/Droppy Local.app")))
        XCTAssertFalse(AppDelegate.isInstalledCopy(URL(fileURLWithPath: "/Users/me/droppy/build/Droppy Local.app")))
        XCTAssertFalse(AppDelegate.isInstalledCopy(URL(fileURLWithPath: "/Applications/Utilities/Droppy Local.app")))
    }
}
