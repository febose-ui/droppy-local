import XCTest
@testable import DroppyApp

final class LoggingTests: XCTestCase {
    func testLoggingRedactsTokenShapesBeforeUnifiedLog() {
        let secret = "export STRIPE_KEY=sk_live_123456789abcdef and Bearer abcdefghijklmnop"
        let safe = SecretRedactor.redact(secret)
        XCTAssertFalse(safe.contains("sk_live_123456789abcdef"))
        XCTAssertFalse(safe.contains("Bearer abcdefghijklmnop"))
        XCTAssertTrue(safe.contains(SecretRedactor.mask))
    }

    /// Review harnesses intentionally write machine-readable stdout for their
    /// scripts; production service failures must not use print/NSLog. This
    /// source audit pins the two categories that previously escaped unified
    /// logging while leaving CLI review fixtures intact.
    func testProductionLoggingUsesUnifiedCategories() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let launch = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Services/LaunchAtLoginService.swift"))
        let hub = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Services/Agents/AgentHub.swift"))
        XCTAssertFalse(launch.contains("print("))
        XCTAssertFalse(hub.contains("NSLog("))
        XCTAssertTrue(launch.contains("DroppyLog.launchAtLogin"))
        XCTAssertTrue(hub.contains("DroppyLog.agents"))
    }
}
