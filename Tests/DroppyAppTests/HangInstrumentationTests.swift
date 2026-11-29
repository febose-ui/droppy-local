import Darwin
import Foundation
import XCTest
@testable import DroppyApp

/// Helper-level coverage for the opt-in hang instrumentation. A real main-thread
/// stall cannot be driven under the repo's no-pointer/keyboard rule, so the pure
/// gating, formatting and recorder logic is exercised directly with injected
/// sampling and writing. Every test here fails to compile on the pre-fix tree.
final class HangInstrumentationTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testRunLoopTurnValidationFieldsCarryWallClockRange() {
        let fields = MainRunLoopMonitor.stallValidationFields(duration: 0.125, began: 100.25, ended: 100.375)
        XCTAssertEqual(fields["began"], "100.25")
        XCTAssertEqual(fields["ended"], "100.375")
        XCTAssertEqual(fields["durationMilliseconds"], "125.0")
    }

    func testCaptureKeyIsOptInAndDocumented() {
        XCTAssertEqual(HangCapturePolicy.key, "settings.diagnostics.hangStacks")
        XCTAssertEqual(HangCapturePolicy.logFileName, "hang-stacks.log")

        let defaults = TestDefaults.make().defaults
        XCTAssertFalse(HangCapturePolicy(defaults: defaults).enabled, "missing key must be off")

        defaults.set(false, forKey: HangCapturePolicy.key)
        XCTAssertFalse(HangCapturePolicy(defaults: defaults).enabled)

        defaults.set(true, forKey: HangCapturePolicy.key)
        XCTAssertTrue(HangCapturePolicy(defaults: defaults).enabled)
    }

    func testSharedGateReadsTheSameDefaultsKey() {
        let defaults = TestDefaults.make().defaults
        XCTAssertFalse(HangInstrumentation.shouldStart(defaults: defaults))
        defaults.set(true, forKey: HangCapturePolicy.key)
        XCTAssertTrue(HangInstrumentation.shouldStart(defaults: defaults))
    }

    func testDisabledPathMakesNoMachCall() {
        let defaults = TestDefaults.make().defaults // key unset
        let log = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyHangOff-\(UUID().uuidString)/hang-stacks.log")
        defer { try? FileManager.default.removeItem(at: log.deletingLastPathComponent()) }

        let instrument = HangInstrumentation(logURL: log)
        let machCalls = IntBox()
        instrument.startIfEnabled(mainThread: {
            machCalls.value += 1
            return mach_thread_self()
        }, defaults: defaults)
        instrument.stop()

        XCTAssertEqual(machCalls.value, 0, "disabled path must not touch the sampler")
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path),
                       "disabled path must not create a log")
    }

    func testEnabledPathEvaluatesTheMainThreadProviderOnce() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: HangCapturePolicy.key)
        let log = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyHangOn-\(UUID().uuidString)/hang-stacks.log")
        defer { try? FileManager.default.removeItem(at: log.deletingLastPathComponent()) }

        // Huge interval so no timer tick (and therefore no sample or write)
        // happens during this test; we only observe that the gate opened.
        let instrument = HangInstrumentation(sampleInterval: 3600, stallThreshold: 3600, logURL: log)
        let machCalls = IntBox()
        instrument.startIfEnabled(mainThread: {
            machCalls.value += 1
            return mach_thread_self()
        }, defaults: defaults)
        instrument.stop()

        XCTAssertEqual(machCalls.value, 1, "enabled path must capture the main thread port")
    }

    func testFormatIncludesDurationAndEveryFrame() {
        let line = HangStackRecorder.format(duration: 0.256,
                                            frames: ["ImageIO CGImageDecode", "AppKit drawRect"])
        XCTAssertTrue(line.contains("0.256s"), line)
        XCTAssertTrue(line.contains("ImageIO CGImageDecode"), line)
        XCTAssertTrue(line.contains("AppKit drawRect"), line)
        XCTAssertTrue(line.contains("main thread stalled"), line)
        // Timestamp/duration line, one line per frame, and a trailing newline.
        XCTAssertEqual(line.split(separator: "\n", omittingEmptySubsequences: false).count, 4)

        let empty = HangStackRecorder.format(duration: 1.5, frames: [])
        XCTAssertTrue(empty.contains("1.500s"), empty)
        XCTAssertTrue(empty.contains("<no frames sampled>"), empty)
    }

    func testRecorderDeduplicatesFramesAndHonoursCap() {
        let calls = IntBox()
        let recorder = HangStackRecorder(sampleFrames: {
            calls.value += 1
            return ["frame-A", "frame-B", "frame-A"]
        }, writeLine: { _ in }, maxFrames: 3)

        recorder.capture()
        recorder.capture()
        XCTAssertEqual(calls.value, 2)
        XCTAssertEqual(recorder.collectedFrames, ["frame-A", "frame-B"])
    }

    func testRecorderWritesOneEntryPerStallToTheLog() throws {
        let log = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyHangRec-\(UUID().uuidString)/hang-stacks.log")
        defer { try? FileManager.default.removeItem(at: log.deletingLastPathComponent()) }

        let written = LinesBox()
        let recorder = HangStackRecorder(sampleFrames: { ["ScreenshotMonitorService decode", "ImageIO"] },
                                         writeLine: { line in written.lines.append(line) })

        recorder.capture()
        recorder.finish(duration: 0.42)
        XCTAssertEqual(written.lines.count, 1)
        XCTAssertTrue(written.lines[0].contains("0.420s"))
        XCTAssertTrue(written.lines[0].contains("ScreenshotMonitorService decode"))

        // Samples do not leak into the next stall.
        recorder.finish(duration: 0.11)
        XCTAssertEqual(written.lines.count, 2)
        XCTAssertTrue(written.lines[1].contains("<no frames sampled>"), written.lines[1])

        let text = written.lines.joined()
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: log)
        let onDisk = try String(contentsOf: log, encoding: .utf8)
        XCTAssertEqual(onDisk, text)
    }
}

/// Mutable storage captured by @Sendable test closures; in these tests every
/// access is synchronous on the test thread, the box just satisfies Sendable.
private final class IntBox: @unchecked Sendable { var value = 0 }
private final class LinesBox: @unchecked Sendable { var lines: [String] = [] }
