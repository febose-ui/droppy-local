import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Same fixture as the baseline at 0340a2e9c: 7,600 archived reports and 30 real PNGs.
@MainActor
final class DropRecipeScaleTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        DropRecipeFS.setAccessProbe(nil)
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { folder in
            try? FileManager.default.removeItem(at: folder)
        }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testLargeHistoryIsLoadedOffMainAndNeverRewrittenPerCheckpoint() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("BatchSrc", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let historyFile = root.appendingPathComponent("DropRecipes/recent-batches.v1.json")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        // Seed the same v1 archive the baseline read.
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        var seededBatches: [DropRecipeBatchRecord] = []
        for b in 0..<19 {
            let recipe = DropRecipe(name: "Retained \(b)", maxEdge: 1200, outputFormat: .jpeg, quality: 0.85, suffix: "-web", destinationPath: dest.path)
            var reports: [DropRecipeItemReport] = []
            reports.reserveCapacity(400)
            for i in 0..<400 {
                let inURL = src.appendingPathComponent("old-\(b)-\(i).png")
                let outURL = dest.appendingPathComponent("old-\(b)-\(i)-web.jpg")
                reports.append(DropRecipeItemReport(
                    id: UUID(),
                    sourceURL: inURL,
                    sourceName: inURL.lastPathComponent,
                    sourceIdentity: "v2:TEST-VOL:\(b * 1000 + i)",
                    outputIdentity: "v2:TEST-VOL:\(900_000 + b * 1000 + i)",
                    status: .succeeded(outputURL: outURL, width: 800, height: 600)
                ))
            }
            seededBatches.append(DropRecipeBatchRecord(
                finishedAt: baseDate.addingTimeInterval(Double(b) * 60),
                recipe: recipe,
                reports: reports,
                wasCancelled: false,
                completionState: .completed
            ))
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let archive = try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: seededBatches))
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try archive.write(to: historyFile)

        // Create 30 small real PNGs for the active batch.
        var inputs: [URL] = []
        for i in 0..<30 {
            let u = src.appendingPathComponent(String(format: "img-%02d.png", i))
            try writeImage(to: u, width: 64, height: 64, type: .png, color: .systemBlue)
            inputs.append(u)
        }
        let sourceHashes = try inputs.map(hash)
        let existing = dest.appendingPathComponent("img-00-web.jpg")
        let existingBytes = Data("preexisting export".utf8)
        try existingBytes.write(to: existing)

        let reading = Gate()
        let allowRead = Gate()
        let writingClear = Gate()
        let allowClear = Gate()
        let io = Measurements()
        let storage = DropRecipeHistoryStorage(fileURL: historyFile) { event in
            io.record(event)
            if case .archiveRead = event {
                reading.signal()
                _ = allowRead.wait()
            }
            if case .archiveWrite(let bytes) = event, bytes < 100 {
                writingClear.signal()
                _ = allowClear.wait()
            }
        }
        defer { allowRead.signal(); allowClear.signal() }
        let recipeStore = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let historyStore = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: recipeStore, historyStore: historyStore, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        let controller = DropRecipesWindowController(store: recipeStore, session: session, historyStore: historyStore, onOpenSettings: {})

        let tOpen0 = now
        let (win, host) = hostOffscreen(controller.makeRootView(initialTab: .recent), size: CGSize(width: 420, height: 520))
        host.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        let firstRecentOpenMs = (now - tOpen0) * 1000
        let load = Task { await historyStore.ensureLoaded() }
        guard await reading.waitAsync() else { return XCTFail("the background read did not start") }
        XCTAssertFalse(historyStore.isLoaded, "the main actor can render loading while the archive read is held")
        try capture(host, named: "recent-loading")
        allowRead.signal()
        await load.value
        XCTAssertEqual(historyStore.batches.count, seededBatches.count)

        // Pause before the final item and reopen Recent while the runner is still active.
        session.stageFiles(inputs)
        let paused = Gate()
        let resume = Gate()
        defer { resume.signal() }
        let tRun0 = now
        let runTask = try XCTUnwrap(session.startRun(beforeEachItem: { item in
            if item.sourceName == "img-29.png" {
                paused.signal()
                _ = await resume.waitAsync()
            }
        }))
        guard await paused.waitAsync() else { return XCTFail("the job did not reach its pause point") }
        let tReopen0 = now
        let (reopened, reopenedHost) = hostOffscreen(controller.makeRootView(initialTab: .recent), size: CGSize(width: 420, height: 520))
        reopenedHost.layoutSubtreeIfNeeded()
        reopened.displayIfNeeded()
        let reopenMs = (now - tReopen0) * 1000
        XCTAssertTrue(session.phase.isRunning)
        XCTAssertEqual(historyStore.batches.count, seededBatches.count, "the active run is not shown as interrupted")
        XCTAssertEqual(try Data(contentsOf: historyFile), archive)
        XCTAssertEqual(io.totals.archiveReads, 1)
        XCTAssertEqual(io.totals.archiveWrites, 0, "intent and receipt events must not even encode the archive")
        XCTAssertEqual(io.totals.journalWrites, 59)
        try capture(reopenedHost, named: "recent-during-run")
        resume.signal()
        await runTask.value
        let runElapsedMs = (now - tRun0) * 1000
        let measured = io.totals
        XCTAssertEqual(measured.journalWrites, 61)
        XCTAssertEqual(measured.archiveReads, 1)
        XCTAssertEqual(measured.archiveWrites, 1)
        XCTAssertLessThan(measured.journalBytes, archive.count / 50)
        XCTAssertNil(historyStore.persistenceError)
        let summary = try XCTUnwrap(session.phase.finishedSummary)
        let expectedOutputs = (["img-00-web-2.jpg"] + (1..<30).map { String(format: "img-%02d-web.jpg", $0) }).sorted()
        XCTAssertEqual(summary.succeededURLs.map(\.lastPathComponent).sorted(), expectedOutputs)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), (expectedOutputs + [existing.lastPathComponent]).sorted())
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(summary.succeededURLs[0] as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(image) as String?, UTType.jpeg.identifier)
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(image, 0, nil))
        XCTAssertEqual(decoded.width, 64)
        XCTAssertEqual(decoded.height, 64)
        XCTAssertEqual(try inputs.map(hash), sourceHashes)
        XCTAssertEqual(try Data(contentsOf: existing), existingBytes)
        let outputHashes = try summary.succeededURLs.map(hash)

        let tClear0 = now
        let clear = Task { await session.clearAllHistory() }
        guard await writingClear.waitAsync() else { return XCTFail("the background Clear did not start") }
        let clearDispatchMs = (now - tClear0) * 1000
        XCTAssertTrue(historyStore.isEditing)
        XCTAssertFalse(historyStore.batches.isEmpty, "don't claim Clear succeeded until its write returns")
        try capture(reopenedHost, named: "recent-clearing")
        allowClear.signal()
        await clear.value
        let clearTotalMs = (now - tClear0) * 1000
        XCTAssertTrue(historyStore.batches.isEmpty)
        XCTAssertEqual(try summary.succeededURLs.map(hash), outputHashes)
        print(String(format: "DROP_RECIPES_SCALE archive_bytes=%d archive_reads=%d archive_writes=%d archive_write_bytes=%d journal_writes=%d journal_bytes=%d first_recent_main_ms=%.1f live_recent_main_ms=%.1f run_30_items_ms=%.1f clear_dispatch_ms=%.1f clear_total_ms=%.1f",
                     archive.count, measured.archiveReads, measured.archiveWrites, measured.archiveBytesWritten,
                     measured.journalWrites, measured.journalBytes, firstRecentOpenMs, reopenMs, runElapsedMs,
                     clearDispatchMs, clearTotalMs))
    }

    func testClearWhileRunningKeepsRecoveryAndLateLoadCannotResurrectHistory() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("input.png")
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let url = root.appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try writeImage(to: src, width: 64, height: 64, type: .png, color: .systemBlue)
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let history = DropRecipeHistoryStore(fileURL: url)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles([src])
        let first = try XCTUnwrap(session.startRun())
        await first.value
        let earlySnapshot = await history.storage.load()
        let firstID = try XCTUnwrap(earlySnapshot.batches.first?.id)
        let firstOutput = try XCTUnwrap(earlySnapshot.batches.first?.succeededReports.first)
        guard case .succeeded(let outputURL, _, _) = firstOutput.status else { return XCTFail("expected first output") }
        let originalHash = try hash(outputURL)

        session.stageFiles([src])
        let paused = Gate()
        let resume = Gate()
        defer { resume.signal() }
        let second = try XCTUnwrap(session.startRun(beforeEachItem: { _ in
            paused.signal()
            _ = await resume.waitAsync()
        }))
        guard await paused.waitAsync() else { return XCTFail("the job did not reach its pause point") }
        let activeID = try XCTUnwrap(session.phase.activeJob?.id)
        await session.clearAllHistory()
        XCTAssertTrue(history.batches.isEmpty)
        history.apply(earlySnapshot)
        XCTAssertTrue(history.batches.isEmpty, "an older load delivered after Clear cannot resurrect history")

        let diskFromNewProcess = DropRecipeHistoryStore(fileURL: url)
        await diskFromNewProcess.ensureLoaded()
        XCTAssertEqual(diskFromNewProcess.batches.map(\.id), [activeID])
        XCTAssertEqual(diskFromNewProcess.batches.first?.completionState, .interrupted)
        XCTAssertEqual(diskFromNewProcess.batches.first?.notAttemptedCount, 1)
        let stillLive = await history.storage.load()
        XCTAssertTrue(stillLive.batches.isEmpty, "same-process Recent must not show the live journal as interrupted")

        resume.signal()
        await second.value
        XCTAssertEqual(history.batches.map(\.id), [activeID], "only a run committed after Clear appears again")
        XCTAssertFalse(history.batches.contains { $0.id == firstID })
        XCTAssertEqual(try hash(outputURL), originalHash)
        await session.clearAllHistory()
        let reopened = DropRecipeHistoryStore(fileURL: url)
        await reopened.ensureLoaded()
        XCTAssertTrue(reopened.batches.isEmpty, "Clear after terminal commit removes that batch too")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), ["input-web-2.jpg", "input-web.jpg"])
    }

    func testLargeMixedBatchKeepsEveryActionableReportAndSummarizesSkips() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let historyURL = root.appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let limit = DropRecipeHistoryStore.maxReportsPerBatch
        let unsupported = try (0..<(limit - 3)).map { index in
            let url = root.appendingPathComponent("skip-\(index).txt")
            try Data("not an image".utf8).write(to: url)
            return url
        }
        let folder = root.appendingPathComponent("skip-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let images = try ["saved.png", "remaining.png", "beyond-cap-1.png", "beyond-cap-2.png"].map { name in
            let url = root.appendingPathComponent(name)
            try writeImage(to: url, width: 64, height: 64, type: .png, color: .systemBlue)
            return url
        }
        // Leave the last two images beyond the old retained prefix, with a
        // different skip reason interleaved among the image rows.
        let inputs = unsupported + [images[0], folder] + Array(images.dropFirst())
        let sourceFiles = unsupported + images
        let sourceHashes = try sourceFiles.map(hash)
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let history = DropRecipeHistoryStore(fileURL: historyURL)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles(inputs)
        XCTAssertEqual(session.plan?.readyCount, 4)
        XCTAssertEqual(session.plan?.unsupportedCount, limit - 2)
        XCTAssertEqual(session.plan?.canRun, true)

        let paused = Gate()
        let resume = Gate()
        defer { resume.signal() }
        let firstPending = images[1].standardizedFileURL
        let run = try XCTUnwrap(session.startRun(beforeEachItem: { item in
            if item.input.url == firstPending {
                paused.signal()
                _ = await resume.waitAsync()
            }
        }))
        guard await paused.waitAsync() else { return XCTFail("the job did not pause at the report boundary") }

        let recovered = DropRecipeHistoryStore(fileURL: historyURL)
        await recovered.ensureLoaded()
        let interrupted = try XCTUnwrap(recovered.batches.first)
        let recordedInputs = images.map(\.standardizedFileURL)
        let skipCounts: [DropRecipeSkipReason: Int] = [.unsupportedImage: unsupported.count, .folder: 1]
        XCTAssertEqual(interrupted.completionState, .interrupted)
        XCTAssertEqual(interrupted.reports.map(\.sourceURL), recordedInputs)
        XCTAssertEqual(interrupted.totalCount, inputs.count)
        XCTAssertEqual(interrupted.summarizedSkips, skipCounts)
        XCTAssertEqual(interrupted.skippedCount, limit - 2)
        XCTAssertEqual(interrupted.unknownReportCount, 0)
        XCTAssertEqual(interrupted.succeededCount, 1)
        XCTAssertEqual(interrupted.notAttemptedCount, 3)
        let recovery = DropRecipeSession(store: store, historyStore: recovered, revealOutputs: { _ in })
        await recovery.ensureDraftLoaded()
        guard case .staged(let preview, _) = recovery.prepareRunRemaining(for: interrupted) else {
            return XCTFail("all three unattempted images should be eligible for explicit recovery")
        }
        XCTAssertEqual(preview.items.map(\.input.url), Array(recordedInputs.dropFirst()))
        XCTAssertEqual(recovery.startedJobCount, 0)

        resume.signal()
        await run.value
        XCTAssertNil(history.persistenceError)
        let summary = try XCTUnwrap(session.phase.finishedSummary)
        XCTAssertEqual(summary.reports.count, inputs.count)
        XCTAssertEqual(summary.succeededCount, 4)
        XCTAssertEqual(summary.skippedCount, limit - 2)
        XCTAssertEqual(try sourceFiles.map(hash), sourceHashes)

        let reopened = DropRecipeHistoryStore(fileURL: historyURL)
        await reopened.ensureLoaded()
        let completed = try XCTUnwrap(reopened.batches.first)
        XCTAssertEqual(completed.id, interrupted.id)
        XCTAssertEqual(completed.completionState, .completed)
        XCTAssertEqual(completed.reports.map(\.sourceURL), recordedInputs)
        XCTAssertEqual(completed.totalCount, inputs.count)
        XCTAssertEqual(completed.summarizedSkips, skipCounts)
        XCTAssertEqual(completed.skippedCount, limit - 2)
        XCTAssertEqual(completed.unknownReportCount, 0)
        let reveal = recovery.revealBatchOutputs(completed)
        XCTAssertEqual(reveal.verifiedURLs.map(\.lastPathComponent),
                       ["saved-web.jpg", "remaining-web.jpg", "beyond-cap-1-web.jpg", "beyond-cap-2-web.jpg"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(),
                       ["beyond-cap-1-web.jpg", "beyond-cap-2-web.jpg", "remaining-web.jpg", "saved-web.jpg"])
        let controller = DropRecipesWindowController(store: store, session: recovery, historyStore: reopened, onOpenSettings: {})
        try await captureSurface(controller, tab: .recent, named: "recent-actionable")
        print("DROP_RECIPES_MIXED staged=\(inputs.count) reports=\(completed.reports.count) summarizedSkips=\(completed.summarizedSkipCount) skipReasons=\(skipCounts.count) recentReveal=\(reveal.verifiedURLs.count) recoveryPreview=\(preview.items.count) sourceHashesUnchanged=YES")
    }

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

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func hash(_ url: URL) throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: url)) }

    private final class Measurements: @unchecked Sendable {
        struct Totals {
            var archiveReads = 0
            var archiveWrites = 0
            var archiveBytesWritten = 0
            var journalWrites = 0
            var journalBytes = 0
            var fileChecks = 0
            var draftReads = 0
            var draftWrites = 0
            var transferReads = 0
            var transferWrites = 0
            var transferBytes = 0
        }
        private let lock = NSLock()
        private var counts = Totals()
        var totals: Totals { lock.withLock { counts } }
        func recordFileCheck() { lock.withLock { counts.fileChecks += 1 } }
        func record(_ event: DropRecipeHistoryStorage.IOEvent) {
            lock.withLock {
                switch event {
                case .archiveRead:
                    counts.archiveReads += 1
                case .archiveWrite(let bytes):
                    counts.archiveWrites += 1
                    counts.archiveBytesWritten += bytes
                case .journalWrite(let bytes):
                    counts.journalWrites += 1
                    counts.journalBytes += bytes
                case .draftRead: counts.draftReads += 1
                case .draftWrite: counts.draftWrites += 1
                case .transferRead: counts.transferReads += 1
                case .transferWrite(let bytes):
                    counts.transferWrites += 1
                    counts.transferBytes += bytes
                }
            }
        }
    }

    private final class Gate: @unchecked Sendable {
        private let ready = DispatchGroup()
        private let lock = NSLock()
        private var signaled = false

        init() { ready.enter() }

        func signal() {
            lock.withLock {
                guard !signaled else { return }
                signaled = true
                ready.leave()
            }
        }

        func wait() -> Bool { ready.wait(timeout: .now() + 10) == .success }

        func waitAsync() async -> Bool {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: self.wait()) }
            }
        }
    }

    private func capture(_ host: NSView, named name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SCALE_SHOT_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent(name + ".png"))
    }

    private func captureSurface(_ controller: DropRecipesWindowController, tab: DropRecipesQuickView.Tab, named name: String) async throws {
        guard ProcessInfo.processInfo.environment["DROPPY_RECIPE_SCALE_SHOT_DIR"] != nil else { return }
        let (window, host) = hostOffscreen(controller.makeRootView(initialTab: tab), size: CGSize(width: 420, height: 520))
        for _ in 0..<3 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        try capture(host, named: name)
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

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeScale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func smallImages(in root: URL, count: Int, collisionAtEnd: Bool = false) throws -> [URL] {
        let sample = root.appendingPathComponent("sample.png")
        try writeImage(to: sample, width: 16, height: 16, type: .png, color: .systemBlue)
        let data = try Data(contentsOf: sample)
        return try (0..<count).map { index in
            let file: URL
            if collisionAtEnd && index == count - 1 {
                let nested = root.appendingPathComponent("Other", isDirectory: true)
                try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
                file = nested.appendingPathComponent("ready-000.png")
            } else {
                file = root.appendingPathComponent(String(format: "ready-%03d.png", index))
            }
            try data.write(to: file)
            return file
        }
    }

    private func writeImage(to url: URL, width: Int, height: Int, type: UTType, color: NSColor) throws {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = rep.cgImage,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
