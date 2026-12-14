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
}
