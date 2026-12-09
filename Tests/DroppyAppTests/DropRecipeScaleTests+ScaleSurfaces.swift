import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Same fixture as the baseline at 0340a2e9c: 7,600 archived reports and 30 real PNGs.
@MainActor
extension DropRecipeScaleTests {
    func testOversizedStagedListRunsTwoReviewedPartsWithoutRedrop() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let historyURL = root.appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let limit = DropRecipeHistoryStore.maxReportsPerBatch
        let unsupported = root.appendingPathComponent("note.txt")
        try Data("unchanged source note".utf8).write(to: unsupported)
        let folder = root.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let images = try smallImages(in: root, count: limit + 1, collisionAtEnd: true)
        let inputs = Array(images.prefix(1)) + [unsupported] + Array(images[1..<limit]) + [folder, images[limit]]
        let fileInputs = images + [unsupported]
        let sourceHashes = try fileInputs.map(hash)
        let io = Measurements()
        let storage = DropRecipeHistoryStorage(fileURL: historyURL) { io.record($0) }
        let history = DropRecipeHistoryStore(storage: storage)
        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        let t0 = now
        session.stageFiles(inputs)
        let stageMs = (now - t0) * 1000

        XCTAssertEqual(session.plan?.readyCount, limit + 1)
        XCTAssertEqual(session.plan?.readyOverflowCount, 1)
        XCTAssertEqual(session.plan?.canRun, false)
        XCTAssertNil(session.startRun())
        XCTAssertEqual(session.startedJobCount, 0)
        XCTAssertEqual(session.stagedInputs.map(\.url), inputs.map(\.standardizedFileURL))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.journalURL.path))
        XCTAssertEqual(io.totals.archiveWrites, 0)
        XCTAssertEqual(io.totals.journalWrites, 0)

        let controller = DropRecipesWindowController(store: store, session: session, historyStore: history, onOpenSettings: {})
        let blocked = try XCTUnwrap(session.stagedBatch)
        session.previewPart(limit: limit + 1, reviewing: blocked.id)
        XCTAssertEqual(session.stagedBatch?.id, blocked.id)
        L10n.applyOverride("pt-PT")
        try await captureSurface(controller, tab: .run, named: "parts-oversized-pt")
        L10n.applyOverride(nil)

        let t1 = now
        let review = try XCTUnwrap(session.previewPart(limit: limit, reviewing: blocked.id))
        let reviewDispatchMs = (now - t1) * 1000
        XCTAssertTrue(session.isReviewingPart)
        XCTAssertEqual(session.stagedBatch?.id, blocked.id)
        await review.value
        let reviewMs = (now - t1) * 1000
        let first = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(first.plan.readyCount, limit)
        XCTAssertEqual(first.plan.part?.remainingReadyCount, 1)
        XCTAssertEqual(first.plan.unsupportedCount, 2)
        XCTAssertEqual(first.plan.items.map(\.input.url), inputs.dropLast().map(\.standardizedFileURL))
        XCTAssertEqual(io.totals.journalWrites, 0)
        XCTAssertNil(session.startRun(reviewing: blocked.id))
        XCTAssertNil(session.startRun(), "an oversized part requires the current preview ID")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        try await captureSurface(controller, tab: .run, named: "parts-first-review-en")
        let run = try XCTUnwrap(session.startRun(reviewing: first.id))
        await run.value
        XCTAssertNil(history.runError)
        XCTAssertEqual(io.totals.archiveWrites, 1)
        XCTAssertEqual(io.totals.journalWrites, 2 * limit + 1)
        let summary = try XCTUnwrap(session.phase.finishedSummary)
        XCTAssertEqual(summary.succeededCount, limit)
        XCTAssertEqual(summary.skippedCount, 2)
        XCTAssertEqual(session.pendingPartCount, 1)
        XCTAssertEqual(session.startedJobCount, 1)
        let firstOutputs = try FileManager.default.contentsOfDirectory(atPath: dest.path)
        XCTAssertEqual(Set(firstOutputs), Set(images.prefix(limit).map { $0.deletingPathExtension().lastPathComponent + "-web.jpg" }))
        let originalOutput = dest.appendingPathComponent("ready-000-web.jpg")
        let firstOutputHash = try hash(originalOutput)
        try await captureSurface(controller, tab: .run, named: "parts-waiting-next-en")

        let t2 = now
        let nextReview = try XCTUnwrap(session.previewNextPart(after: summary.id))
        let nextDispatchMs = (now - t2) * 1000
        await nextReview.value
        let nextMs = (now - t2) * 1000
        let second = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(second.plan.items.map(\.input.url), [images[limit].standardizedFileURL])
        XCTAssertEqual(second.plan.collisionCount, 1)
        XCTAssertEqual(second.plan.items.first?.outcome,
                       .ready(proposedFilename: "ready-000-web-2.jpg",
                              destinationURL: dest.standardizedFileURL.appendingPathComponent("ready-000-web-2.jpg"), collisionRenamed: true))
        XCTAssertEqual(second.plan.part?.remainingReadyCount, 0)
        XCTAssertNil(session.startRun(reviewing: first.id))
        session.previewNextPart(after: summary.id)
        XCTAssertEqual(session.stagedBatch?.id, second.id)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dest.path)), Set(firstOutputs))
        XCTAssertEqual(io.totals.archiveWrites, 1)
        L10n.applyOverride("pt-PT")
        try await captureSurface(controller, tab: .run, named: "parts-collision-review-pt")
        L10n.applyOverride(nil)

        let menuProbe = Measurements()
        DropRecipeFS.setAccessProbe { _ in menuProbe.recordFileCheck() }
        let (menu, menuHost) = hostOffscreen(MenuBarPopupView(
            store: DroppyStore(defaults: defaults), displays: DisplaySummary(),
            recipeStore: store, recipeSession: session, onShowNotch: {}, onQuit: {}
        ), size: CGSize(width: 360, height: 560))
        menuHost.layoutSubtreeIfNeeded()
        menu.displayIfNeeded()
        await Task.yield()
        DropRecipeFS.setAccessProbe(nil)
        XCTAssertEqual(menuProbe.totals.fileChecks, 0, "a menu open with a staged part needs no file checks")
        XCTAssertEqual(io.totals.archiveReads, 0)
        XCTAssertEqual(io.totals.archiveWrites, 1)
        XCTAssertEqual(io.totals.journalWrites, 2 * limit + 1)

        let nextRun = try XCTUnwrap(session.startRun(reviewing: second.id))
        await nextRun.value
        XCTAssertNil(history.runError)
        XCTAssertEqual(session.startedJobCount, 2)
        XCTAssertEqual(session.pendingPartCount, 0)
        XCTAssertEqual(io.totals.archiveWrites, 2)

        let reopened = DropRecipeHistoryStore(fileURL: historyURL)
        await reopened.ensureLoaded()
        let firstBatch = try XCTUnwrap(reopened.batches.first { $0.id == summary.id })
        let secondBatch = try XCTUnwrap(reopened.batches.first { $0.id != summary.id })
        XCTAssertEqual(firstBatch.totalCount, limit + 2)
        XCTAssertEqual(firstBatch.summarizedSkips, [.unsupportedImage: 1, .folder: 1])
        XCTAssertEqual(firstBatch.unapprovedReadyCount, 1)
        XCTAssertEqual((firstBatch.succeededReports + secondBatch.succeededReports).map(\.sourceURL), images.map(\.standardizedFileURL))
        XCTAssertEqual(session.revealBatchOutputs(firstBatch).verifiedURLs.count, limit)
        XCTAssertEqual(session.revealBatchOutputs(secondBatch).verifiedURLs.map(\.lastPathComponent), ["ready-000-web-2.jpg"])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dest.path)), Set(firstOutputs + ["ready-000-web-2.jpg"]))
        XCTAssertEqual(try hash(originalOutput), firstOutputHash)
        XCTAssertEqual(try fileInputs.map(hash), sourceHashes)
        print(String(format: "DROP_RECIPES_PARTS ready=%d skips=2 approvals=2 saved=%d stage_main_ms=%.1f review_dispatch_ms=%.2f review_total_ms=%.1f next_dispatch_ms=%.2f next_total_ms=%.1f menuFsChecks=0 menuHistoryEvents=0 sourceHashesUnchanged=YES",
                     limit + 1, limit + 1, stageMs, reviewDispatchMs, reviewMs, nextDispatchMs, nextMs))
    }

    func testCancelledPartKeepsOrderAndNeedsNewApprovalAfterDestinationAndSourceChanges() async throws {
        let root = try makeFolder()
        let originalDest = root.appendingPathComponent("Original", isDirectory: true)
        let newDest = root.appendingPathComponent("New", isDirectory: true)
        for dest in [originalDest, newDest] {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        }
        let limit = DropRecipeHistoryStore.maxReportsPerBatch
        let files = try smallImages(in: root, count: limit + 1)
        let originalHashes = try files.map(hash)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in originalDest }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles(files)
        await session.previewPart(limit: 3, reviewing: try XCTUnwrap(session.stagedBatch?.id))?.value
        let first = try XCTUnwrap(session.stagedBatch)

        let reached = Gate()
        let release = Gate()
        defer { release.signal() }
        let secondName = files[1].lastPathComponent
        let run = try XCTUnwrap(session.startRun(reviewing: first.id, beforeEachItem: { item in
            if item.sourceName == secondName {
                reached.signal()
                _ = await release.waitAsync()
            }
        }))
        guard await reached.waitAsync() else { return XCTFail("did not reach second staged file") }
        let firstJob = try XCTUnwrap(session.phase.activeJob?.id)
        session.stageFiles([files[0]])
        session.clearBatch(reviewing: first.id)
        XCTAssertNil(session.startRun(reviewing: first.id))
        session.cancelRun(id: firstJob)
        release.signal()
        await run.value

        let stopped = try XCTUnwrap(session.phase.finishedSummary)
        XCTAssertEqual(stopped.id, firstJob)
        XCTAssertEqual(stopped.succeededCount, 1)
        XCTAssertEqual(stopped.cancelledCount, 2)
        XCTAssertEqual(session.pendingPartCount, limit, "append unselected files after the cancelled originals")
        XCTAssertNil(history.runError)
        if let recent = history.batches.first {
            XCTAssertEqual(session.prepareRetryFailed(for: recent), .busy, "Recent must not replace a live remainder")
        }

        let moved = root.appendingPathComponent("Moved")
        try FileManager.default.moveItem(at: originalDest, to: moved)
        try FileManager.default.createDirectory(at: originalDest, withIntermediateDirectories: true)
        await session.previewNextPart(after: stopped.id)?.value
        let invalid = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(invalid.inputs.map(\.url), files.dropFirst().map(\.standardizedFileURL))
        XCTAssertFalse(invalid.plan.canRun)
        XCTAssertTrue(invalid.plan.validationIssues.contains(.destinationIdentityUnverified))
        XCTAssertNil(session.startRun(reviewing: invalid.id))

        // A modal callback must not replace a newer preview from another surface.
        var updateDuringPicker: Task<Void, Never>?
        session.pickDestination = { [unowned session] _ in
            updateDuringPicker = session.previewPart(limit: limit, reviewing: invalid.id)
            return newDest
        }
        XCTAssertNil(session.choosePartDestination(reviewing: invalid.id))
        await updateDuringPicker?.value
        let newer = try XCTUnwrap(session.stagedBatch)
        XCTAssertNotEqual(newer.id, invalid.id)
        XCTAssertEqual(newer.plan.recipe.destinationURL, originalDest.standardizedFileURL)
        session.clearBatch(reviewing: invalid.id)
        XCTAssertEqual(session.stagedBatch?.id, newer.id)
        session.pickDestination = { _ in newDest }
        await session.choosePartDestination(reviewing: newer.id)?.value
        let redirected = try XCTUnwrap(session.stagedBatch)
        XCTAssertTrue(redirected.plan.canRun)
        XCTAssertEqual(redirected.plan.readyCount, limit)
        XCTAssertEqual(redirected.plan.destinationIdentity, FileIdentity.current(for: newDest))

        let originalFile = root.appendingPathComponent("saved-original")
        try FileManager.default.moveItem(at: files[1], to: originalFile)
        try writeImage(to: files[1], width: 16, height: 16, type: .png, color: .systemRed)
        let recheck = try XCTUnwrap(session.startRun(reviewing: redirected.id))
        await recheck.value
        let changed = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(changed.plan.items.first?.outcome, .unsupported(reason: .changedIdentity))
        XCTAssertEqual(changed.plan.readyCount, limit - 1)
        XCTAssertEqual(session.startedJobCount, 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: newDest.path).isEmpty)
        let impostor = root.appendingPathComponent("displaced-impostor.png")
        try FileManager.default.moveItem(at: files[1], to: impostor)
        try FileManager.default.moveItem(at: originalFile, to: files[1])
        await session.previewPart(limit: limit, reviewing: changed.id)?.value
        let restored = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(restored.plan.items.map(\.input.url), files.dropFirst().map(\.standardizedFileURL))
        XCTAssertTrue(restored.plan.canRun)

        let resumed = try XCTUnwrap(session.startRun(reviewing: restored.id))
        session.cancelRun(id: firstJob) // stale Cancel must not affect this job
        await resumed.value
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, limit)
        XCTAssertEqual(session.pendingPartCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: originalDest.path).isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: moved.path), ["ready-000-web.jpg"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: newDest.path).count, limit)
        XCTAssertEqual(try files.map(hash), originalHashes)
        XCTAssertEqual(session.startedJobCount, 2)
        print("DROP_RECIPES_PART_CANCEL savedBeforeCancel=1 resumed=\(limit) staleCancelIgnored=YES destinationReplacementRefused=YES sourceReplacementRefused=YES sourceHashesUnchanged=YES")
    }

    func testReviewedPartNeverPublishesUnderAnUnapprovedCollisionName() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let limit = DropRecipeHistoryStore.maxReportsPerBatch
        let files = try smallImages(in: root, count: limit + 1)
        let sourceHashes = try files.map(hash)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        let newerFile = files[1]
        session.pickInputFiles = { [unowned session] in
            session.stageFiles([newerFile])
            return [files[0]]
        }
        session.chooseInputFiles()
        XCTAssertEqual(session.stagedInputs.map(\.url), [newerFile.standardizedFileURL], "ignore the obsolete picker result")
        session.stageFiles(files)
        await session.previewPart(limit: 1, reviewing: try XCTUnwrap(session.stagedBatch?.id))?.value
        let first = try XCTUnwrap(session.stagedBatch)

        let occupant = Data("unrelated file".utf8)
        let base = dest.appendingPathComponent("ready-000-web.jpg")
        try occupant.write(to: base)
        let recheck = try XCTUnwrap(session.startRun(reviewing: first.id))
        XCTAssertNil(session.startRun(reviewing: first.id), "a second approval cannot overtake validation")
        await recheck.value
        let refreshed = try XCTUnwrap(session.stagedBatch)
        XCTAssertNotEqual(refreshed.id, first.id)
        XCTAssertEqual(refreshed.plan.collisionCount, 1)
        XCTAssertEqual(session.startedJobCount, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), [base.lastPathComponent])

        let nowOccupied = dest.appendingPathComponent("ready-000-web-2.jpg")
        let task = try XCTUnwrap(session.startRun(reviewing: refreshed.id, beforeEachItem: { _ in
            try? occupant.write(to: nowOccupied)
        }))
        await task.value
        let summary = try XCTUnwrap(session.phase.finishedSummary)
        XCTAssertEqual(summary.failedCount, 1)
        XCTAssertEqual(summary.succeededCount, 0)
        XCTAssertEqual(session.pendingPartCount, limit)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(),
                       [nowOccupied.lastPathComponent, base.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: nowOccupied), occupant)
        XCTAssertEqual(try Data(contentsOf: base), occupant)

        session.clearBatch(reviewing: summary.id)
        XCTAssertEqual(session.pendingPartCount, 0)
        let record = try XCTUnwrap(history.batches.first { $0.id == summary.id })
        await session.ensureDraftLoaded()
        guard case .staged(let retry, _) = session.prepareRetryFailed(for: record) else {
            return XCTFail("failed original must remain available for explicit retry")
        }
        XCTAssertEqual(retry.items.map(\.input.url), [files[0].standardizedFileURL])
        XCTAssertEqual(session.startedJobCount, 1)
        XCTAssertEqual(try files.map(hash), sourceHashes)

        session.stageFiles(files)
        let staged = try XCTUnwrap(session.stagedBatch)
        let pendingReview = try XCTUnwrap(session.previewPart(limit: limit, reviewing: staged.id))
        session.clearBatch(reviewing: staged.id)
        await pendingReview.value
        XCTAssertNil(session.stagedBatch, "a late review must not restore an explicitly cleared list")
        XCTAssertFalse(session.isReviewingPart)
        XCTAssertEqual(session.startedJobCount, 1)
    }
}
