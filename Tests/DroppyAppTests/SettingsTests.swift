import AppKit
import Combine
import CoreAudio
import XCTest
@testable import DroppyApp

    @MainActor
final class SettingsTests: XCTestCase {
    func freshDefaults(_ name: String = #function) -> UserDefaults {
        TestDefaults.make("DroppyApp.Tests.\(name)").defaults
    }

    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func trayFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("droppy-tray-\(UUID().uuidString)", isDirectory: true)
    }

    func waitFor(_ condition: @MainActor @escaping () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func shake(_ detector: inout ShakeDetector, swings: [CGFloat], step: TimeInterval = 0.08) -> Bool {
        var time: TimeInterval = 100
        for x in swings {
            if detector.feed(x: x, at: time) { return true }
            time += step
        }
        return false
    }

    func tempFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("x".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Shortcuts, Quick Actions, Converter, Clipboard order

    func writeTestPNG(to url: URL) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }

    func agentHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("droppy-agents-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude/sessions"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    func writeLines(_ lines: [[String: Any]], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func writeClaudeSession(home: URL, pid: Int, id: String, status: String, startedAt: Date, since: Date) throws {
        let record: [String: Any] = [
            "pid": pid, "sessionId": id, "cwd": "/Users/x/my.app", "startedAt": startedAt.timeIntervalSince1970 * 1000,
            "status": status, "statusUpdatedAt": since.timeIntervalSince1970 * 1000, "name": "Auto title",
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: home.appendingPathComponent(".claude/sessions/\(pid).json"))
    }

    // MARK: Now Playing queue, output glyphs, Clips cards

    // MARK: Finishes

    // MARK: Identity

    // MARK: Agents everywhere

    func agent(_ id: String, _ tool: AgentSession.Tool = .claude, working: Bool, task: String = "Do the thing", activity: String? = nil) -> AgentSession {
        AgentSession(id: id, tool: tool, project: "droppy", task: task, activity: activity, isWorking: working,
                     startedAt: Date(timeIntervalSince1970: 1_800_000_000), statusSince: Date(timeIntervalSince1970: 1_800_000_600))
    }

    // MARK: 2026-11-17 evening — dead Settings controls audit

}
