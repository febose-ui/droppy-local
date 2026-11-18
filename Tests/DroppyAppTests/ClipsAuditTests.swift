import AppKit
import XCTest
@testable import DroppyApp

/// Regressions from the 2026-11-18 Clips & clipboard area audit.
@MainActor
final class ClipsAuditTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    /// Runs a probe wrapper with a fake `swift` first on PATH. The wrapper's
    /// `exec swift ...` is therefore captured instead of launching the real
    /// helper: no pasteboard is written and nothing is compiled. The returned
    /// lines are the fake helper's arguments (helper path, command, board,
    /// count, bytes).
    private func probeArguments(script: String, args: [String], readyJSON: [String: String]?) throws -> [String] {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var scriptPath = ""
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("scripts").appendingPathComponent(script)
            if FileManager.default.fileExists(atPath: candidate.path) { scriptPath = candidate.path; break }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(scriptPath.isEmpty, "missing \(script) above \(#filePath)")

        let fakeBin = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyProbeFake-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeBin) }
        let fakeSwift = fakeBin.appendingPathComponent("swift")
        try "#!/bin/sh\nprintf '%s\\n' \"$@\"\n".write(to: fakeSwift, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeSwift.path)

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = fakeBin.path + ":" + (env["PATH"] ?? "") + ":/usr/bin:/bin:/opt/homebrew/bin"
        if let readyJSON {
            let ready = fakeBin.appendingPathComponent("ready.json")
            try JSONSerialization.data(withJSONObject: readyJSON).write(to: ready)
            env["DROPPY_READY_JSON"] = ready.path
        } else {
            env.removeValue(forKey: "DROPPY_READY_JSON")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [scriptPath] + args
        process.environment = env
        let output = Pipe(), error = Pipe()
        process.standardOutput = output
        process.standardError = error
        try process.run()
        process.waitUntilExit()
        let stderr = String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, "probe failed: \(stderr)")
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// Fails before the fix: `200 4096` were treated as a board literally named
    /// "200" (with count 4096) instead of count/bytes for the review board.
    func testClipboardProbeUsesPositionalsAsCountAndBytesWithReadyJSON() throws {
        let call = try probeArguments(script: "probe-hangs-clipboard.sh", args: ["7", "11"],
                                      readyJSON: ["clipboard": "DroppyReview-fixture-clipboard"])
        XCTAssertEqual(call.count, 5)
        XCTAssertEqual(call[1], "clipboard")
        XCTAssertEqual(call[2], "DroppyReview-fixture-clipboard")
        XCTAssertEqual(call[3], "7")
        XCTAssertEqual(call[4], "11")
        XCTAssertTrue(call[2].hasPrefix("DroppyReview-"), "the probe must target a named review board")
    }

    /// Guard: the documented manual form still works without the review JSON.
    func testClipboardProbeStillAcceptsAnExplicitBoardWithoutReadyJSON() throws {
        let call = try probeArguments(script: "probe-hangs-clipboard.sh", args: ["MyBoard", "7", "11"], readyJSON: nil)
        XCTAssertEqual(call[1], "clipboard")
        XCTAssertEqual(call[2], "MyBoard")
        XCTAssertEqual(call[3], "7")
        XCTAssertEqual(call[4], "11")
    }

    /// Fails before the fix twice: the positionals were read as a board name,
    /// and ready.json names the drag board "dragBoard" rather than "drag".
    func testDropProbeUsesPositionalsAsCountAndBytesWithReadyJSON() throws {
        let call = try probeArguments(script: "probe-hangs-drop.sh", args: ["3", "5"],
                                      readyJSON: ["clipboard": "DroppyReview-fixture-clipboard",
                                                  "dragBoard": "DroppyReview-fixture-drag"])
        XCTAssertEqual(call.count, 5)
        XCTAssertEqual(call[1], "drop")
        XCTAssertEqual(call[2], "DroppyReview-fixture-drag")
        XCTAssertEqual(call[3], "3")
        XCTAssertEqual(call[4], "5")
        XCTAssertTrue(call[2].hasPrefix("DroppyReview-"), "the probe must target a named review board")
    }

    /// Fails before the fix: expired clips survived the "Keep entries for"
    /// window across an idle gap because pruning only ran at launch and on a
    /// pasteboard change. Reading history for display now triggers it, with no
    /// new always-on timer.
    func testRetentionPrunesWhenHistoryIsShownAfterAnIdleGap() async throws {
        let defaults = TestDefaults.make().defaults
        defaults.set("1 day", forKey: SettingsKey.keepEntriesFor)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        let expired = ClipboardItem(type: .all, text: "expired", date: Date(timeIntervalSinceNow: -2 * 86400))
        let fresh = ClipboardItem(type: .all, text: "fresh", date: Date())
        service.recordCapture(expired)
        service.recordCapture(fresh)
        XCTAssertEqual(service.items.count, 2, "a pasteboard change is not implied by displaying history")

        _ = service.filteredItems // what the Clips page reads when it renders
        for _ in 0..<300 where service.items.count > 1 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.items.map(\.text), ["fresh"])
    }
}
