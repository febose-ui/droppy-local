import XCTest
@testable import DroppyApp

@MainActor
final class AgentsFirstTests: XCTestCase {
    override func tearDown() { TestDefaults.removeAll(); super.tearDown() }

    func testOpeningTabDefaultsToScheduleInsteadOfAgents() {
        XCTAssertEqual(NotchHUDView.Tab.allCases.first, .agents)
        let defaults = TestDefaults.make().defaults
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: true, defaults: defaults), .today)
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: false, defaults: defaults), .today)
    }

    func testOpeningTabHonoursUserPreferenceAndFallsBackWhenShelfIsOff() {
        let defaults = TestDefaults.make().defaults
        defaults.set("Music", forKey: SettingsKey.openingTab)
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: true, defaults: defaults), .shelf)
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: false, defaults: defaults), .today)

        defaults.set("Usage", forKey: SettingsKey.openingTab)
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: true, defaults: defaults), .usage)

        defaults.set("Agents", forKey: SettingsKey.openingTab)
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: true, defaults: defaults), .agents)
    }

    func testTaskBarIsOrganisedIntoDailyMediaFilesAndAIGroups() {
        XCTAssertEqual(
            NotchHUDView.taskBarGroups(shelfEnabled: true),
            [
                [.today, .homework, .notes],
                [.shelf, .files, .clipboard],
                [.agents, .usage],
            ]
        )
        XCTAssertEqual(
            NotchHUDView.taskBarGroups(shelfEnabled: false),
            [
                [.today, .homework, .notes],
                [.files, .clipboard],
                [.agents, .usage],
            ]
        )
    }
}
