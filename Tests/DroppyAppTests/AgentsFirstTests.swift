import XCTest
@testable import DroppyApp

@MainActor
final class AgentsFirstTests: XCTestCase {
    override func tearDown() { TestDefaults.removeAll(); super.tearDown() }

    func testAgentsLeadThePagerAndOpenFirstWhileAnySourceIsOn() {
        XCTAssertEqual(NotchHUDView.Tab.allCases.first, .agents)
        let defaults = TestDefaults.make().defaults
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: true, defaults: defaults), .agents)
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: false, defaults: defaults), .agents)
    }

    func testWithEveryAgentSourceOffTheNotchOpensWhereItUsedTo() {
        let defaults = TestDefaults.make().defaults
        for tool in AgentSession.Tool.allCases { defaults.set(false, forKey: AgentVisibility.key(tool)) }
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: true, defaults: defaults), .shelf)
        XCTAssertEqual(NotchHUDView.openingTab(shelfEnabled: false, defaults: defaults), .today)
    }
}
