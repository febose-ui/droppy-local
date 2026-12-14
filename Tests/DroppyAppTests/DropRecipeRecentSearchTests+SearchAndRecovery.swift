import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Snapshot-only Find in Recent coverage: exact matching/grouping semantics,
/// identity-gated actions, large-archive filtering cost, clear/relaunch behavior,
/// and offscreen quick-runner/Settings captures. Filtering itself must never touch disks.
@MainActor
extension DropRecipeRecentSearchTests {
    func testSnapshotSearchGroupsDuplicateUnicodeNamesNarrowsOutcomesAndNeverTouchesFilesystem() throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock(); private var value = 0
            func inc() { lock.lock(); value += 1; lock.unlock() }
            func snapshot() -> Int { lock.lock(); defer { lock.unlock() }; return value }
        }
        let probe = Counter()
        DropRecipeFS.setAccessProbe { _ in probe.inc() }
        defer { DropRecipeFS.setAccessProbe(nil) }

        let recipe = makeRecipe()
        let outA = URL(fileURLWithPath: "/tmp/search-a/café-são-web.jpg")
        let outB = URL(fileURLWithPath: "/tmp/search-b/café-são-web.jpg")
        let successA = report("Café São.png", output: outA, status: .succeeded(outputURL: outA, width: 100, height: 80))
        let successB = report("Café São.png", output: outB, status: .succeeded(outputURL: outB, width: 90, height: 90))
        let failed = report("Café São.png", status: .failed(reason: "write failed"))
        let unconfirmed = report("Café São.png", status: .unconfirmed)
        let pending = report("Café São.png", status: .notAttempted)
        let skipped = report("Café São.png", status: .skipped(reason: "unsupported"))
        let cancelled = report("Café São.png", status: .cancelled)
        let batchA = batch(recipe: recipe, reports: [successA, failed, skipped], inputCount: 6)
        let batchB = batch(recipe: recipe, reports: [successB, unconfirmed, pending, cancelled], completion: .interrupted)

        var results = DropRecipeRecentSearch.search(batches: [batchA, batchB], query: "cafe sao")
        XCTAssertEqual(results.groups.count, 2)
        XCTAssertEqual(results.totalMatchCount, 7)
        XCTAssertEqual(results.groups.map(\.batch.id), [batchA.id, batchB.id])
        XCTAssertTrue(results.hasLegacyOmissionsInMatches, "inputCount 6 with 3 retained rows is an exact omitted-scope state")

        results = DropRecipeRecentSearch.search(batches: [batchA, batchB], query: "SÃO-WEB", filter: .completed)
        XCTAssertEqual(results.totalMatchCount, 2)
        XCTAssertEqual(results.groups.flatMap(\.matches).map(\.report.id), [successA.id, successB.id])
        XCTAssertTrue(results.groups.flatMap(\.matches).allSatisfy(\.matchedOutput))
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: [batchA, batchB], query: "café", filter: .failed).totalMatchCount, 1)
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: [batchA, batchB], query: "café", filter: .unconfirmed).totalMatchCount, 1)
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: [batchA, batchB], query: "café", filter: .pending).totalMatchCount, 1)
        XCTAssertEqual(probe.snapshot(), 0, "pure filtering must not perform any filesystem checks")
    }

    func testLiteralSearchMatchesFoldedUnicodeAndCountsHiddenOutputOnlyMatches() {
        let names = ["Café 東京.png", "Cafe\u{301} 東京.png", "☀️.png", "🧑🏽‍💻.png", "Résumé.png"]
        let rows = names.map { name in
            report(name, status: .succeeded(outputURL: URL(fileURLWithPath: "/out/東京.jpg"), width: 1, height: 1))
        }
        let snapshot = DropRecipeRecentSearchSnapshot(batches: [batch(recipe: makeRecipe(), reports: rows)])
        for query in ["cafe", "É", "東京", "京", "🧑🏽‍💻", "☀️", "png", "unmatched long filename"] {
            let folded = DropRecipeRecentSearch.normalize(query)
            let outputMatches = DropRecipeRecentSearch.normalize("東京.jpg").range(of: folded, options: .literal) != nil
            let expected = names.filter {
                outputMatches || DropRecipeRecentSearch.normalize($0).range(of: folded, options: .literal) != nil
            }
            let result = snapshot.search(query: query, maximumDisplayedMatches: 1)
            XCTAssertEqual(result.totalMatchCount, expected.count, query)
            XCTAssertEqual(result.groups.first?.matches.first?.report.sourceName, expected.first, query)
            if !expected.isEmpty {
                XCTAssertEqual(result.groups.first?.matches.first?.matchedOutput, outputMatches, query)
            }
        }
    }

    func testBroadSearchIsBoundedWithExactOmittedCountAndLargeFixtureStaysFast() throws {
        let recipe = makeRecipe()
        let many = (0..<300).map {
            report(String(format: "same-%03d.png", $0), status: .failed(reason: "x"))
        }
        let crowded = batch(recipe: recipe, reports: many)
        let bounded = DropRecipeRecentSearch.search(batches: [crowded], query: "same", maximumDisplayedMatches: 7)
        XCTAssertEqual(bounded.totalMatchCount, 300)
        XCTAssertEqual(bounded.shownMatchCount, 7)
        XCTAssertEqual(bounded.omittedMatchCount, 293)
        XCTAssertEqual(bounded.groups.flatMap(\.matches).count, 7)

        var largeBatches: [DropRecipeBatchRecord] = []
        largeBatches.reserveCapacity(16)
        for batchIndex in 0..<16 {
            let rows = (0..<475).map { row in
                report(String(format: "batch%02d-file-%03d.png", batchIndex, row), status: .succeeded(
                    outputURL: URL(fileURLWithPath: String(format: "/out/batch%02d-file-%03d-web.jpg", batchIndex, row)), width: 10, height: 10))
            }
            largeBatches.append(batch(recipe: recipe, reports: rows))
        }
        XCTAssertEqual(largeBatches.reduce(0) { $0 + $1.reports.count }, 7600)
        let buildStarted = ContinuousClock.now
        let snapshot = DropRecipeRecentSearchSnapshot(batches: largeBatches)
        let buildMs = Duration.continuousGetTimeOffset(to: buildStarted).milliseconds
        var narrow: DropRecipeRecentSearchResults!
        let narrowMs = PerfBudget.measureMinThreadCPUMs(5) {
            narrow = snapshot.search(query: "batch07-file-123")
        }
        var broad: DropRecipeRecentSearchResults!
        let broadMs = PerfBudget.measureMinThreadCPUMs(5) {
            broad = snapshot.search(query: "file")
        }
        XCTAssertEqual(narrow.totalMatchCount, 1)
        XCTAssertEqual(broad.totalMatchCount, 7600)
        XCTAssertEqual(broad.shownMatchCount, DropRecipeRecentSearch.maximumDisplayedMatches)
        XCTAssertEqual(narrow.scannedRowCount, 7_600,
                       "the exact narrow count scans the immutable row projection once, with no filesystem work")
        XCTAssertEqual(broad.scannedRowCount, 7_600,
                       "the exact broad count scans the immutable row projection once, with no filesystem work")
        print(String(format: "DROP_RECIPES_SEARCH_SCALE reports=7600 index_ms=%.2f narrow_ms=%.2f broad_ms=%.2f shown=%d omitted=%d io=0",
                     buildMs, narrowMs, broadMs, broad.shownMatchCount, broad.omittedMatchCount))
    }

    func testRevealRevalidatesOneOutputAndRetryOrPendingPreviewsStayScopedAndExplicit() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("Src", isDirectory: true)
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let doneSource = src.appendingPathComponent("done.png")
        let failedA = src.appendingPathComponent("failed-a.png")
        let failedB = src.appendingPathComponent("failed-b.png")
        let pendingA = src.appendingPathComponent("pending-a.png")
        let pendingB = src.appendingPathComponent("pending-b.png")
        let unconfirmed = src.appendingPathComponent("unconfirmed.png")
        for file in [doneSource, failedA, failedB, pendingA, pendingB, unconfirmed] {
            try writeImage(to: file, width: 80, height: 80, color: .systemBlue)
        }
        let output = dest.appendingPathComponent("done-web.jpg")
        try writeImage(to: output, width: 40, height: 40, color: .systemGreen)
        let recipe = makeRecipe(destination: dest)
        let destIdentity = FileIdentity.current(for: dest)
        let success = report("done.png", source: doneSource, output: output,
                             status: .succeeded(outputURL: output, width: 40, height: 40))
        let failA = report("failed-a.png", source: failedA, status: .failed(reason: "x"))
        let failB = report("failed-b.png", source: failedB, status: .failed(reason: "x"))
        let completedBatch = batch(recipe: recipe, reports: [success, failA, failB], destinationIdentity: destIdentity)
        let pendA = report("pending-a.png", source: pendingA, status: .notAttempted)
        let pendB = report("pending-b.png", source: pendingB, status: .notAttempted)
        let unconfirmedReport = report("unconfirmed.png", source: unconfirmed, status: .unconfirmed)
        let interruptedBatch = batch(recipe: recipe, reports: [pendA, pendB, unconfirmedReport], completion: .interrupted,
                                     destinationIdentity: destIdentity)

        var revealed: [[URL]] = []
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent.json")),
                                        revealOutputs: { revealed.append($0) })
        await session.ensureDraftLoaded()
        let first = session.revealOutput(in: completedBatch, reportID: success.id)
        XCTAssertEqual(first, .verified(output.standardizedFileURL))
        XCTAssertEqual(revealed, [[output.standardizedFileURL]])
        try FileManager.default.removeItem(at: output)
        try writeImage(to: output, width: 41, height: 41, color: .systemRed)
        let replaced = session.revealOutput(in: completedBatch, reportID: success.id)
        XCTAssertEqual(replaced, .replaced)
        XCTAssertEqual(revealed.count, 1, "a same-path replacement is never revealed")
        XCTAssertNotNil(session.actionNotice)

        let retry = session.prepareRetryFailed(for: completedBatch, reportID: failA.id)
        guard case .staged(_, let retryInspection) = retry else { return XCTFail("retry did not stage") }
        XCTAssertEqual(retryInspection.eligibleInputs.map(\.url), [failedA.standardizedFileURL])
        XCTAssertEqual(session.stagedBatch?.inputs.map(\.url), [failedA.standardizedFileURL])
        XCTAssertEqual(session.startedJobCount, 0)
        session.clearBatch()

        let remaining = session.prepareRunRemaining(for: interruptedBatch, reportID: pendA.id)
        guard case .staged(_, let remainderInspection) = remaining else { return XCTFail("remainder did not stage") }
        XCTAssertEqual(remainderInspection.eligibleInputs.map(\.url), [pendingA.standardizedFileURL])
        XCTAssertEqual(remainderInspection.unconfirmedNames, [])
        XCTAssertEqual(session.stagedBatch?.inputs.map(\.url), [pendingA.standardizedFileURL])
        XCTAssertEqual(session.startedJobCount, 0)
        if case .runRemaining(let context)? = session.stagedBatch?.origin {
            XCTAssertEqual(context.unconfirmedNames, [])
        } else { XCTFail("pending result did not produce a remainder preview") }
    }

    func testUnresolvedApprovedTransferBlocksSearchRecoveryPreviewsFailClosed() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("Src", isDirectory: true)
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let failedFile = src.appendingPathComponent("café-failed.png")
        let transferFile = src.appendingPathComponent("café-approved.png")
        try writeImage(to: failedFile, width: 80, height: 80, color: .systemBlue)
        try writeImage(to: transferFile, width: 80, height: 80, color: .systemOrange)
        let recipe = makeRecipe(destination: dest)
        let destinationIdentity = try XCTUnwrap(FileIdentity.current(for: dest))
        let inputs = DropRecipeInput.stage([transferFile])
        let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
                                                       destinationIdentity: destinationIdentity,
                                                       inputs: inputs, limit: 1)
        let historyFile = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        try encoder.encode(transfer).write(to: historyFile.deletingLastPathComponent()
            .appendingPathComponent("approved-transfer.v1.json"), options: .atomic)

        let history = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults), historyStore: history)
        await session.ensureDraftLoaded()
        XCTAssertTrue(session.hasUnresolvedTransfer)
        let failed = report("café-failed.png", source: failedFile, status: .failed(reason: "x"))
        let record = batch(recipe: recipe, reports: [failed], destinationIdentity: destinationIdentity)
        XCTAssertEqual(session.prepareRetryFailed(for: record, reportID: failed.id), .busy)
        XCTAssertNil(session.stagedBatch, "an unrecovered approved transfer must never race a search retry preview")
    }

    func testClearAndRelaunchCannotResurrectSearchResults() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("recent-batches.v1.json")
        let recipe = makeRecipe()
        let record = batch(recipe: recipe, reports: [report("café.png", status: .failed(reason: "x"))], inputCount: 3)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: [record])).write(to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: history.batches, query: "café").totalMatchCount, 1)
        await history.clearAll()
        XCTAssertNil(history.editError)
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: history.batches, query: "café").totalMatchCount, 0)
        let reopened = DropRecipeHistoryStore(fileURL: archive)
        await reopened.ensureLoaded()
        XCTAssertTrue(reopened.batches.isEmpty)
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: reopened.batches, query: "café").totalMatchCount, 0)

        // Even if an older suspended archive read completes after Clear, its stale
        // revision is ignored and cannot resurrect rows in a subsequently derived search.
        let stale = DropRecipeHistoryStorage.Snapshot(revision: 1, batches: [record], warningKey: nil)
        let empty = DropRecipeHistoryStorage.Snapshot(revision: 2, batches: [], warningKey: nil)
        reopened.apply(stale)
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: reopened.batches, query: "café").totalMatchCount, 1)
        reopened.apply(empty)
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: reopened.batches, query: "café").totalMatchCount, 0)
        reopened.apply(stale)
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: reopened.batches, query: "café").totalMatchCount, 0)
    }
}
