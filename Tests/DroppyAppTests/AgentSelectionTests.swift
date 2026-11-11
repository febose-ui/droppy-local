import XCTest
@testable import DroppyApp

@MainActor
final class AgentSelectionTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testAgentSelectionDefaultsToAllAndHidesDisabledSessions() {
        let defaults = TestDefaults.make().defaults
        XCTAssertEqual(AgentVisibility.enabled(in: defaults), Set(AgentSession.Tool.allCases))
        defaults.set(false, forKey: AgentVisibility.key(.claude))
        let monitor = AgentMonitor(defaults: defaults)
        let now = Date()
        let sessions = AgentSession.Tool.allCases.map {
            AgentSession(id: $0.rawValue, tool: $0, project: "Fixture", task: "Work", activity: nil,
                         isWorking: true, startedAt: now, statusSince: now)
        }
        monitor.apply(sessions, announce: false)
        let visible = AgentSession.Tool.allCases.count - 1 // all but Claude
        XCTAssertEqual(monitor.sessions.count, visible)
        XCTAssertEqual(monitor.summary?.working, visible)
        XCTAssertFalse(monitor.sessions.contains { $0.tool == .claude })
        for tool in AgentSession.Tool.allCases { defaults.set(false, forKey: AgentVisibility.key(tool)) }
        monitor.settingsChanged()
        XCTAssertTrue(monitor.sessions.isEmpty)
        XCTAssertNil(monitor.summary)
        monitor.stopBackgroundPolling()
    }

    func testMissingAgentDirectoriesAreEmptyAndDisabledReadersAreEmpty() async {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let reader = AgentActivityReader(home: home, isAlive: { _ in false })
        let missing = await reader.sessions(now: Date())
        XCTAssertTrue(missing.isEmpty)
        let disabled = await reader.sessions(now: Date(), tools: [])
        XCTAssertTrue(disabled.isEmpty)
    }

    func testMissingAppHasNoLaunchTargetAndGrokUsesLocalApp() {
        for tool in AgentSession.Tool.allCases {
            XCTAssertNil(AgentLauncher.applicationPath(for: tool, exists: { _ in false }))
        }
        let path = AgentLauncher.applicationPath(for: .grok, exists: { $0 == "/Applications/Grok Bot Local.app" })
        XCTAssertEqual(path, "/Applications/Grok Bot Local.app")
    }
}
