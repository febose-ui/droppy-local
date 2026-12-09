import AppKit
import os
import SwiftUI
import XCTest
@testable import DroppyApp

/// PropertyAndInvariantTests — ISO8601 parser oracle properties, agent
/// monitor cleaning and SQLite offset invariants. Split by behavior cluster.
extension PropertyAndInvariantTests {
    func testFastISO8601MatchesReferenceOracleAndSpeedsUpParsing() {
        let refFractional = ISO8601DateFormatter()
        refFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let refPlain = ISO8601DateFormatter()
        refPlain.formatOptions = [.withInternetDateTime]

        let edgeCases = [
            "1970-01-01T00:00:00Z",
            "1970-01-01T00:00:00.000Z",
            "2000-02-29T12:34:56.7Z",
            "2024-02-29T23:59:59.999999Z",
            "2025-02-28T08:09:10.123456789Z",
            "2026-12-31T23:59:59Z",
            "2026-11-11T14:23:05+02:00",
            "2026-11-11T14:23:05.250-07:30",
            "1900-02-29T00:00:00Z", // 1900 is not a leap year
            "2026-02-29T00:00:00Z",
            "2026-04-31T10:00:00Z",
            "2026-13-01T00:00:00Z",
            "2026-01-01T24:00:00Z",
            "2026-01-01T00:60:00Z",
            "2026-01-01T00:00:60Z",
            "not-a-timestamp",
            ""
        ]
        for sample in edgeCases {
            let expected = refFractional.date(from: sample) ?? refPlain.date(from: sample)
            let actual = FastISO8601.parse(sample)
            XCTAssertEqual(SessionLapReader.date(sample), actual)
            if let expected {
                XCTAssertNotNil(actual, "Expected valid date for \(sample)")
                let hasSubMillis = sample.split(separator: ".").dropFirst().first.map { $0.prefix(while: \.isNumber).count > 3 } ?? false
                let tol = hasSubMillis ? 1.1e-3 : 1e-6
                XCTAssertEqual(actual?.timeIntervalSince1970 ?? -1, expected.timeIntervalSince1970, accuracy: tol, "Mismatch for \(sample)")
            } else {
                XCTAssertNil(actual, "Expected nil for \(sample)")
            }
        }

        // Sub-millisecond ordering preservation (FastISO8601 keeps microsecond/nanosecond ordering).
        let earlier = FastISO8601.parse("2026-11-11T12:00:00.123100Z")!
        let later = FastISO8601.parse("2026-11-11T12:00:00.123900Z")!
        XCTAssertLessThan(earlier, later)

        // Seeded property oracle across leap/non-leap years, fractional precisions, and offsets.
        var rng = SeededRNG(seed: 0x1508_601F_CAFE)
        var samples: [String] = []
        samples.reserveCapacity(500)
        for idx in 0..<500 {
            let year = rng.int(in: 1970...2099)
            let month = rng.int(in: 1...12)
            let day = rng.int(in: 1...31)
            let hour = rng.int(in: 0...23)
            let minute = rng.int(in: 0...59)
            let second = rng.int(in: 0...59)
            let fracCount = rng.int(in: 0...6)
            let frac: String
            if fracCount == 0 {
                frac = ""
            } else {
                var digits = "."
                for _ in 0..<fracCount {
                    digits.append(String(rng.int(in: 0...9)))
                }
                frac = digits
            }
            let tz = idx % 7 == 0 ? "+05:30" : (idx % 11 == 0 ? "-04:00" : "Z")
            let s = String(format: "%04d-%02d-%02dT%02d:%02d:%02d%@%@", year, month, day, hour, minute, second, frac, tz)
            samples.append(s)

            let expected = refFractional.date(from: s) ?? refPlain.date(from: s)
            let actual = FastISO8601.parse(s)
            if let expected {
                XCTAssertNotNil(actual, "Expected valid date for \(s)")
                let tol = fracCount > 3 ? 1.1e-3 : 1e-6
                XCTAssertEqual(actual?.timeIntervalSince1970 ?? -1, expected.timeIntervalSince1970, accuracy: tol, "Mismatch for \(s)")
            } else {
                XCTAssertNil(actual, "Expected nil for \(s)")
            }
        }

        // Formatting oracle check
        for sec in [0.0, 1_700_000_000.125, 1_794_493_385.987] {
            let date = Date(timeIntervalSince1970: sec)
            XCTAssertEqual(FastISO8601.string(from: date, fractionalSeconds: true), refFractional.string(from: date))
            XCTAssertEqual(FastISO8601.string(from: date, fractionalSeconds: false), refPlain.string(from: date))
        }

        // Allocation/throughput benchmark: cached/fast path beats uncached ISO8601DateFormatter()
        var utcBatch: [String] = []
        utcBatch.reserveCapacity(2000)
        for i in 0..<2000 {
            let day = 1 + (i % 28)
            let hour = i % 24
            let minute = i % 60
            let sec = (i * 7) % 60
            let ms = (i * 13) % 1000
            utcBatch.append(String(format: "2026-11-%02dT%02d:%02d:%02d.%03dZ", day, hour, minute, sec, ms))
        }
        let fastStart = CFAbsoluteTimeGetCurrent()
        var fastCount = 0
        for s in utcBatch where FastISO8601.parse(s) != nil { fastCount += 1 }
        let fastElapsed = CFAbsoluteTimeGetCurrent() - fastStart

        let slowStart = CFAbsoluteTimeGetCurrent()
        var slowCount = 0
        for s in utcBatch {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if f.date(from: s) != nil { slowCount += 1 }
        }
        let slowElapsed = CFAbsoluteTimeGetCurrent() - slowStart
        XCTAssertEqual(fastCount, slowCount)
        XCTAssertLessThan(fastElapsed, slowElapsed * 0.5,
                          "FastISO8601 (\(fastElapsed)s) must be far faster than uncached ISO8601DateFormatter (\(slowElapsed)s)")
    }

