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
}
