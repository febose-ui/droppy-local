import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class IntegrationRoundTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testRunLoopDetectsA150MillisecondBlock() async throws {
        let found = expectation(description: "main-run-loop stall")
        found.assertForOverFulfill = false
        let monitor = MainRunLoopMonitor { elapsed in
            XCTAssertGreaterThanOrEqual(elapsed, 0.1)
            found.fulfill()
        }
        monitor.start()
        defer { monitor.stop() }
        DispatchQueue.main.async { Thread.sleep(forTimeInterval: 0.15) }
        await fulfillment(of: [found], timeout: 3)
    }

    func testClipboardCapturesAndRecopiesOnAnIsolatedPasteboard() async throws {
        let board = NSPasteboard(name: .init("DroppyIntegration-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        board.clearContents()
        board.setString("clipboard integration fixture", forType: .string)
        service.checkPasteboard()
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.items.first?.text, "clipboard integration fixture")
        let item = try XCTUnwrap(service.items.first)
        board.clearContents()
        service.copyToClipboard(item)
        XCTAssertEqual(board.string(forType: .string), item.text)
    }

    func testRealFolderEventsReachTrayAndStopAfterDisable() async throws {
        let defaults = TestDefaults.make().defaults
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        defaults.set(true, forKey: "settings.general.trackedFolders")
        defaults.set(folder.path, forKey: SettingsKey.trackedFolderList)
        var received: [URL] = []
        let watcher = TrackedFolders(defaults: defaults, onFiles: { received += $0 })
        defer { watcher.stop() }
        watcher.applySettings()
        for _ in 0..<200 where watcher.watchedPaths.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(watcher.watchedPaths, [folder.path])
        let file = folder.appendingPathComponent("fixture.txt")
        try Data("fixture".utf8).write(to: file)
        for _ in 0..<200 where received.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(received, [file])
        defaults.set(false, forKey: "settings.general.trackedFolders")
        watcher.applySettings()
        XCTAssertTrue(watcher.watchedPaths.isEmpty)
        try Data("fixture".utf8).write(to: folder.appendingPathComponent("disabled.txt"))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(received, [file])
    }
}
