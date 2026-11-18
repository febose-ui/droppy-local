import XCTest
@testable import DroppyApp

/// Connect / Repair / Disconnect against temporary config folders only.
final class AgentHookInstallerTests: XCTestCase {
    private var home: URL!
    private var hookSource: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hook-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        hookSource = home.appendingPathComponent("agent-hook-source")
        try "#!/usr/bin/env python3\nprint('v1')\n".write(to: hookSource, atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func installer(listening: Bool = true, trust: @escaping (URL) -> Bool = { _ in true }, trusted: Bool? = true) -> AgentHookInstaller {
        var installer = AgentHookInstaller(home: home, hookSource: hookSource)
        installer.isListening = { listening }
        installer.recordCodexTrust = trust
        installer.readCodexTrust = { _ in trusted }
        return installer
    }

    private func write(_ object: [String: Any], _ path: String) throws {
        try JSONSerialization.data(withJSONObject: object).write(to: home.appendingPathComponent(path))
    }

    private func read(_ path: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent(path))) as? [String: Any])
    }

    private let otherHook: [String: Any] = ["matcher": "*", "hooks": [["type": "command", "command": "orca-hook.sh", "timeout": 10]]]

    func testConnectAddsOnlyDroppyEntriesKeepsOthersAndBacksUp() throws {
        try write(["model": "opus", "hooks": ["PostToolUse": [otherHook], "Notification": [otherHook]]], ".claude/settings.json")
        let installer = installer()
        XCTAssertEqual(installer.status(.claude).summary, "Not connected")

        let report = try installer.connect(.claude)
        let backup = try XCTUnwrap(report.backup)
        XCTAssertTrue(backup.lastPathComponent.hasPrefix("settings.json.bak-droppy-"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.stableHook.path))

        let config = try read(".claude/settings.json")
        XCTAssertEqual(config["model"] as? String, "opus")
        let hooks = try XCTUnwrap(config["hooks"] as? [String: Any])
        let post = try XCTUnwrap(hooks["PostToolUse"] as? [[String: Any]])
        XCTAssertEqual(post.count, 2, "the other hook stays first, Droppy's is added after it")
        XCTAssertEqual(((post[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String), "orca-hook.sh")
        XCTAssertNotNil(hooks["Notification"])
        let permission = try XCTUnwrap((hooks["PermissionRequest"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])
        XCTAssertEqual(permission.first?["timeout"] as? Int, 600)
        XCTAssertEqual(permission.first?["command"] as? String, "\"\(installer.stableHook.path)\" --agent claude")

        let status = installer.status(.claude)
        XCTAssertTrue(status.isGood, status.summary)
        XCTAssertEqual(status.summary, "Connected")
        XCTAssertNil(status.trusted)
    }

    func testOldRepoEntriesNeedRepairAndRepairReplacesThem() throws {
        let old: [String: Any] = ["hooks": [["type": "command", "command": "\"/Users/me/droppy/bin/agent-hook\" --agent codex", "timeout": 600]], "matcher": "*"]
        try write(["hooks": ["PermissionRequest": [otherHook, old]]], ".codex/hooks.json")
        var trustCalls = 0
        let installer = installer(trust: { _ in trustCalls += 1; return true })
        let before = installer.status(.codex)
        XCTAssertTrue(before.stale)
        XCTAssertEqual(before.summary, "Needs repair: the hook is out of date")

        let report = try installer.connect(.codex)
        XCTAssertEqual(report.trustRecorded, true)
        XCTAssertEqual(trustCalls, 1)
        let groups = try XCTUnwrap((try read(".codex/hooks.json"))["hooks"] as? [String: Any])
        let permission = try XCTUnwrap(groups["PermissionRequest"] as? [[String: Any]])
        XCTAssertEqual(permission.count, 2, "the old entry is gone, not duplicated")
        XCTAssertFalse(String(describing: groups).contains("/Users/me/droppy/bin"))
        XCTAssertTrue(installer.status(.codex).isGood)
    }

    func testStatusSeesOutdatedHookUntrustedCodexAndSilentApp() throws {
        let installer = installer(listening: false, trusted: false)
        try installer.connect(.codex)
        let status = installer.status(.codex)
        XCTAssertEqual(status.trusted, false)
        XCTAssertEqual(status.summary, "Needs repair: Codex doesn't trust the hook yet")
        try "#!/usr/bin/env python3\nprint('v2')\n".write(to: hookSource, atomically: true, encoding: .utf8)
        XCTAssertFalse(installer.status(.codex).current, "the app ships a newer hook")
        let listeningOff = self.installer(listening: false).status(.claude)
        XCTAssertFalse(listeningOff.reachable)
    }

    func testDisconnectRestoresTheBackupWhenNothingElseChanged() throws {
        let original: [String: Any] = ["model": "opus", "hooks": ["Stop": [otherHook]]]
        try write(original, ".claude/settings.json")
        let before = try Data(contentsOf: home.appendingPathComponent(".claude/settings.json"))
        let installer = installer()
        try installer.connect(.claude)
        try installer.connect(.claude) // repair again: the first backup is still the one to restore
        let report = try installer.disconnect(.claude)
        XCTAssertTrue(report.restoredBackup)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(".claude/settings.json")), before)
        XCTAssertEqual(installer.status(.claude).summary, "Not connected")
    }

    func testDisconnectKeepsOtherPeoplesLaterChanges() throws {
        try write(["hooks": ["Stop": [otherHook]]], ".claude/settings.json")
        let installer = installer()
        try installer.connect(.claude)
        var config = try read(".claude/settings.json")
        config["theme"] = "dark" // someone else changed the file after Connect
        try write(config, ".claude/settings.json")
        let report = try installer.disconnect(.claude)
        XCTAssertFalse(report.restoredBackup)
        let after = try read(".claude/settings.json")
        XCTAssertEqual(after["theme"] as? String, "dark")
        XCTAssertFalse(String(describing: after).contains("agent-hook"))
        XCTAssertNotNil((after["hooks"] as? [String: Any])?["Stop"])
    }

    func testConnectWithoutAConfigCreatesOneAndNeverTouchesTheOtherAgent() throws {
        let installer = installer()
        try installer.connect(.claude)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude/settings.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex/hooks.json").path))
    }

    /// Status reads the full Droppy entry, not just its command: a shortened
    /// approval timeout would time out the card before a person can answer,
    /// so it must read as needing repair.
    func testStatusNeedsRepairWhenTheApprovalTimeoutOrMatcherChanged() throws {
        let installer = installer()
        try installer.connect(.claude)
        XCTAssertTrue(installer.status(.claude).isGood)

        var config = try read(".claude/settings.json")
        var hooks = try XCTUnwrap(config["hooks"] as? [String: Any])
        var permission = try XCTUnwrap(hooks["PermissionRequest"] as? [[String: Any]])
        var group = permission[0]
        var hook = try XCTUnwrap(group["hooks"] as? [[String: Any]])
        hook[0]["timeout"] = 5
        group["hooks"] = hook
        permission[0] = group
        hooks["PermissionRequest"] = permission
        config["hooks"] = hooks
        try write(config, ".claude/settings.json")

        let changed = installer.status(.claude)
        XCTAssertTrue(changed.stale, "the 600 second approval window was shortened")
        XCTAssertFalse(changed.installed)
        XCTAssertEqual(changed.summary, "Needs repair: the hook is out of date")

        _ = try installer.connect(.claude)
        XCTAssertTrue(installer.status(.claude).isGood, "repair restores the entry")
    }

    func testStatusNeedsRepairWhenTheApprovalMatcherChanged() throws {
        let installer = installer()
        try installer.connect(.claude)
        var config = try read(".claude/settings.json")
        var hooks = try XCTUnwrap(config["hooks"] as? [String: Any])
        var permission = try XCTUnwrap(hooks["PermissionRequest"] as? [[String: Any]])
        permission[0]["matcher"] = "Edit"
        hooks["PermissionRequest"] = permission
        config["hooks"] = hooks
        try write(config, ".claude/settings.json")

        let changed = installer.status(.claude)
        XCTAssertTrue(changed.stale, "a matcher that misses commands is not a working approval hook")
        XCTAssertFalse(changed.installed)
    }

    /// Disconnect works on a config that was installed by hand: there is no
    /// install record yet, so ~/.notchagent may not exist at all.
    func testDisconnectWithoutAPriorConnectStillSucceeds() throws {
        try write(["hooks": ["Stop": [otherHook]]], ".claude/settings.json")
        let installer = installer()
        XCTAssertNoThrow(try installer.disconnect(.claude))
        let after = try read(".claude/settings.json")
        XCTAssertNotNil((after["hooks"] as? [String: Any])?["Stop"], "someone else's hook stays")
        XCTAssertFalse(String(describing: after).contains("agent-hook"))
    }

    func testUnreadableConfigIsLeftAlone() throws {
        try "{ not json".write(to: home.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try installer().connect(.claude))
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent(".claude/settings.json"), encoding: .utf8), "{ not json")
    }

    @MainActor
    func testCliDiscoveryFindsMiseAsdfAndPackageManagers() {
        let testHome = URL(fileURLWithPath: "/Users/testuser")
        let miseCodex = "/Users/testuser/.local/share/mise/shims/codex"
        let asdfClaude = "/Users/testuser/.asdf/shims/claude"
        let paths: Set<String> = [miseCodex, asdfClaude]
        let exists: (String) -> Bool = { paths.contains($0) }

        XCTAssertEqual(AgentTerminalLauncher.cliPath(for: .codex, home: testHome, exists: exists), miseCodex)
        XCTAssertEqual(AgentTerminalLauncher.cliPath(for: .claude, home: testHome, exists: exists), asdfClaude)
        XCTAssertEqual(CodexHookTrust.codexBinary(home: testHome, exists: exists), miseCodex)
        XCTAssertTrue(AgentHookCenter.cliInstalled(.codex, home: testHome, exists: exists))
        XCTAssertTrue(AgentHookCenter.cliInstalled(.claude, home: testHome, exists: exists))
        XCTAssertFalse(AgentHookCenter.cliInstalled(.codex, home: testHome, exists: { _ in false }))
    }
}
