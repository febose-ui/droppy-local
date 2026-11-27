import XCTest
@testable import DroppyApp

final class LockNowPlayingTests: XCTestCase {
    func testLidAwakeAutoOffOnlyOnLowUnpluggedBattery() {
        XCTAssertTrue(LidAwakeSafety.shouldAutoDisable(level: 20, hasBattery: true, isCharging: false, minimumBattery: 25))
        XCTAssertFalse(LidAwakeSafety.shouldAutoDisable(level: 20, hasBattery: true, isCharging: true, minimumBattery: 25))
        XCTAssertFalse(LidAwakeSafety.shouldAutoDisable(level: 80, hasBattery: true, isCharging: false, minimumBattery: 25))
        XCTAssertFalse(LidAwakeSafety.shouldAutoDisable(level: 10, hasBattery: false, isCharging: false, minimumBattery: 25))
    }

    func testIndicatorIsExplicitAboutOnOffAndAutoOff() {
        XCTAssertEqual(LidAwakeSafety.indicatorText(active: true, autoOffReason: nil), "Lid-closed awake on")
        XCTAssertEqual(LidAwakeSafety.indicatorText(active: false, autoOffReason: nil), "Lid-closed awake off")
        XCTAssertTrue(LidAwakeSafety.indicatorText(active: false, autoOffReason: "Battery below 25%").contains("Auto-off"))
    }

    func testLockNowPlayingHasADefaultShortcut() {
        XCTAssertNotNil(ShortcutAction.lockNowPlaying.defaultCombo)
        XCTAssertEqual(ShortcutAction.lockNowPlaying.group, .shelf)
    }
}
