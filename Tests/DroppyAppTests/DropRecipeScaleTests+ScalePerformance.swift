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
}
