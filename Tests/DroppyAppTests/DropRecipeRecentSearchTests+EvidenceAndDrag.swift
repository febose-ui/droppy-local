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
        XCTAssertLessThan(gapMs, PerfBudget.loadScaledMilliseconds(50), "the refresh must never stall the main actor")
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
}
