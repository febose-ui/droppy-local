import XCTest

final class StartupDeferralTests: XCTestCase {
    /// Guards the launch-path split: global chords and filesystem/watch service
    /// configuration are started by the deferred task, not before the first
    /// island frame is declared ready. Source-level because `AppDelegate` is a
    /// live app shell; behavior is measured in docs/measurements/startup-deferral.json.
    func testHotkeysAndServiceSettingsAreDeferredFromLaunchPath() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/AppDelegate.swift"))
        guard let launch = source.range(of: "func applicationDidFinishLaunching"),
              let deferred = source.range(of: "private func startDeferredStartupServices"),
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