    @MainActor
    func testAgentMonitorCleaningAndClipboardCountInvariants() {
        XCTAssertEqual(AgentActivityReader.cleanPrompt("<system-reminder>ignore</system-reminder>Fix   the\n[Attached image #1] bug"), "Fix the bug")
        XCTAssertNil(AgentActivityReader.cleanPrompt("<tag>only metadata</tag> [Image 2]   \n"))
        XCTAssertEqual(AgentActivityReader.cleanReply("**Done** `here`\n```swift\nlet x = 1\n```\nNext"), "Done here Next")
        XCTAssertEqual(AgentActivityReader.cleanReply("Token sk-1234567890abcdef1234567890 in output"), "Token •••• in output")
        XCTAssertNil(AgentActivityReader.cleanReply("```bash\nls\n```\n***"))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("clip-count-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "test.clip.count.\(UUID().uuidString)")!
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let service = ClipboardService(startMonitoring: false, defaults: defaults, imagesDirectory: tempDir)
        service.addItem(ClipboardItem(type: .code, text: "hello world"))
        service.addItem(ClipboardItem(type: .files, text: "foo.txt", filePaths: ["/tmp/foo.txt"]))
        service.addItem(ClipboardItem(type: .code, text: "second text"))
        service.addItem(ClipboardItem(type: .images, text: "Image"))
        XCTAssertEqual(service.count(for: .all), service.items.count)
        for kind in ClipboardItemType.allCases where kind != .all {
            XCTAssertEqual(service.count(for: kind), service.items.filter { $0.type == kind }.count)
        }
    }

    func testSQLiteOffsetsCommitNotesAndFormatterInvariants() {
        // SQLite space-separated timestamps & offsets
        let bareSQLite = AntigravityReader.date("2026-11-10 12:19:26")
        let fracOffsetSQLite = FastISO8601.parse("2026-11-10 12:19:26.450792+00:00", allowSpaceSeparator: true)
        XCTAssertNotNil(bareSQLite)
        XCTAssertNotNil(fracOffsetSQLite)
        XCTAssertEqual((fracOffsetSQLite?.timeIntervalSince1970 ?? 0) - (bareSQLite?.timeIntervalSince1970 ?? 0), 0.450792, accuracy: 1e-6)
        XCTAssertEqual(AntigravityReader.date("2026-11-10 12:19:26.450792+00:00"), bareSQLite)
        XCTAssertNil(FastISO8601.parse("2026-11-10 12:19:26Z"))
        XCTAssertEqual(AntigravityReader.date("2026-11-10 14:19:26+02:00"), bareSQLite)
        XCTAssertEqual(DevinAgentReader.isoDate("2026-11-22T18:08:04.884834+00:00")?.timeIntervalSince1970 ?? -1,
                       FastISO8601.parse("2026-11-22T18:08:04.884834Z")?.timeIntervalSince1970 ?? -2, accuracy: 1e-6)

        // Commit detection & hash extraction parity
        XCTAssertTrue(LapBuilder.isCommit("cd repo && git -C /tmp commit -m 'msg'"))
        XCTAssertFalse(LapBuilder.isCommit("echo commit"))
        XCTAssertEqual(LapBuilder.commitHash("[main (root-commit) 1a2b3c4] Initial commit"), "1a2b3c4")
        XCTAssertNil(LapBuilder.commitHash("plain output without bracket hash"))
        XCTAssertTrue(AgentHub.isCommit("git -C /Users/ops/repo commit --amend"))
        XCTAssertFalse(AgentHub.isCommit("git status"))

        // T3Step normalization
        XCTAssertEqual(T3Step.commandWords(#"/bin/zsh -lc "swift test 2>&1 | tail""#), "swift test")
        XCTAssertEqual(T3Step.toolWords("Edit /Users/me/app/File.swift"), "Editing File.swift")
        XCTAssertEqual(T3Step.shortTitle("Updated /Users/me/dir/Sub.swift"), "Updated Sub.swift")

        // Note text & checklist parsing
        XCTAssertEqual(NoteText.displayTitle("Buy milk #Shopping #Errands-1"), "Buy milk")
        XCTAssertEqual(NoteText.tags(in: "Fix #Bug_1 and #bug_1 and #URL"), ["bug_1", "url"])
        let item = NoteText.checklistItem("  - [X]  Deploy build  ")
        XCTAssertEqual(item?.text, "Deploy build")
        XCTAssertEqual(item?.done, true)
        XCTAssertNil(NoteText.checklistItem("plain line"))

        // Calculator formatter trailing-zero trim without losing integer zeros
        XCTAssertEqual(LauncherEvaluator.format(100.0), "100")
        XCTAssertEqual(LauncherEvaluator.format(1.2500), "1.25")
        XCTAssertEqual(LauncherEvaluator.format(0.0000123), "0.0000123")
    }
}
