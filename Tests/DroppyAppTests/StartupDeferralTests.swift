import XCTest


private func concatenatedAppDelegateSources(root: URL) throws -> String {
    let directory = root.appendingPathComponent("Sources/DroppyApp", isDirectory: true)
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .filter { $0 == "AppDelegate.swift" || ($0.hasPrefix("AppDelegate+") && $0.hasSuffix(".swift")) }
        .sorted { ($0 == "AppDelegate.swift" ? "0" : "1\($0)") < ($1 == "AppDelegate.swift" ? "0" : "1\($1)") }
    return try names.map { try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
}

final class StartupDeferralTests: XCTestCase {
    /// Guards the launch-path split: global chords and filesystem/watch service
    /// configuration are started by the deferred task, not before the first
    /// island frame is declared ready. Source-level because `AppDelegate` is a
    /// live app shell; behavior is measured in docs/measurements/startup-deferral.json.
    func testHotkeysAndServiceSettingsAreDeferredFromLaunchPath() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try concatenatedAppDelegateSources(root: root)
        guard let launch = source.range(of: "func applicationDidFinishLaunching"),
              let deferred = source.range(of: "func startDeferredStartupServices"),
              let launchEnd = source.range(of: "scheduleDeferredStartupServices()", range: launch.lowerBound..<source.endIndex) else {
            return XCTFail("startup sections not found")
        }
        let launchSource = String(source[launch.lowerBound..<launchEnd.upperBound])
        let deferredSource = String(source[deferred.lowerBound..<source.endIndex])
        XCTAssertFalse(launchSource.contains("setupHotkeys()"), "hotkeys are back on the launch path")
        XCTAssertTrue(launchSource.contains("applySettings(includeServiceSettings: false)"))
        XCTAssertTrue(deferredSource.contains("setupHotkeys()"))
        XCTAssertTrue(deferredSource.contains("applyServiceSettings()"))
    }
}
