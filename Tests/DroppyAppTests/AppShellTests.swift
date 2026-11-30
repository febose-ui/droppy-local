import XCTest
@testable import DroppyApp

final class AppShellTests: XCTestCase {
    func testVisibilityGuardAllowsEitherSurfaceAloneButNotNeither() {
        XCTAssertTrue(AppVisibilityGuard.mayDisable(.menuBar, menuBar: true, dock: true))
        XCTAssertTrue(AppVisibilityGuard.mayDisable(.dock, menuBar: true, dock: true))
        XCTAssertFalse(AppVisibilityGuard.mayDisable(.menuBar, menuBar: true, dock: false))
        XCTAssertFalse(AppVisibilityGuard.mayDisable(.dock, menuBar: false, dock: true))
    }

    func testVisibilityGuardRepairsExternallyHiddenAppThroughMenuBar() {
        let resolved = AppVisibilityGuard.resolved(menuBar: false, dock: false)
        XCTAssertTrue(resolved.menuBar)
        XCTAssertFalse(resolved.dock)
        XCTAssertTrue(resolved.repaired)

        let unchanged = AppVisibilityGuard.resolved(menuBar: false, dock: true)
        XCTAssertFalse(unchanged.menuBar)
        XCTAssertTrue(unchanged.dock)
        XCTAssertFalse(unchanged.repaired)
    }

    func testFreshInstallKeepsDroppyOutOfTheDockWithMenuBarRecovery() {
        let (_, defaults) = TestDefaults.make()
        let visibility = AppVisibilityGuard.resolved(
            menuBar: SettingsKey.bool(SettingsKey.menuBarIcon, default: true),
            dock: SettingsKey.bool(SettingsKey.dockIcon, default: AppVisibilityGuard.dockIconVisibleByDefault)
        )
        XCTAssertTrue(visibility.menuBar, "the menu bar item remains the visible way back into Droppy")
        XCTAssertFalse(visibility.dock, "a fresh install must not put Droppy in the Dock")
        XCTAssertFalse(visibility.repaired)
        XCTAssertNil(defaults.object(forKey: SettingsKey.menuBarIcon), "the recovery path needs no written preference")
    }

    func testHelpMenuHasReachableDestinations() {
        let target = NSObject()
        let items = HelpMenuPlan.makeItems(target: target)
        XCTAssertEqual(items.map(\.title), ["Keyboard Shortcuts…", "What’s New", "Troubleshooting"])
        XCTAssertEqual(items.map { $0.action.map(NSStringFromSelector) }, [
            "openKeyboardShortcuts:",
            "showWhatsNewFromMenu:",
            "openTroubleshooting:",
        ])
        XCTAssertTrue(items.allSatisfy { $0.target === target })
    }
}
