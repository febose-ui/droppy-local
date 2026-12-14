import XCTest
@testable import DroppyApp

final class SettingsUsabilityEnforcementTests: XCTestCase {
    func testEveryImmediateResetOrDeleteNamesItsConsequenceInAConfirmation() throws {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        let about = try String(contentsOf: directory.appendingPathComponent("Sources/DroppyApp/Views/Settings/SettingsAboutPane.swift"), encoding: .utf8)
        XCTAssertTrue(about.contains("confirmPanelReset = true"))
        XCTAssertTrue(about.contains("Reset the island panel size?"))
        XCTAssertTrue(about.contains("forgets the custom island width and height"))
        XCTAssertTrue(about.contains("Reset the preferences in this window?"))
        XCTAssertTrue(about.contains("clipboard history are not affected"))

        let account = try String(contentsOf: directory.appendingPathComponent("Sources/DroppyApp/Views/Settings/SettingsLocalAccountPane.swift"), encoding: .utf8)
        XCTAssertTrue(account.contains("Delete this local account?"))
        XCTAssertTrue(account.contains("removes your name and account ID"))

        let live = try String(contentsOf: directory.appendingPathComponent("Sources/DroppyApp/Views/Settings/SettingsLiveActivitiesPane.swift"), encoding: .utf8)
        XCTAssertTrue(live.contains("Delete old lap data?"))
        XCTAssertTrue(live.contains("can't be undone"))
    }

    func testRepresentativeSettingsValuesPersistAndRestoreInTemporaryDefaults() {
        let suite = "DroppySettingsRoundTrip-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cases: [(key: String, value: Any)] = [
            (SettingsKey.shelfSize, 2.0),
            (SettingsKey.historyLimit, 250),
            (SettingsKey.clearOnQuit, true),
            (SettingsKey.shortcutsFilter, "Assigned"),
        ]
        for test in cases {
            defaults.set(test.value, forKey: test.key)
        }
        let restored = UserDefaults(suiteName: suite)!
        for test in cases {
            switch test.value {
            case let value as Double: XCTAssertEqual(restored.double(forKey: test.key), value)
            case let value as Int: XCTAssertEqual(restored.integer(forKey: test.key), value)
            case let value as Bool: XCTAssertEqual(restored.bool(forKey: test.key), value)
            case let value as String: XCTAssertEqual(restored.string(forKey: test.key), value)
            default: XCTFail("unsupported fixture")
            }
        }
    }
}
