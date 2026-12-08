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
final class DropRecipeRecentSearchTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        DropRecipeFS.setAccessProbe(nil)
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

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
        let started = ContinuousClock.now
        let narrow = snapshot.search(query: "batch07-file-123")
        let narrowMs = Duration.continuousGetTimeOffset(to: started).milliseconds
        let broadStarted = ContinuousClock.now
        let broad = snapshot.search(query: "file")
        let broadMs = Duration.continuousGetTimeOffset(to: broadStarted).milliseconds
        XCTAssertEqual(narrow.totalMatchCount, 1)
        XCTAssertEqual(broad.totalMatchCount, 7600)
        XCTAssertEqual(broad.shownMatchCount, DropRecipeRecentSearch.maximumDisplayedMatches)
        XCTAssertLessThan(narrowMs, 50)
        XCTAssertLessThan(broadMs, 50)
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

    func testVerifiedOutputsAddAcrossBatchesWithExactCountsOrderAndPinnedDuplicate() async throws {
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        let outB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outB, withIntermediateDirectories: true)
        let sharedA = outA.appendingPathComponent("shared-web.png")
        let sharedB = outB.appendingPathComponent("shared-web.png")
        let pinnedOutput = outA.appendingPathComponent("pinned-web.png")
        let substituted = outA.appendingPathComponent("substituted-web.png")
        let missing = outB.appendingPathComponent("missing-web.png")
        try writeImage(to: sharedA, width: 32, height: 32, color: .systemBlue)
        try writeImage(to: sharedB, width: 32, height: 32, color: .systemGreen)
        try writeImage(to: pinnedOutput, width: 32, height: 32, color: .systemOrange)
        try writeImage(to: substituted, width: 32, height: 32, color: .systemPurple)
        try writeImage(to: missing, width: 32, height: 32, color: .systemTeal)

        let recipe = makeRecipe(destination: outA)
        let sharedAReport = report("a.png", output: sharedA, status: .succeeded(outputURL: sharedA, width: 32, height: 32))
        let pinnedReport = report("pinned.png", output: pinnedOutput, status: .succeeded(outputURL: pinnedOutput, width: 32, height: 32))
        let substitutedReport = report("substituted.png", output: substituted, status: .succeeded(outputURL: substituted, width: 32, height: 32))
        let unconfirmedReport = report("unconfirmed.png", status: .unconfirmed)
        let batchA = batch(recipe: recipe, reports: [sharedAReport, pinnedReport, substitutedReport, unconfirmedReport])

        let sharedBReport = report("b.png", output: sharedB, status: .succeeded(outputURL: sharedB, width: 32, height: 32))
        let missingReport = report("missing.png", output: missing, status: .succeeded(outputURL: missing, width: 32, height: 32))
        let batchB = batch(recipe: recipe, reports: [sharedBReport, missingReport])

        // Only after their durable identities were captured: substitute one
        // path with a different inode and remove the other entirely.
        try FileManager.default.removeItem(at: substituted)
        try writeImage(to: substituted, width: 33, height: 33, color: .systemRed)
        try FileManager.default.removeItem(at: missing)

        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [batchA, batchB], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        stores[0].addIdentityTrackedDirectFiles([pinnedOutput])
        let pinnedItem = try XCTUnwrap(stores[0].items.first)
        stores[0].togglePin(id: pinnedItem.id)
        XCTAssertTrue(stores[0].items[0].pinned)

        func hash(_ url: URL) throws -> String {
            SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        let hashesBefore = try [sharedA, sharedB, pinnedOutput, substituted].map(hash)
        let selections = [sharedBReport, pinnedReport, sharedAReport, substitutedReport, missingReport, unconfirmedReport].map { report in
            let owner = batchA.reports.contains(report) ? batchA : batchB
            return DropRecipeRecentOutputSelection(batch: owner, report: report, archiveRevision: history.archiveRevision)
        }
        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )

        XCTAssertEqual(result.requestedCount, 6)
        XCTAssertEqual(result.addedCount, 2)
        XCTAssertEqual(result.alreadyPresentCount, 1)
        XCTAssertEqual(result.missingCount, 1)
        XCTAssertEqual(result.changedCount, 2)
        XCTAssertEqual(result.accountedCount, result.requestedCount)
        XCTAssertEqual(result.precheckVerifiedCount, 3)
        XCTAssertEqual(result.addedPaths, [sharedB.path, sharedA.path])
        XCTAssertEqual(stores[0].items.prefix(2).map(\.path), [sharedB.path, sharedA.path],
                       "new verified outputs preserve the intentional selection order")
        XCTAssertEqual(stores[0].items.filter { $0.path == pinnedOutput.path }.count, 1)
        XCTAssertEqual(stores[0].items.first { $0.path == pinnedOutput.path }?.pinned, true,
                       "the preexisting pinned duplicate is reused, not rewritten or unpinned")
        XCTAssertFalse(stores.flatMap(\.items).contains { $0.path == substituted.path })
        XCTAssertFalse(stores.flatMap(\.items).contains { $0.path == missing.path })
        XCTAssertEqual(stores.flatMap(\.items).count, 3)
        XCTAssertEqual(try [sharedA, sharedB, pinnedOutput, substituted].map(hash), hashesBefore,
                       "publication never writes or mutates the output files")
    }

    func testExplicitBasketDestinationPreservesSlotsExplainsDuplicatesRepeatsAndFailsInvalidatedChoice() async throws {
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        let outB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outB, withIntermediateDirectories: true)
        let sharedA = outA.appendingPathComponent("shared-web.png")
        let sharedB = outB.appendingPathComponent("shared-web.png")
        let pinnedOutput = outA.appendingPathComponent("pinned-web.png")
        let laterOutput = outB.appendingPathComponent("later-web.png")
        let unrelated = root.appendingPathComponent("elsewhere.png")
        for (url, color) in [(sharedA, NSColor.systemBlue), (sharedB, NSColor.systemGreen),
                             (pinnedOutput, NSColor.systemOrange), (laterOutput, NSColor.systemPurple),
                             (unrelated, NSColor.systemGray)] {
            try writeImage(to: url, width: 28, height: 28, color: color)
        }

        let recipe = makeRecipe(destination: outA)
        let sharedAReport = report("a.png", output: sharedA, status: .succeeded(outputURL: sharedA, width: 28, height: 28))
        let pinnedReport = report("pinned.png", output: pinnedOutput, status: .succeeded(outputURL: pinnedOutput, width: 28, height: 28))
        let batchA = batch(recipe: recipe, reports: [sharedAReport, pinnedReport])
        let sharedBReport = report("b.png", output: sharedB, status: .succeeded(outputURL: sharedB, width: 28, height: 28))
        let laterReport = report("later.png", output: laterOutput, status: .succeeded(outputURL: laterOutput, width: 28, height: 28))
        let batchB = batch(recipe: recipe, reports: [sharedBReport, laterReport])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [batchA, batchB], warningKey: nil))

        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        stores[0].addIdentityTrackedDirectFiles([pinnedOutput])
        let pinnedItem = try XCTUnwrap(stores[0].items.first)
        stores[0].togglePin(id: pinnedItem.id)
        stores[1].addIdentityTrackedDirectFiles([unrelated])
        let slotZeroBefore = stores[0].items
        let slotOneBefore = stores[1].items

        func hash(_ url: URL) throws -> String {
            SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        let hashesBefore = try [sharedA, sharedB, pinnedOutput, laterOutput, unrelated].map(hash)
        func token(_ batch: DropRecipeBatchRecord, _ report: DropRecipeItemReport) -> DropRecipeRecentOutputSelection {
            DropRecipeRecentOutputSelection(batch: batch, report: report, archiveRevision: history.archiveRevision)
        }
        let topology = BasketSlotTopology.current(defaults: defaults)
        XCTAssertEqual(topology.availableSlots, [0, 1, 2, 3])
        let destination = BasketVerifiedOutputDestination.slot(2, topology: topology)
        let selections = [
            token(batchB, sharedBReport), token(batchA, pinnedReport), token(batchA, sharedAReport)
        ]

        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, destination: destination,
            defaults: defaults, stores: stores
        )
        XCTAssertEqual(result.slot, 2)
        XCTAssertEqual(result.explicitDestinationSlot, 2)
        XCTAssertFalse(result.destinationRequiresReselection)
        XCTAssertEqual(result.addedCount, 2)
        XCTAssertEqual(result.alreadyPresentCount, 1)
        XCTAssertEqual(result.missingCount, 0)
        XCTAssertEqual(result.changedCount, 0)
        XCTAssertEqual(result.addedPaths, [sharedB.path, sharedA.path])
        XCTAssertEqual(result.duplicateLocations, [BasketVerifiedOutputDuplicateLocation(reportID: pinnedReport.id, slot: 0)])
        XCTAssertEqual(stores[2].items.map(\.path), [sharedB.path, sharedA.path],
                       "same-basename distinct verified outputs land in the explicitly chosen slot in selection order")
        XCTAssertEqual(stores[0].items, slotZeroBefore, "the pinned duplicate stays in its original slot and is never moved or rewritten")
        XCTAssertEqual(stores[1].items, slotOneBefore, "an unrelated populated slot is untouched")
        XCTAssertTrue(stores[0].items[0].pinned)

        let repeated = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, destination: destination,
            defaults: defaults, stores: stores
        )
        XCTAssertEqual(repeated.slot, 2)
        XCTAssertEqual(repeated.addedCount, 0)
        XCTAssertEqual(repeated.alreadyPresentCount, 3)
        XCTAssertEqual(Set(repeated.duplicateLocations.map(\.slot)), [0, 2])
        XCTAssertEqual(stores[2].items.map(\.path), [sharedB.path, sharedA.path])
        XCTAssertEqual(stores.flatMap(\.items).count, 4, "repeating the add cannot duplicate any output across slots")

        let invalidated = await BasketDelivery.addVerifiedOutputs(
            selections: [token(batchB, laterReport)], historyStore: history, destination: destination,
            defaults: defaults, stores: stores,
            beforePublication: { defaults.set(false, forKey: SettingsKey.basketMulti) }
        )
        XCTAssertTrue(invalidated.destinationRequiresReselection)
        XCTAssertEqual(invalidated.explicitDestinationSlot, 2)
        XCTAssertEqual(invalidated.slot, -1)
        XCTAssertEqual(invalidated.addedCount, 0)
        XCTAssertEqual(invalidated.changedCount, 1)
        XCTAssertEqual(invalidated.accountedCount, 1)
        XCTAssertFalse(stores.flatMap(\.items).contains { $0.path == laterOutput.path },
                       "a destination whose offered topology changed blocks publication rather than falling back")
        XCTAssertEqual(stores[0].items, slotZeroBefore)
        XCTAssertEqual(stores[1].items, slotOneBefore)
        XCTAssertEqual(stores[2].items.map(\.path), [sharedB.path, sharedA.path])
        XCTAssertEqual(try [sharedA, sharedB, pinnedOutput, laterOutput, unrelated].map(hash), hashesBefore)
    }

    func testBasketAddSelectionCannotSurviveClearAndMoveBeforePublicationFailsClosed() async throws {
        let root = try makeFolder()
        let output = root.appendingPathComponent("out-web.png")
        try writeImage(to: output, width: 24, height: 24, color: .systemBlue)
        let recipe = makeRecipe(destination: root)
        let success = report("out.png", output: output, status: .succeeded(outputURL: output, width: 24, height: 24))
        let record = batch(recipe: recipe, reports: [success])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [record], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let selection = DropRecipeRecentOutputSelection(batch: record, report: success, archiveRevision: history.archiveRevision)

        history.apply(.init(revision: 2, batches: [], warningKey: nil))
        let stale = await BasketDelivery.addVerifiedOutputs(
            selections: [selection], historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(stale.addedCount, 0)
        XCTAssertEqual(stale.changedCount, 1)
        XCTAssertTrue(stores.flatMap(\.items).isEmpty, "a selection whose archive generation was cleared adds nothing")

        // Restore the exact row, precheck the live file, then move it in the
        // tiny window before the actual Basket boundary. Publication must use
        // the final verification: the old path is missing, not a moved guess.
        history.apply(.init(revision: 3, batches: [record], warningKey: nil))
        let moved = root.appendingPathComponent("moved-web.png")
        let movedResult = await BasketDelivery.addVerifiedOutputs(
            selections: [selection], historyStore: history, defaults: defaults, stores: stores,
            beforePublication: { try? FileManager.default.moveItem(at: output, to: moved) }
        )
        XCTAssertEqual(movedResult.addedCount, 0)
        XCTAssertEqual(movedResult.missingCount, 1)
        XCTAssertEqual(movedResult.changedCount, 0)
        XCTAssertTrue(stores.flatMap(\.items).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    func testBasketAddNeverPublishesOriginalsOrFailedPendingUnconfirmedRows() async throws {
        let root = try makeFolder()
        let original = root.appendingPathComponent("original.png")
        try writeImage(to: original, width: 24, height: 24, color: .systemBlue)
        let recipe = makeRecipe(destination: root)
        // Deliberately malformed success row: its claimed output is the input.
        // Even though identity verification of that file succeeds, publication
        // must refuse it because outputs and originals are different concepts.
        let originalCollision = report("original.png", source: original, output: original,
                                       status: .succeeded(outputURL: original, width: 24, height: 24))
        let failed = report("failed.png", status: .failed(reason: "write failed"))
        let pending = report("pending.png", status: .notAttempted)
        let unconfirmed = report("unconfirmed.png", status: .unconfirmed)
        let record = batch(recipe: recipe, reports: [originalCollision, failed, pending, unconfirmed])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [record], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let selections = [originalCollision, failed, pending, unconfirmed].map {
            DropRecipeRecentOutputSelection(batch: record, report: $0, archiveRevision: history.archiveRevision)
        }
        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(result.addedCount, 0)
        XCTAssertEqual(result.missingCount, 0)
        XCTAssertEqual(result.changedCount, 4)
        XCTAssertEqual(result.accountedCount, 4)
        XCTAssertTrue(stores.flatMap(\.items).isEmpty)
    }

    func testBasketAddRefusesSamePathBasketRowOccupiedByDifferentIdentity() async throws {
        let root = try makeFolder()
        let output = root.appendingPathComponent("out-web.png")
        try writeImage(to: output, width: 24, height: 24, color: .systemRed)
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        // The Basket row first records one occupant at this path. The verified
        // archive row below belongs to a different inode later restored there.
        stores[0].addIdentityTrackedDirectFiles([output])
        XCTAssertEqual(stores[0].items.count, 1)

        try FileManager.default.removeItem(at: output)
        try writeImage(to: output, width: 24, height: 24, color: .systemBlue)
        let recipe = makeRecipe(destination: root)
        let success = report("out.png", output: output, status: .succeeded(outputURL: output, width: 24, height: 24))
        let record = batch(recipe: recipe, reports: [success])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [record], warningKey: nil))
        let result = await BasketDelivery.addVerifiedOutputs(
            selections: [DropRecipeRecentOutputSelection(batch: record, report: success, archiveRevision: history.archiveRevision)],
            historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(result.addedCount, 0)
        XCTAssertEqual(result.alreadyPresentCount, 0)
        XCTAssertEqual(result.changedCount, 1)
        XCTAssertEqual(stores[0].items.count, 1, "the conflicting Basket row is preserved; the correct output is not silently merged into it")
        XCTAssertEqual(stores[0].items[0].path, output.path)
    }

    func testConcurrentBasketAddsFromTwoSurfacesDedupeAtPublicationBoundary() async throws {
        let root = try makeFolder()
        let shared = root.appendingPathComponent("shared-web.png")
        let onlyA = root.appendingPathComponent("only-a-web.png")
        let onlyB = root.appendingPathComponent("only-b-web.png")
        for (url, color) in [(shared, NSColor.systemBlue), (onlyA, NSColor.systemGreen), (onlyB, NSColor.systemOrange)] {
            try writeImage(to: url, width: 24, height: 24, color: color)
        }
        let recipe = makeRecipe(destination: root)
        let sharedReport = report("shared.png", output: shared, status: .succeeded(outputURL: shared, width: 24, height: 24))
        let aReport = report("a.png", output: onlyA, status: .succeeded(outputURL: onlyA, width: 24, height: 24))
        let bReport = report("b.png", output: onlyB, status: .succeeded(outputURL: onlyB, width: 24, height: 24))
        let record = batch(recipe: recipe, reports: [sharedReport, aReport, bReport])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [record], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let archiveRevision = history.archiveRevision
        @Sendable func token(_ report: DropRecipeItemReport) -> DropRecipeRecentOutputSelection {
            DropRecipeRecentOutputSelection(batch: record, report: report, archiveRevision: archiveRevision)
        }

        let topology = BasketSlotTopology.current(defaults: defaults)
        async let delayed = BasketDelivery.addVerifiedOutputs(
            selections: [token(sharedReport), token(aReport)], historyStore: history,
            destination: .slot(1, topology: topology),
            defaults: defaults, stores: stores, precheckDelayNanoseconds: 50_000_000
        )
        async let immediate = BasketDelivery.addVerifiedOutputs(
            selections: [token(sharedReport), token(bReport)], historyStore: history,
            destination: .slot(2, topology: topology),
            defaults: defaults, stores: stores
        )
        let first = await delayed
        let second = await immediate

        XCTAssertEqual(first.addedCount + second.addedCount, 3)
        XCTAssertEqual(first.alreadyPresentCount + second.alreadyPresentCount, 1)
        XCTAssertEqual(first.slot, 1)
        XCTAssertEqual(second.slot, 2)
        XCTAssertEqual(first.missingCount + second.missingCount, 0)
        XCTAssertEqual(first.changedCount + second.changedCount, 0)
        XCTAssertEqual(Set(stores.flatMap(\.items).map(\.path)), Set([shared.path, onlyA.path, onlyB.path]),
                       "two surfaces publish the union exactly once, regardless of which reaches the boundary first")
        XCTAssertEqual(stores.flatMap(\.items).count, 3)
        XCTAssertEqual(stores[1].items.map(\.path), [onlyA.path])
        XCTAssertEqual(stores[2].items.map(\.path), [shared.path, onlyB.path],
                       "the delayed operation does not move the shared file already published in the other explicit slot")
    }

    func testSeparateProcessBasketAddPersistsDedupesAndRevalidatesAcrossRelaunch() throws {
        let executable = try builtExecutable()
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        let outB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outB, withIntermediateDirectories: true)
        let sharedA = outA.appendingPathComponent("shared-web.png")
        let sharedB = outB.appendingPathComponent("shared-web.png")
        let pinnedOutput = outA.appendingPathComponent("pinned-web.png")
        let substituted = outA.appendingPathComponent("substituted-web.png")
        let missing = outB.appendingPathComponent("missing-web.png")
        let lateOutput = outB.appendingPathComponent("late-web.png")
        let unrelated = root.appendingPathComponent("elsewhere.png")
        try writeImage(to: sharedA, width: 32, height: 32, color: .systemBlue)
        try writeImage(to: sharedB, width: 32, height: 32, color: .systemGreen)
        try writeImage(to: pinnedOutput, width: 32, height: 32, color: .systemOrange)
        try writeImage(to: substituted, width: 32, height: 32, color: .systemPurple)
        try writeImage(to: missing, width: 32, height: 32, color: .systemTeal)
        try writeImage(to: lateOutput, width: 32, height: 32, color: .systemBrown)
        try writeImage(to: unrelated, width: 32, height: 32, color: .systemGray)

        let recipe = makeRecipe(destination: outA)
        let destinationIdentity = try XCTUnwrap(FileIdentity.current(for: outA))
        let sharedAReport = report("shared-a.png", output: sharedA, status: .succeeded(outputURL: sharedA, width: 32, height: 32))
        let pinnedReport = report("pinned.png", output: pinnedOutput, status: .succeeded(outputURL: pinnedOutput, width: 32, height: 32))
        let substitutedReport = report("substituted.png", output: substituted, status: .succeeded(outputURL: substituted, width: 32, height: 32))
        let unconfirmedReport = report("unconfirmed.png", status: .unconfirmed)
        let batchA = batch(recipe: recipe, reports: [sharedAReport, pinnedReport, substitutedReport, unconfirmedReport],
                           destinationIdentity: destinationIdentity)
        let sharedBReport = report("shared-b.png", output: sharedB, status: .succeeded(outputURL: sharedB, width: 32, height: 32))
        let missingReport = report("missing.png", output: missing, status: .succeeded(outputURL: missing, width: 32, height: 32))
        let lateReport = report("late.png", output: lateOutput, status: .succeeded(outputURL: lateOutput, width: 32, height: 32))
        let batchB = batch(recipe: recipe, reports: [sharedBReport, missingReport, lateReport], destinationIdentity: destinationIdentity)
        try FileManager.default.removeItem(at: substituted)
        try writeImage(to: substituted, width: 33, height: 33, color: .systemRed)
        try FileManager.default.removeItem(at: missing)

        let historyFile = root.appendingPathComponent("ApplicationSupport", isDirectory: true)
            .appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: [batchA, batchB]))
            .write(to: historyFile, options: .atomic)

        func hash(_ url: URL) throws -> String {
            SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        let hashesBefore = try [sharedA, sharedB, pinnedOutput, substituted, lateOutput, unrelated].map(hash)
        let args = ["--drop-recipe-verify", "basket-add-smoke", root.path]
        XCTAssertEqual(try runSubprocess(executable: executable, args: args), 0)
        let first = try readJSONDict(root.appendingPathComponent("basket-add-smoke.json"))
        XCTAssertNotEqual(first["pid"] as? Int, Int(ProcessInfo.processInfo.processIdentifier))
        XCTAssertEqual(first["active"] as? Bool, false)
        XCTAssertEqual(first["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(first["historyLoadedOnMenuOpen"] as? Bool, false)
        XCTAssertEqual(first["searchTypeFSChecks"] as? Int, 0)
        XCTAssertEqual(first["searchMatches"] as? Int, 2)
        XCTAssertEqual(first["preexistingCount"] as? Int, 2)
        XCTAssertEqual(first["requested"] as? Int, 6)
        XCTAssertEqual(first["added"] as? Int, 2)
        XCTAssertEqual(first["alreadyPresent"] as? Int, 1)
        XCTAssertEqual(first["missing"] as? Int, 1)
        XCTAssertEqual(first["changed"] as? Int, 2)
        XCTAssertEqual(first["accounted"] as? Int, 6)
        XCTAssertEqual(first["precheckVerified"] as? Int, 3)
        XCTAssertEqual(first["slot"] as? Int, 2)
        XCTAssertEqual(first["explicitSlot"] as? Int, 2)
        XCTAssertEqual(first["requiresReselection"] as? Bool, false)
        XCTAssertEqual(first["duplicateSlots"] as? [Int], [0])
        XCTAssertEqual(first["addedPaths"] as? [String], [sharedB.path, sharedA.path])
        XCTAssertEqual(first["persistedCount"] as? Int, 4)
        XCTAssertEqual(first["slot0Paths"] as? [String], [pinnedOutput.path])
        XCTAssertEqual(first["slot1Paths"] as? [String], [unrelated.path])
        XCTAssertEqual(first["slot2Paths"] as? [String], [sharedB.path, sharedA.path])
        XCTAssertEqual(first["slot3Paths"] as? [String], [])
        XCTAssertEqual(first["uniquePersistedPathCount"] as? Int, 4)
        XCTAssertEqual(first["pinnedRowCount"] as? Int, 1)
        XCTAssertEqual(first["pinnedPreserved"] as? Bool, true)
        XCTAssertEqual(first["directReferences"] as? Bool, true)
        XCTAssertEqual(first["startedJobs"] as? Int, 0)

        // A second prohibited process reads the same isolated preferences and
        // versioned archive. Nothing may be duplicated or rewritten.
        XCTAssertEqual(try runSubprocess(executable: executable, args: args), 0)
        let second = try readJSONDict(root.appendingPathComponent("basket-add-smoke.json"))
        XCTAssertNotEqual(second["pid"] as? Int, first["pid"] as? Int)
        XCTAssertEqual(second["active"] as? Bool, false)
        XCTAssertEqual(second["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(second["searchTypeFSChecks"] as? Int, 0)
        XCTAssertEqual(second["preexistingCount"] as? Int, 4)
        XCTAssertEqual(second["added"] as? Int, 0)
        XCTAssertEqual(second["alreadyPresent"] as? Int, 3)
        XCTAssertEqual(second["missing"] as? Int, 1)
        XCTAssertEqual(second["changed"] as? Int, 2)
        XCTAssertEqual(second["slot0Paths"] as? [String], [pinnedOutput.path])
        XCTAssertEqual(second["slot1Paths"] as? [String], [unrelated.path])
        XCTAssertEqual(second["slot2Paths"] as? [String], [sharedB.path, sharedA.path])
        XCTAssertEqual(second["uniquePersistedPathCount"] as? Int, 4)
        XCTAssertEqual(second["pinnedPreserved"] as? Bool, true)
        XCTAssertEqual(second["startedJobs"] as? Int, 0)

        // A third prohibited process keeps the same explicit slot token, then
        // disables Multi-Basket in the publication gap. The fresh late output
        // must be refused for reselection rather than redirected to slot 0.
        XCTAssertEqual(try runSubprocess(executable: executable, args: args), 0)
        let third = try readJSONDict(root.appendingPathComponent("basket-add-smoke.json"))
        XCTAssertNotEqual(third["pid"] as? Int, second["pid"] as? Int)
        XCTAssertEqual(third["active"] as? Bool, false)
        XCTAssertEqual(third["requested"] as? Int, 7)
        XCTAssertEqual(third["added"] as? Int, 0)
        XCTAssertEqual(third["alreadyPresent"] as? Int, 3)
        XCTAssertEqual(third["missing"] as? Int, 1)
        XCTAssertEqual(third["changed"] as? Int, 3)
        XCTAssertEqual(third["accounted"] as? Int, 7)
        XCTAssertEqual(third["slot"] as? Int, -1)
        XCTAssertEqual(third["explicitSlot"] as? Int, 2)
        XCTAssertEqual(third["requiresReselection"] as? Bool, true)
        XCTAssertEqual(third["slot0Paths"] as? [String], [pinnedOutput.path])
        XCTAssertEqual(third["slot1Paths"] as? [String], [unrelated.path])
        XCTAssertEqual(third["slot2Paths"] as? [String], [sharedB.path, sharedA.path])
        XCTAssertEqual(third["persistedCount"] as? Int, 4)
        XCTAssertEqual(third["uniquePersistedPathCount"] as? Int, 4)
        XCTAssertEqual(third["startedJobs"] as? Int, 0)
        XCTAssertEqual(try [sharedA, sharedB, pinnedOutput, substituted, lateOutput, unrelated].map(hash), hashesBefore)
    }

    func testOffscreenQuickRunnerAndSettingsSearchCapturesInEnglishAndPortuguese() async throws {
        let root = try makeFolder()
        let outDirA = root.appendingPathComponent("OutA", isDirectory: true)
        let outDirB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outDirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDirB, withIntermediateDirectories: true)
        // Same basename in two batches, but two real distinct files/identities.
        let outA = outDirA.appendingPathComponent("café-shared-web.jpg")
        let outB = outDirB.appendingPathComponent("café-shared-web.jpg")
        try writeImage(to: outA, width: 40, height: 40, color: .systemGreen)
        try writeImage(to: outB, width: 40, height: 40, color: .systemBlue)

        let recipe = makeRecipe()
        let completedOutput = report("Café Shared.png", output: outA,
                                     status: .succeeded(outputURL: outA, width: 40, height: 40))
        let interruptedOutput = report("Café Shared.png", output: outB,
                                       status: .succeeded(outputURL: outB, width: 40, height: 40))
        let completed = batch(recipe: recipe, reports: [
            completedOutput,
            report("café-failed.png", status: .failed(reason: "write failed")),
            report("café-replaced.png", output: outA, status: .succeeded(outputURL: outA, width: 41, height: 41))
        ], inputCount: 5)
        let interrupted = batch(recipe: recipe, reports: [
            interruptedOutput,
            report("café-unconfirmed.png", status: .unconfirmed),
            report("café-pending.png", status: .notAttempted)
        ], completion: .interrupted)
        let historyFile = root.appendingPathComponent("recent-batches.v1.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: [completed, interrupted]))
            .write(to: historyFile, options: .atomic)

        let defaults = TestDefaults.make().defaults
        let recipeStore = DropRecipeStore(defaults: defaults)
        let history = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: recipeStore, historyStore: history, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await history.ensureLoaded()
        XCTAssertEqual(DropRecipeRecentSearch.search(batches: history.batches, query: "café").totalMatchCount, 6)
        let selected = [
            DropRecipeRecentOutputSelection(batch: completed, report: completedOutput, archiveRevision: history.archiveRevision),
            DropRecipeRecentOutputSelection(batch: interrupted, report: interruptedOutput, archiveRevision: history.archiveRevision)
        ]
        let feedback = BasketVerifiedOutputAdditionReport(
            requestedCount: 2, addedCount: 2, alreadyPresentCount: 0, missingCount: 0, changedCount: 0,
            archiveRevision: history.archiveRevision, precheckVerifiedCount: 2, writeInProgress: false,
            slot: 0, addedPaths: [outA.path, outB.path]
        )

        func makeQuick() -> DropRecipesQuickView {
            DropRecipesQuickView(
                store: recipeStore, session: session, historyStore: history,
                initialTab: .recent, initialSearchOpen: true, initialSearchQuery: "café",
                initialSelectedOutputs: selected, initialBasketFeedback: feedback, onOpenSettings: {}
            )
        }
        func makeSettings() -> ConverterPane {
            ConverterPane(recipeStore: recipeStore, recipeSession: session,
                          initialSearchOpen: true, initialSearchQuery: "café",
                          initialSelectedOutputs: selected, initialBasketFeedback: feedback)
        }

        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SEARCH_SHOT_DIR"] {
            let dir = URL(fileURLWithPath: shotDir, isDirectory: true)
            L10n.applyOverride("en")
            let (quickWindowEN, quickHostEN) = hostOffscreen(makeQuick(), size: CGSize(width: 420, height: 520))
            let (settingsWindowEN, settingsHostEN) = hostOffscreen(makeSettings(), size: CGSize(width: 704, height: 760))
            try await settle(quickHostEN, in: quickWindowEN)
            try await settle(settingsHostEN, in: settingsWindowEN)
            try capture(hosting: quickHostEN, to: dir.appendingPathComponent("find-recent-quick-en.png"))
            try capture(hosting: settingsHostEN, to: dir.appendingPathComponent("find-recent-settings-en.png"))
            quickWindowEN.close()
            settingsWindowEN.close()

            // Recreate the panes for pt-PT. Production window roots re-render through
            // `L10n.revision`; a fresh offscreen host verifies the actual initial copy.
            L10n.applyOverride("pt-PT")
            let (quickWindowPT, quickHostPT) = hostOffscreen(makeQuick(), size: CGSize(width: 420, height: 520))
            let (settingsWindowPT, settingsHostPT) = hostOffscreen(makeSettings(), size: CGSize(width: 704, height: 760))
            try await settle(quickHostPT, in: quickWindowPT)
            try await settle(settingsHostPT, in: settingsWindowPT)
            try capture(hosting: quickHostPT, to: dir.appendingPathComponent("find-recent-quick-pt.png"))
            try capture(hosting: settingsHostPT, to: dir.appendingPathComponent("find-recent-settings-pt.png"))
            L10n.applyOverride(nil)
            for name in ["find-recent-quick-en.png", "find-recent-settings-en.png", "find-recent-quick-pt.png", "find-recent-settings-pt.png"] {
                let attributes = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)
                XCTAssertGreaterThan(attributes[.size] as? Int ?? 0, 10_000, "\(name) should be a real rendered surface")
            }
        }
    }


    func testExactRecentBasketReviewSelectsOnlyExactBatchWithoutCopyingOrFallback() async throws {
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        let outB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outB, withIntermediateDirectories: true)
        let sameA = outA.appendingPathComponent("shared-web.jpg")
        let sameB = outB.appendingPathComponent("shared-web.jpg")
        let foreignOut = root.appendingPathComponent("foreign-web.jpg")
        try writeImage(to: sameA, width: 30, height: 30, color: .systemBlue)
        try writeImage(to: sameB, width: 30, height: 30, color: .systemGreen)
        try writeImage(to: foreignOut, width: 30, height: 30, color: .systemOrange)
        let recipe = makeRecipe(destination: outA)
        let a = report("a.png", output: sameA, status: .succeeded(outputURL: sameA, width: 30, height: 30))
        let b = report("b.png", output: sameB, status: .succeeded(outputURL: sameB, width: 30, height: 30))
        let legacy = DropRecipeItemReport(id: UUID(), sourceURL: root.appendingPathComponent("legacy.png"),
                                          sourceName: "legacy.png", sourceIdentity: nil, outputIdentity: nil,
                                          status: .succeeded(outputURL: foreignOut, width: 30, height: 30))
        let failed = report("failed.png", status: .failed(reason: "write failed"))
        let target = batch(recipe: recipe, reports: [a, legacy, b, failed])
        let foreignReport = report("foreign.png", output: foreignOut, status: .succeeded(outputURL: foreignOut, width: 30, height: 30))
        let foreign = batch(recipe: recipe, reports: [foreignReport])
        let revision = 7

        let exact = DropRecipeRecentSearchView.basketReviewSelections(for: target.id, in: [target, foreign], archiveRevision: revision)
        XCTAssertEqual(exact.map(\.reportID), [a.id, b.id],
                       "same-basename unrelated outputs remain distinct and in exact batch row order")
        XCTAssertEqual(exact.map(\.batchID), [target.id, target.id])
        XCTAssertFalse(exact.contains { $0.reportID == legacy.id }, "legacy rows without durable output identity are not offered")
        XCTAssertFalse(exact.contains { $0.reportID == failed.id })
        XCTAssertEqual(DropRecipeRecentOutputSelection.resolve(exact[0], in: [target, foreign])?.report.outputIdentity,
                       FileIdentity.current(for: sameA))
        XCTAssertEqual(DropRecipeRecentOutputSelection.resolve(exact[1], in: [target, foreign])?.report.outputIdentity,
                       FileIdentity.current(for: sameB))
        XCTAssertTrue(DropRecipeRecentSearchView.basketReviewSelections(for: foreign.id, in: [target], archiveRevision: revision).isEmpty,
                      "a batch outside the selected scope produces no fallback row")
        XCTAssertTrue(DropRecipeRecentSearchView.basketReviewSelections(for: UUID(), in: [target, foreign], archiveRevision: revision).isEmpty,
                      "an absent batch never resolves to a different row")
        XCTAssertEqual((0..<BasketSlots.maximum).flatMap { BasketDelivery.persistedItems(slot: $0, in: TestDefaults.make().defaults) }.count, 0,
                       "constructing review tokens copies nothing into Basket")
    }

    func testExactRecentBasketReviewCapturesEnglishAndPortugueseOffscreen() async throws {
        guard let shotDir = ProcessInfo.processInfo.environment["DROPPY_BASKET_REVIEW_SHOT_DIR"] else {
            throw XCTSkip("set DROPPY_BASKET_REVIEW_SHOT_DIR for visual evidence")
        }
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        let outB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outB, withIntermediateDirectories: true)
        let sameA = outA.appendingPathComponent("shared-web.jpg")
        let sameB = outB.appendingPathComponent("shared-web.jpg")
        try writeImage(to: sameA, width: 32, height: 32, color: .systemBlue)
        try writeImage(to: sameB, width: 32, height: 32, color: .systemGreen)
        let recipe = makeRecipe(destination: outA)
        let a = report("a.png", output: sameA, status: .succeeded(outputURL: sameA, width: 32, height: 32))
        let b = report("b.png", output: sameB, status: .succeeded(outputURL: sameB, width: 32, height: 32))
        let record = batch(recipe: recipe, reports: [a, b])
        let historyFile = root.appendingPathComponent("recent-batches.v1.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: [record])).write(to: historyFile, options: .atomic)
        let defaults = TestDefaults.make().defaults
        let recipeStore = DropRecipeStore(defaults: defaults)
        let history = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: recipeStore, historyStore: history, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await history.ensureLoaded()

        let selections = DropRecipeRecentSearchView.basketReviewSelections(
            for: record.id, in: history.batches, archiveRevision: history.archiveRevision
        )
        XCTAssertEqual(selections.count, 2)
        // The card capture proves the entry point; the review capture is the
        // exact state that entry point stages. Constructing the state directly
        // avoids treating an offscreen SwiftUI lifecycle callback as physical
        // keyboard or click evidence.
        func makeCardView() -> DropRecipesQuickView {
            DropRecipesQuickView(store: recipeStore, session: session, historyStore: history,
                                 initialTab: .recent, initialExpandedBatchID: record.id,
                                 onOpenSettings: {})
        }
        func makeReviewView() -> DropRecipesQuickView {
            DropRecipesQuickView(store: recipeStore, session: session, historyStore: history,
                                 initialTab: .recent, initialSearchOpen: true,
                                 initialSelectedOutputs: selections,
                                 initialExpandedBatchID: record.id, onOpenSettings: {})
        }
        let dir = URL(fileURLWithPath: shotDir, isDirectory: true)
        L10n.applyOverride("en")
        let (cardWindowEN, cardHostEN) = hostOffscreen(makeCardView(), size: CGSize(width: 420, height: 520))
        try await settle(cardHostEN, in: cardWindowEN)
        try capture(hosting: cardHostEN, to: dir.appendingPathComponent("exact-recent-basket-action-en.png"))
        cardWindowEN.close()
        let (enWindow, enHost) = hostOffscreen(makeReviewView(), size: CGSize(width: 420, height: 520))
        try await settle(enHost, in: enWindow)
        try capture(hosting: enHost, to: dir.appendingPathComponent("exact-recent-basket-review-en.png"))
        enWindow.close()
        L10n.applyOverride("pt-PT")
        let (cardWindowPT, cardHostPT) = hostOffscreen(makeCardView(), size: CGSize(width: 420, height: 520))
        try await settle(cardHostPT, in: cardWindowPT)
        try capture(hosting: cardHostPT, to: dir.appendingPathComponent("exact-recent-basket-action-pt.png"))
        cardWindowPT.close()
        let (ptWindow, ptHost) = hostOffscreen(makeReviewView(), size: CGSize(width: 420, height: 520))
        try await settle(ptHost, in: ptWindow)
        try capture(hosting: ptHost, to: dir.appendingPathComponent("exact-recent-basket-review-pt.png"))
        ptWindow.close()
        L10n.applyOverride(nil)
        let enLabel = L10n.f("Select output %@ for Basket", "OutA/shared-web.jpg")
        XCTAssertFalse(enLabel.isEmpty)
        for name in ["exact-recent-basket-action-en.png", "exact-recent-basket-review-en.png", "exact-recent-basket-action-pt.png", "exact-recent-basket-review-pt.png"] {
            let attributes = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)
            XCTAssertGreaterThan(attributes[.size] as? Int ?? 0, 10_000, "\(name) should be a real rendered surface")
        }
    }

    func testSeparateProcessSearchSmokeRevalidatesAndDoesNotResurrectClearedResults() throws {
        let executable = try builtExecutable()
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let srcB = root.appendingPathComponent("SourceB", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let doneA = srcA.appendingPathComponent("café-shared.png")
        let duplicate = srcB.appendingPathComponent("café-shared.png")
        let failed = srcA.appendingPathComponent("café-failed.png")
        let pending = srcA.appendingPathComponent("café-pending.png")
        let unconfirmed = srcA.appendingPathComponent("café-unconfirmed.png")
        let replacedSource = srcA.appendingPathComponent("café-replaced.png")
        let transferSource = srcA.appendingPathComponent("café-transfer.png")
        for file in [doneA, duplicate, failed, pending, unconfirmed, replacedSource, transferSource] {
            try writeImage(to: file, width: 80, height: 80, color: .systemBlue)
        }
        let outputA = dest.appendingPathComponent("café-shared-web.jpg")
        let outputDuplicate = dest.appendingPathComponent("duplicate-web.jpg")
        let outputReplaced = dest.appendingPathComponent("café-replaced-web.jpg")
        for output in [outputA, outputDuplicate, outputReplaced] {
            try writeImage(to: output, width: 40, height: 40, color: .systemGreen)
        }
        let recipe = makeRecipe(destination: dest)
        let destinationIdentity = try XCTUnwrap(FileIdentity.current(for: dest))
        let successA = report("café-shared.png", source: doneA, output: outputA,
                              status: .succeeded(outputURL: outputA, width: 40, height: 40))
        let successDuplicate = report("café-shared.png", source: duplicate, output: outputDuplicate,
                                      status: .succeeded(outputURL: outputDuplicate, width: 40, height: 40))
        let replaced = report("café-replaced.png", source: replacedSource, output: outputReplaced,
                              status: .succeeded(outputURL: outputReplaced, width: 40, height: 40))
        try FileManager.default.removeItem(at: outputReplaced)
        try writeImage(to: outputReplaced, width: 41, height: 41, color: .systemRed)
        let completedRecord = batch(recipe: recipe, reports: [
            successA,
            report("café-failed.png", source: failed, status: .failed(reason: "write failed")),
            replaced
        ], inputCount: 5, destinationIdentity: destinationIdentity)
        let interruptedRecord = batch(recipe: recipe, reports: [
            successDuplicate,
            report("café-unconfirmed.png", source: unconfirmed, status: .unconfirmed),
            report("café-pending.png", source: pending, status: .notAttempted)
        ], completion: .interrupted, destinationIdentity: destinationIdentity)

        let historyFile = root.appendingPathComponent("ApplicationSupport", isDirectory: true)
            .appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: [completedRecord, interruptedRecord]))
            .write(to: historyFile, options: .atomic)
        let transfer = try DropRecipePartTransfer.make(
            batchID: UUID(), recipe: recipe, destinationIdentity: destinationIdentity,
            inputs: DropRecipeInput.stage([transferSource]), limit: 1
        )
        try JSONEncoder().encode(transfer).write(to: historyFile.deletingLastPathComponent()
            .appendingPathComponent("approved-transfer.v1.json"), options: .atomic)

        let status = try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "search-smoke", root.path])
        XCTAssertEqual(status, 0)
        let report = try readJSONDict(root.appendingPathComponent("search-smoke.json"))
        XCTAssertNotEqual(report["pid"] as? Int, Int(ProcessInfo.processInfo.processIdentifier))
        XCTAssertEqual(report["active"] as? Bool, false)
        XCTAssertEqual(report["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(report["historyLoadedOnMenuOpen"] as? Bool, false)
        XCTAssertEqual(report["filterFSChecks"] as? Int, 0)
        XCTAssertEqual(report["unicodeMatches"] as? Int, 6)
        XCTAssertEqual(report["unicodeGroups"] as? Int, 2)
        XCTAssertEqual(report["outputMatches"] as? Int, 1)
        XCTAssertEqual(report["failedMatches"] as? Int, 1)
        XCTAssertEqual(report["unconfirmedMatches"] as? Int, 1)
        XCTAssertEqual(report["pendingMatches"] as? Int, 1)
        XCTAssertEqual(report["legacyOmissions"] as? Bool, true)
        XCTAssertEqual(report["verifiedRevealCount"] as? Int, 1)
        XCTAssertEqual(report["replacedStatus"] as? String, "replaced")
        XCTAssertEqual((report["revealedBatches"] as? [[String]])?.count, 1)
        XCTAssertEqual(report["retryOutcome"] as? String, "busy")
        XCTAssertEqual(report["remainderOutcome"] as? String, "busy")
        XCTAssertEqual(report["startedJobs"] as? Int, 0)
        XCTAssertEqual(report["transferState"] as? String, "reviewable")
        XCTAssertEqual(report["postClearMatches"] as? Int, 0)
        XCTAssertEqual(report["transferSurvivedClear"] as? Bool, true)
        XCTAssertEqual(report["runnerHosted"] as? Bool, true)
    }

    // MARK: - Fixture helpers

    func testInPlaceOutputEditBetweenReviewAndApprovalIsNotCopied() async throws {
        // Ordinary-editor workflow: two same-named exports in different
        // folders, both reviewed, then one is rewritten IN PLACE (same
        // volume+file number — no replacement) before the deliberate approval.
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        let outB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outB, withIntermediateDirectories: true)
        let sharedA = outA.appendingPathComponent("shared-web.jpg")
        let sharedB = outB.appendingPathComponent("shared-web.jpg")
        try writeImage(to: sharedA, width: 30, height: 30, color: .systemBlue)
        try writeImage(to: sharedB, width: 30, height: 30, color: .systemGreen)
        let recipe = makeRecipe(destination: outA)
        let reportA = report("a.png", output: sharedA, status: .succeeded(outputURL: sharedA, width: 30, height: 30))
        let reportB = report("b.png", output: sharedB, status: .succeeded(outputURL: sharedB, width: 30, height: 30))
        let target = batch(recipe: recipe, reports: [reportA, reportB])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }

        // The exact-batch review path, as reached from Open in Recent → Review
        // outputs for Basket: signets represent what the user reviewed.
        let selections = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        XCTAssertEqual(selections.count, 2)
        XCTAssertNotNil(selections.first?.signet, "the review surface captures bounded content evidence")

        // Rewrite B in place: open+truncate keeps the same file number, so a
        // stable-identity-only check cannot tell the content changed.
        let identityBefore = FileIdentity.current(for: sharedB)
        let edited = try XCTUnwrap("edited-in-place-after-review".data(using: .utf8))
        let handle = try FileHandle(forWritingTo: sharedB)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: edited)
        try handle.close()
        XCTAssertEqual(FileIdentity.current(for: sharedB), identityBefore,
                       "the edit must not replace the filesystem object, or this test reproduces nothing")
        let contentB = try Data(contentsOf: sharedB)

        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )

        XCTAssertEqual(result.addedCount, 1, "only the untouched output may park")
        XCTAssertEqual(result.addedPaths, [sharedA.path])
        XCTAssertEqual(result.changedCount, 1, "the in-place edit must surface as changed, not copy")
        XCTAssertEqual(result.accountedCount, result.requestedCount)
        XCTAssertFalse(stores.flatMap(\.items).contains { $0.path == sharedB.path },
                       "altered content must never be authenticated by the approval")
        XCTAssertEqual(try Data(contentsOf: sharedB), contentB,
                       "publication must not mutate the edited file either")

        // Re-reviewing after the edit captures the new content honestly: the
        // user can then deliberately park the edited file in exactly one slot,
        // and a repeated approval does not duplicate it.
        let reviewAgain = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        let second = await BasketDelivery.addVerifiedOutputs(
            selections: reviewAgain, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(second.addedCount, 1)
        XCTAssertEqual(second.alreadyPresentCount, 1, "the unaffected file dedupes against the first approval")
        XCTAssertEqual(stores.flatMap(\.items).filter { $0.path == sharedB.path }.count, 1)
        let third = await BasketDelivery.addVerifiedOutputs(
            selections: reviewAgain, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(third.addedCount, 0, "a retried approval must not duplicate outputs")
        XCTAssertEqual(third.alreadyPresentCount, 2)
        XCTAssertEqual(stores.flatMap(\.items).count, 2)
    }

    func testNewlyReviewedRowWithFailedCaptureCannotFallBackToIdentityOnly() async throws {
        // A row reviewed on the real surface whose capture fails transiently
        // must never silently publish through the legacy identity-only path.
        // chmod 000 keeps the exact same filesystem object at the path, so
        // stable identity verification passes both before and after — only the
        // missing review evidence can refuse the copy.
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        let sharedA = outA.appendingPathComponent("shared-web.jpg")
        let sharedB = outA.appendingPathComponent("sibling-web.jpg")
        try writeImage(to: sharedA, width: 30, height: 30, color: .systemBlue)
        try writeImage(to: sharedB, width: 30, height: 30, color: .systemGreen)
        let recipe = makeRecipe(destination: outA)
        let reportA = report("a.png", output: sharedA, status: .succeeded(outputURL: sharedA, width: 30, height: 30))
        let reportB = report("b.png", output: sharedB, status: .succeeded(outputURL: sharedB, width: 30, height: 30))
        let target = batch(recipe: recipe, reports: [reportA, reportB])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }

        // Review-surface tokens for both rows. Capture runs while A is
        // transiently unreadable: same inode throughout, no replacement.
        let identityA = FileIdentity.current(for: sharedA)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sharedA.path)
        let tokens = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sharedA.path)
        XCTAssertEqual(FileIdentity.current(for: sharedA), identityA,
                       "the transient failure must not replace the filesystem object")
        XCTAssertNil(tokens[0].signet, "capture genuinely failed while unreadable")
        XCTAssertNotNil(tokens[1].signet, "the unaffected mixed row still captured")

        let result = await BasketDelivery.addVerifiedOutputs(
            selections: tokens, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(result.addedPaths, [sharedB.path],
                       "honest partial success: the signed row parks, the evidence-less row does not")
        XCTAssertFalse(stores.flatMap(\.items).contains { $0.path == sharedA.path },
                       "a newly reviewed row without evidence must never fall back to identity-only copying")
        XCTAssertEqual(result.changedCount, 1, "the evidence-less row is reported as needing a new review")
        XCTAssertEqual(result.accountedCount, result.requestedCount)

        // A fresh review re-captures honestly; the deliberate approval then
        // parks A exactly once and dedupes B — no double copy, no lost row.
        let reviewed = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        XCTAssertNotNil(reviewed[0].signet)
        let approved = await BasketDelivery.addVerifiedOutputs(
            selections: reviewed, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(approved.addedCount, 1)
        XCTAssertEqual(approved.addedPaths, [sharedA.path])
        XCTAssertEqual(approved.alreadyPresentCount, 1)
        XCTAssertEqual(stores.flatMap(\.items).count, 2)
    }

    func testRapidConsecutiveReviewsCancelAndReopenKeepEvidenceHonest() async throws {
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        let output = outA.appendingPathComponent("rapid-web.jpg")
        try writeImage(to: output, width: 30, height: 30, color: .systemBlue)
        let recipe = makeRecipe(destination: outA)
        let reportA = report("a.png", output: output, status: .succeeded(outputURL: output, width: 30, height: 30))
        let target = batch(recipe: recipe, reports: [reportA])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        func reviewTokens() -> [DropRecipeRecentOutputSelection] {
            DropRecipeRecentSearchView.basketReviewSelections(
                for: target.id, in: [target], archiveRevision: history.archiveRevision
            ).map { $0.withCapturedSignet() }
        }

        // Two rapid consecutive reviews: the first capture finishes, then the
        // file is edited in place and the second review supersedes the first
        // (the exact removeAll+append replacement the review surface performs).
        let firstRound = reviewTokens()
        XCTAssertNotNil(firstRound[0].signet)
        let handle = try FileHandle(forWritingTo: output)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("second-review-content".utf8))
        try handle.close()
        let secondRound = reviewTokens()

        // Stale first-round evidence must never authenticate the newer content…
        let staleAttempt = await BasketDelivery.addVerifiedOutputs(
            selections: firstRound, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(staleAttempt.addedCount, 0)
        XCTAssertEqual(staleAttempt.changedCount, 1)
        XCTAssertTrue(stores.flatMap(\.items).isEmpty)

        // …while the superseding review honestly parks what the user last saw.
        let freshApproval = await BasketDelivery.addVerifiedOutputs(
            selections: secondRound, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(freshApproval.addedCount, 1)
        XCTAssertEqual(stores.flatMap(\.items).filter { $0.path == output.path }.count, 1)

        // Cancel path: capture cancelled or never landed leaves rows marked but
        // unsigned. Even if an approval is somehow attempted, nothing copies.
        let cancelledReview = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.requiringEvidence() }
        XCTAssertNil(cancelledReview[0].signet)
        XCTAssertTrue(cancelledReview[0].evidenceRequired)
        let cancelledAttempt = await BasketDelivery.addVerifiedOutputs(
            selections: cancelledReview, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(cancelledAttempt.addedCount, 0, "cancelled capture must never produce a copy")
        XCTAssertEqual(cancelledAttempt.changedCount, 1)
        XCTAssertEqual(stores.flatMap(\.items).filter { $0.path == output.path }.count, 1,
                       "only the one deliberate approval is parked")

        // Clean reopen/approval: the review surface rebuilds tokens from the
        // current archive, captures, and a retried approval dedupes — no copy.
        let reopened = reviewTokens()
        let retry = await BasketDelivery.addVerifiedOutputs(
            selections: reopened, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(retry.addedCount, 0)
        XCTAssertEqual(retry.alreadyPresentCount, 1)
        XCTAssertEqual(stores.flatMap(\.items).count, 1)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeRecentSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func makeRecipe(destination: URL? = nil) -> DropRecipe {
        DropRecipe(name: "Search Fixture", maxEdge: 800, outputFormat: .jpeg, quality: 0.8, suffix: "-web",
                   destinationPath: (destination ?? URL(fileURLWithPath: "/tmp/search-fixture-dest", isDirectory: true)).path)
    }

    private func report(_ sourceName: String, source: URL? = nil, output: URL? = nil,
                        status: DropRecipeItemReport.Status) -> DropRecipeItemReport {
        let sourceURL = source ?? URL(fileURLWithPath: "/sources/\(sourceName)")
        return DropRecipeItemReport(id: UUID(), sourceURL: sourceURL, sourceName: sourceName,
                                    sourceIdentity: source.map { FileIdentity.current(for: $0) } ?? nil,
                                    outputIdentity: output.map { FileIdentity.current(for: $0) } ?? nil,
                                    status: status)
    }

    private func batch(recipe: DropRecipe, reports: [DropRecipeItemReport],
                       completion: DropRecipeBatchRecord.CompletionState = .completed,
                       inputCount: Int? = nil, destinationIdentity: String? = nil) -> DropRecipeBatchRecord {
        DropRecipeBatchRecord(id: UUID(), finishedAt: Date(timeIntervalSince1970: 1_760_000_000), recipe: recipe,
                              reports: reports, wasCancelled: completion == .cancelled, completionState: completion,
                              destinationIdentity: destinationIdentity ?? recipe.destinationURL.flatMap { FileIdentity.current(for: $0) },
                              inputCount: inputCount ?? reports.count)
    }

    private func hostOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    private func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(30))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func capture(hosting: NSView, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }

    private func builtExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("DroppyApp executable not built alongside test bundle at \(executable.path)")
        }
        return executable
    }

    private func runSubprocess(executable: URL, args: [String]) throws -> Int32 {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        let home = URL(fileURLWithPath: try XCTUnwrap(args.last)).appendingPathComponent("CFHome", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["CFFIXED_USER_HOME"] = home.path
        proc.environment = environment
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private func readJSONDict(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testParkedReviewedOutputEditedInPlaceIsInvisibleToExistingGuards() async throws {
        // Post-parking staleness reproduction: a reviewed output is approved
        // and parked, THEN rewritten in place. The parked row keeps the same
        // volume+file number, so every existing Basket guard still treats it
        // as the reviewed file — this test is expected to FAIL until parked
        // rows carry and consult bounded content evidence.
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        let sharedA = outA.appendingPathComponent("shared-web.jpg")
        let sharedB = outA.appendingPathComponent("sibling-web.jpg")
        try writeImage(to: sharedA, width: 30, height: 30, color: .systemBlue)
        try writeImage(to: sharedB, width: 30, height: 30, color: .systemGreen)
        let recipe = makeRecipe(destination: outA)
        let reportA = report("a.png", output: sharedA, status: .succeeded(outputURL: sharedA, width: 30, height: 30))
        let reportB = report("b.png", output: sharedB, status: .succeeded(outputURL: sharedB, width: 30, height: 30))
        let target = batch(recipe: recipe, reports: [reportA, reportB])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let selections = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(result.addedCount, 2)
        let parked = try XCTUnwrap(stores.flatMap(\.items).first { $0.path == sharedA.path })

        // Edit the parked file in place AFTER parking — the review↔approval
        // boundary cannot cover this; only parked evidence could.
        let identityBefore = FileIdentity.current(for: sharedA)
        let handle = try FileHandle(forWritingTo: sharedA)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: try XCTUnwrap("edited-after-parking".data(using: .utf8)))
        try handle.close()
        XCTAssertEqual(FileIdentity.current(for: sharedA), identityBefore)

        // Existing guards see nothing wrong: identity matches, the row is not
        // missing, and drag/share re-resolution happily returns the altered file.
        XCTAssertFalse(parked.isMissing())
        XCTAssertNotNil(TrayShare.verifiedURL(for: parked, in: stores[result.slot]))

        // The evidence evaluation must instead surface the row as changed.
        let status = await ShelfTrayStore.evaluateParkedEvidence(for: parked)
        XCTAssertEqual(status, .changed,
                       "an in-place post-parking edit must be distinguishable from ready")
        let sibling = try XCTUnwrap(stores.flatMap(\.items).first { $0.path == sharedB.path })
        let siblingStatus = await ShelfTrayStore.evaluateParkedEvidence(for: sibling)
        XCTAssertEqual(siblingStatus, .ready, "the untouched sibling stays ready")
    }

    func testParkedEvidenceSurvivesRestartAndReReviewUpdatesOnlyChosenRows() async throws {
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        let fileA = outA.appendingPathComponent("same-web.jpg")
        let fileB = outA.appendingPathComponent("same-web-2.jpg")
        try writeImage(to: fileA, width: 30, height: 30, color: .systemBlue)
        try writeImage(to: fileB, width: 30, height: 30, color: .systemGreen)
        let recipe = makeRecipe(destination: outA)
        let target = batch(recipe: recipe, reports: [
            report("a.png", output: fileA, status: .succeeded(outputURL: fileA, width: 30, height: 30)),
            report("b.png", output: fileB, status: .succeeded(outputURL: fileB, width: 30, height: 30)),
        ])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let selections = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(result.addedCount, 2)
        let slot = try XCTUnwrap(result.slot)

        // Restart: a fresh store over the same persisted state keeps the evidence.
        let restarted = ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: slot),
                                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: slot))
        XCTAssertEqual(restarted.items.count, 2, "restart dedupe: exactly the two parked rows")
        XCTAssertTrue(restarted.items.allSatisfy { $0.outputSignet != nil }, "evidence persists across restart")

        // Edit ONLY fileA in place after parking; fileB stays as reviewed.
        for url in [fileA] {
            let h = try FileHandle(forWritingTo: url)
            try h.truncate(atOffset: 0)
            try h.write(contentsOf: try XCTUnwrap("post-parking-edit".data(using: .utf8)))
            try h.close()
        }
        await restarted.refreshParkedEvidence()
        let rowA = try XCTUnwrap(restarted.items.first { $0.path == fileA.path })
        let rowB = try XCTUnwrap(restarted.items.first { $0.path == fileB.path })
        XCTAssertEqual(restarted.staleEvidence, [rowA.id], "only the edited row is stale")
        XCTAssertNil(TrayShare.verifiedURL(for: rowA, in: restarted),
                     "the stale row cannot be dragged/shared/opened")
        XCTAssertNotNil(TrayShare.verifiedURL(for: rowB, in: restarted),
                        "the unaffected sibling stays usable")

        // Re-review updates only the chosen row with fresh evidence.
        let reReviewed = await restarted.reReviewParked(id: rowA.id)
        XCTAssertTrue(reReviewed)
        XCTAssertTrue(restarted.staleEvidence.isEmpty)
        XCTAssertNotNil(TrayShare.verifiedURL(for: rowA, in: restarted),
                        "re-reviewed row is usable again, now honestly matching its content")
        let evidenceB = rowB.outputSignet
        XCTAssertEqual(restarted.items.first { $0.path == fileB.path }?.outputSignet, evidenceB,
                       "the sibling's evidence is untouched")

        // Replacing the object (delete+recreate) surfaces through the existing
        // Missing path, not the evidence path — no double-reporting.
        try FileManager.default.removeItem(at: fileA)
        try writeImage(to: fileA, width: 30, height: 30, color: .systemRed)
        await restarted.refreshParkedEvidence()
        XCTAssertTrue(restarted.staleEvidence.isEmpty,
                      "a replaced file is missing, not stale")
        XCTAssertTrue(restarted.items.first { $0.path == fileA.path }?.isMissing() ?? false)

        // Legacy rows (ordinarily dropped, no evidence) are never condemned:
        // they stay exactly as usable as they always were.
        let legacyURL = outA.appendingPathComponent("ordinary-drop.txt")
        try "ordinary".write(to: legacyURL, atomically: true, encoding: .utf8)
        restarted.addIdentityTrackedDirectFiles([legacyURL])
        let legacyRow = try XCTUnwrap(restarted.items.first { $0.path == legacyURL.path })
        XCTAssertNil(legacyRow.outputSignet)
        let legacyStatus = await ShelfTrayStore.evaluateParkedEvidence(for: legacyRow)
        XCTAssertEqual(legacyStatus, .legacy, "no evidence means no claim either way")
        let h = try FileHandle(forWritingTo: legacyURL)
        try h.truncate(atOffset: 0)
        try h.write(contentsOf: try XCTUnwrap("edited".data(using: .utf8)))
        try h.close()
        await restarted.refreshParkedEvidence()
        XCTAssertFalse(restarted.staleEvidence.contains(legacyRow.id),
                       "an edited legacy row is never promoted into the verified path")
    }

    func testParkedEvidenceRefreshAt500RowsStaysOffMainAndBounded() async throws {
        // Scale check: the refresh pass over a full durable-cap slot must stay
        // off the main actor and proportional to bounded reads, never row count
        // times whole-file cost. Files carry a middle payload larger than the
        // 128 KiB capture window, so whole-file reading would be measurably worse.
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutScale", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        let recipe = makeRecipe(destination: outA)
        var reports: [DropRecipeItemReport] = []
        var outputURLs: [URL] = []
        let filler = String(repeating: "z", count: 256 * 1024)
        for index in 0..<500 {
            let url = outA.appendingPathComponent("out-\(index).txt")
            try ("head-\(index)-" + filler).write(to: url, atomically: true, encoding: .utf8)
            outputURLs.append(url)
            reports.append(report("\(index).png", output: url,
                                  status: .succeeded(outputURL: url, width: 30, height: 30)))
        }
        let target = batch(recipe: recipe, reports: reports)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let store = ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: 0),
                                   copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))
        var signets: [String: DropRecipeOutputSignet] = [:]
        for url in outputURLs {
            signets[url.path] = DropRecipeOutputSignet.capture(for: url)
        }
        store.addIdentityTrackedDirectFiles(outputURLs, signets: signets)
        XCTAssertEqual(store.items.count, 500)

        var beats: [Date] = []
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                beats.append(Date())
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        let start = Date()
        await store.refreshParkedEvidence()
        let elapsedMs = Date().timeIntervalSince(start) * 1000
        heartbeat.cancel()
        _ = await heartbeat.value
        var gapMs = 0.0
        for pair in zip(beats, beats.dropFirst()) {
            gapMs = max(gapMs, pair.1.timeIntervalSince(pair.0) * 1000)
        }
        print(String(format: "PARKED_EVIDENCE_REFRESH_500 elapsed_ms=%.2f main_gap_ms=%.2f", elapsedMs, gapMs))
        XCTAssertTrue(store.staleEvidence.isEmpty)
        XCTAssertLessThan(gapMs, 50, "the refresh must never stall the main actor")
    }

    func testSameOpenBasketMutationCaughtOnlyByPreflight() async throws {
        // Same-open-Basket gap: the appear-time refresh ran clean, THEN the
        // user edits a parked file in place and immediately acts. The cached
        // stale set cannot know — only a bounded preflight at action time can.
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        let fileA = outA.appendingPathComponent("shared-web.jpg")
        let fileB = outA.appendingPathComponent("sibling-web.jpg")
        try writeImage(to: fileA, width: 30, height: 30, color: .systemBlue)
        try writeImage(to: fileB, width: 30, height: 30, color: .systemGreen)
        let recipe = makeRecipe(destination: outA)
        let target = batch(recipe: recipe, reports: [
            report("a.png", output: fileA, status: .succeeded(outputURL: fileA, width: 30, height: 30)),
            report("b.png", output: fileB, status: .succeeded(outputURL: fileB, width: 30, height: 30)),
        ])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let selections = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )
        XCTAssertEqual(result.addedCount, 2)
        let slot = try XCTUnwrap(result.slot)
        let store = stores[slot]

        // The Basket appears: refresh runs clean. THEN the mutation happens —
        // the same window stays open, no second appearance ever comes.
        await store.refreshParkedEvidence()
        XCTAssertTrue(store.staleEvidence.isEmpty)
        let h = try FileHandle(forWritingTo: fileA)
        try h.truncate(atOffset: 0)
        try h.write(contentsOf: try XCTUnwrap("edited-while-basket-open".data(using: .utf8)))
        try h.close()

        let rowA = try XCTUnwrap(store.items.first { $0.path == fileA.path })
        let rowB = try XCTUnwrap(store.items.first { $0.path == fileB.path })

        // The synchronous drag provider still resolves it — honestly
        // unavoidable without I/O on that path; the boundary stays documented.
        XCTAssertNotNil(TrayShare.verifiedURL(for: rowA, in: store))

        // But every explicit action that can await must preflight: the altered
        // row is caught NOW, the unaffected sibling proceeds, and the stale set
        // is updated as a side effect so even the drag path stops offering it.
        if case .success = await TrayShare.preflight(rowA, in: store) {
            XCTFail("the in-place post-refresh edit must be caught by preflight")
        }
        XCTAssertEqual(store.staleEvidence, [rowA.id],
                       "a caught row joins the stale set, so the sync drag path stops offering it too")
        guard case .success(let urlB) = await TrayShare.preflight(rowB, in: store) else {
            return XCTFail("the untouched sibling must pass preflight")
        }
        XCTAssertEqual(urlB, fileB)
        XCTAssertNil(TrayShare.verifiedURL(for: rowA, in: store),
                     "after preflight the synchronous provider also refuses the stale row")

        // Rapid re-review race: the user accepts the edited content, then a
        // preflight must pass against the NEW evidence — never auto-accepted,
        // the user explicitly chose re-review.
        let reReviewed = await store.reReviewParked(id: rowA.id)
        XCTAssertTrue(reReviewed)
        guard case .success = await TrayShare.preflight(rowA, in: store) else {
            return XCTFail("a re-reviewed row matches its fresh evidence")
        }

        // Removal race: a row removed before the action resolves as removed,
        // never as a dangling success.
        store.remove(rowA)
        if case .success = await TrayShare.preflight(rowA, in: store) {
            XCTFail("a removed row must never resolve")
        }

        // Legacy rows: preflight performs no comparison and changes nothing.
        let legacyURL = outA.appendingPathComponent("ordinary.txt")
        try "ordinary".write(to: legacyURL, atomically: true, encoding: .utf8)
        store.addIdentityTrackedDirectFiles([legacyURL])
        let legacyRow = try XCTUnwrap(store.items.first { $0.path == legacyURL.path })
        guard case .success = await TrayShare.preflight(legacyRow, in: store) else {
            return XCTFail("a legacy row resolves exactly as before — no evidence, no new behavior")
        }
        XCTAssertFalse(store.staleEvidence.contains(legacyRow.id))
    }

    func testDragWithoutPreparationHandsLiveAlteredBytes() async throws {
        // Residual-window reproduction: even after a clean preflight, the
        // synchronous drag hands the LIVE path — a mutation before the drop
        // is what the receiver gets. This test proves the window exists so
        // the prepared-copy feature can close it.
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        let fileA = outA.appendingPathComponent("shared-web.txt")
        try "reviewed-exact-bytes".write(to: fileA, atomically: true, encoding: .utf8)
        let recipe = makeRecipe(destination: outA)
        let target = batch(recipe: recipe, reports: [
            report("a.png", output: fileA, status: .succeeded(outputURL: fileA, width: 30, height: 30)),
        ])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let selections = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        _ = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )
        let store = stores[0]
        let rowA = try XCTUnwrap(store.items.first { $0.path == fileA.path })
        guard case .success = await TrayShare.preflight(rowA, in: store) else {
            return XCTFail("clean preflight expected before the mutation")
        }
        // The mutation lands after every possible check — the drag provider
        // cannot re-inspect, so the receiver gets the altered bytes.
        let h = try FileHandle(forWritingTo: fileA)
        try h.truncate(atOffset: 0)
        try h.write(contentsOf: try XCTUnwrap("post-check-mutation".data(using: .utf8)))
        try h.close()
        let dragged = try XCTUnwrap(TrayShare.verifiedURL(for: rowA, in: store))
        let received = try String(contentsOf: dragged, encoding: .utf8)
        XCTAssertEqual(received, "post-check-mutation",
                       "reproduction: without preparation the receiver gets altered bytes")
    }

    func testPrepareDragCopyHandsExactVerifiedBytesIndependently() async throws {
        let root = try makeFolder()
        let outA = root.appendingPathComponent("OutA", isDirectory: true)
        let outB = root.appendingPathComponent("OutB", isDirectory: true)
        try FileManager.default.createDirectory(at: outA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outB, withIntermediateDirectories: true)
        let fileA = outA.appendingPathComponent("shared-web.txt")
        let fileB = outB.appendingPathComponent("shared-web.txt")
        try "alpha-verified-bytes".write(to: fileA, atomically: true, encoding: .utf8)
        try "beta-verified-bytes".write(to: fileB, atomically: true, encoding: .utf8)
        let recipe = makeRecipe(destination: outA)
        let target = batch(recipe: recipe, reports: [
            report("a.png", output: fileA, status: .succeeded(outputURL: fileA, width: 30, height: 30)),
            report("b.png", output: fileB, status: .succeeded(outputURL: fileB, width: 30, height: 30)),
        ])
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        history.apply(.init(revision: 1, batches: [target], warningKey: nil))
        let defaults = TestDefaults.make().defaults
        let stores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        let selections = DropRecipeRecentSearchView.basketReviewSelections(
            for: target.id, in: [target], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        _ = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: history, defaults: defaults, stores: stores
        )
        let store = stores[0]
        let rowA = try XCTUnwrap(store.items.first { $0.path == fileA.path })
        let rowB = try XCTUnwrap(store.items.first { $0.path == fileB.path })

        // Explicit preparation of row A only — nothing automatic.
        let outcome = await store.prepareDragCopy(id: rowA.id)
        XCTAssertEqual(outcome, .prepared)
        let preparedRow = try XCTUnwrap(store.items.first { $0.id == rowA.id })
        let copyURL = try XCTUnwrap(store.preparedCopyURL(for: preparedRow))
        XCTAssertEqual(copyURL.lastPathComponent, "shared-web.txt", "same basename preserved")
        XCTAssertEqual(try String(contentsOf: copyURL, encoding: .utf8), "alpha-verified-bytes")
        XCTAssertNil(store.preparedCopyURL(for: rowB), "the sibling is never prepared implicitly")
        XCTAssertEqual(try String(contentsOf: fileA, encoding: .utf8), "alpha-verified-bytes",
                       "preparation never mutates the original")

        // Post-preparation mutation of the source: the drag now hands the
        // COPY — exact verified bytes — with zero source inspection.
        let h = try FileHandle(forWritingTo: fileA)
        try h.truncate(atOffset: 0)
        try h.write(contentsOf: try XCTUnwrap("post-preparation-mutation".data(using: .utf8)))
        try h.close()
        let handed = try XCTUnwrap(store.preparedCopyURL(for: store.items.first { $0.id == rowA.id }!))
        XCTAssertEqual(try String(contentsOf: handed, encoding: .utf8), "alpha-verified-bytes",
                       "the receiver gets the exact prepared bytes, immune to the edit")

        // Re-review invalidates the prepared copy (its evidence is gone).
        let reReviewed = await store.reReviewParked(id: rowA.id)
        XCTAssertTrue(reReviewed)
        XCTAssertNil(store.items.first { $0.id == rowA.id }?.preparedCopy,
                     "re-review unlists the prepared copy")
        // The copy bytes remain on disk (never deleted imperatively) — only
        // unlisted for the next launch's orphan sweep.
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyURL.path),
                      "a committed copy is never deleted while macOS may still read it")

        // Legacy row: preparation is refused — no verified behavior is invented.
        let legacyFile = outA.appendingPathComponent("ordinary.txt")
        try "ordinary".write(to: legacyFile, atomically: true, encoding: .utf8)
        store.addIdentityTrackedDirectFiles([legacyFile])
        let legacyRow = try XCTUnwrap(store.items.first { $0.path == legacyFile.path })
        let legacyOutcome = await store.prepareDragCopy(id: legacyRow.id)
        XCTAssertEqual(legacyOutcome, .notEligible)
        XCTAssertNil(store.items.first { $0.id == legacyRow.id }?.preparedCopy)

        // Size class: a row beyond the single bounded class is honestly refused.
        let bigFile = outA.appendingPathComponent("big.txt")
        let bigData = Data(repeating: 0x61, count: Int(ShelfTrayStore.preparedDragCopyMaximumBytes) + 1)
        try bigData.write(to: bigFile)
        let bigRecipe = makeRecipe(destination: outA)
        let bigTarget = batch(recipe: bigRecipe, reports: [
            report("big.png", output: bigFile, status: .succeeded(outputURL: bigFile, width: 30, height: 30)),
        ])
        history.apply(.init(revision: 2, batches: [bigTarget, target], warningKey: nil))
        let bigSelections = DropRecipeRecentSearchView.basketReviewSelections(
            for: bigTarget.id, in: [bigTarget], archiveRevision: history.archiveRevision
        ).map { $0.withCapturedSignet() }
        _ = await BasketDelivery.addVerifiedOutputs(
            selections: bigSelections, historyStore: history, defaults: defaults, stores: stores
        )
        let bigRow = try XCTUnwrap(store.items.first { $0.path == bigFile.path })
        let bigOutcome = await store.prepareDragCopy(id: bigRow.id)
        XCTAssertEqual(bigOutcome, .tooLarge)
        XCTAssertNil(store.items.first { $0.id == bigRow.id }?.preparedCopy)

        // Cancel invariant: whatever the timing, the committed state is always
        // consistent — either fully prepared with exact bytes, or nothing.
        let cancelOutcomeTask = Task { await store.prepareDragCopy(id: rowA.id) }
        cancelOutcomeTask.cancel()
        let cancelOutcome = await cancelOutcomeTask.value
        let finalRow = store.items.first { $0.id == rowA.id }
        if let copy = finalRow?.preparedCopy, let url = store.preparedCopyURL(for: finalRow!) {
            _ = copy
            XCTAssertEqual(try? Data(contentsOf: url), "post-preparation-mutation".data(using: .utf8),
                           "a committed copy is always byte-complete for its evidence")
        }
        XCTAssertTrue([ShelfTrayStore.PrepareDragCopyOutcome.prepared, .cancelled, .stale].contains(cancelOutcome),
                      "cancel resolves cleanly, never partially")

        // Reset path: explicit user action returns the row to live dragging.
        if finalRow?.preparedCopy != nil {
            store.clearPreparedDragCopy(id: rowA.id)
            XCTAssertNil(store.items.first { $0.id == rowA.id }?.preparedCopy)
        }
    }

    private func writeImage(to url: URL, width: Int, height: Int, color: NSColor) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let cg = try XCTUnwrap(rep.cgImage)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}

private extension Duration {
    static func continuousGetTimeOffset(to start: ContinuousClock.Instant) -> Duration {
        ContinuousClock.now - start
    }
    var milliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}
