import AppKit
import XCTest
@testable import DroppyApp

/// Optional service-only idle probe. Deliberately does not create AppDelegate,
/// poll the real pasteboard, inspect players, agent homes or iCloud.
@MainActor
final class IdleFixtureTests: XCTestCase {
    func testIsolatedServicesIdle() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["DROPPY_IDLE_FIXTURE_OUTPUT"],
              let tool = environment["DROPPY_IDLE_FIXTURE_TOOL"] else {
            throw XCTSkip("Opt-in service-only benchmark; see docs/GAP_ANALYSIS.md")
        }
        let defaults = TestDefaults.make().defaults
        defer { TestDefaults.removeAll() }
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { nil }, scriptExecutor: { _, done in done(nil) })
        let stats = SystemStatsService(batteryReader: { .init() }, cpuReader: { 0 }, memoryReader: { .init() }, startPolling: false)
        let timer = TimerService(playAlarm: {})
        try await Task.sleep(for: .seconds(2))
        _ = FileManager.default.createFile(atPath: output, contents: nil)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: output))
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = [String(ProcessInfo.processInfo.processIdentifier), "60"]
        process.standardOutput = handle
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        XCTAssertEqual(process.terminationStatus, 0)
        withExtendedLifetime((clipboard, player, stats, timer)) {}
    }
}
