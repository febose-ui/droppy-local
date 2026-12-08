import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// End-to-end verification for Drop Recipes Recent Batches persistence,
/// explicit eligible-only failed retry, live identity-gated Reveal, cancel
/// semantics, malformed/bounded history fail-safety, zero menu-bar popup I/O,
/// and a real two-process full app restart in an isolated profile.
@MainActor
final class DropRecipeHistoryTests: XCTestCase {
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

    // MARK: - 1. End-to-end Recent Batches + relaunch + explicit 1-item eligible retry + safe Reveal + clear history

    func testEndToEndRecentBatchesRelaunchRetryOnlyOneEligibleItemPreservesBytesHashesAndSafeReveal() async throws {
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let srcB = root.appendingPathComponent("SourceB", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let historyFile = root
            .appendingPathComponent("PrivateSupport", isDirectory: true)
            .appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        // Two different sources with the SAME basename (`photo.png`), plus an
        // impostor source, a doomed missing source, and an unsupported file.
        let photoA = srcA.appendingPathComponent("photo.png")
        let photoB = srcB.appendingPathComponent("photo.png")
        let impostorSrc = srcA.appendingPathComponent("impostor.png")
        let goneSrc = srcA.appendingPathComponent("gone.png")
        let noteTXT = srcA.appendingPathComponent("notes.txt")

        try writeImage(to: photoA, width: 2400, height: 1200, type: .png, color: .systemBlue)
        try writeImage(to: photoB, width: 1800, height: 1800, type: .png, color: .systemGreen)
        try writeImage(to: impostorSrc, width: 1000, height: 800, type: .png, color: .systemPurple)
        try writeImage(to: goneSrc, width: 1000, height: 800, type: .png, color: .systemYellow)
        try Data("skip me".utf8).write(to: noteTXT)

        // Preexisting destination file whose bytes MUST remain 100% intact.
        let preexisting = dest.appendingPathComponent("photo-web.jpg")
        let preexistingBytes = Data("PREEXISTING-DESTINATION-BYTES-DO-NOT-OVERWRITE".utf8)
        try preexistingBytes.write(to: preexisting)

        let intactSources = [photoA, photoB, noteTXT]
        let sourceHashesBefore = try Dictionary(uniqueKeysWithValues: intactSources.map { ($0, try sha256($0)) })

        let (suiteName, defaults1) = TestDefaults.make("DropRecipeHistory.relaunch")
        let store1 = DropRecipeStore(defaults: defaults1)
        let history1 = DropRecipeHistoryStore(fileURL: historyFile)
        let session1 = DropRecipeSession(
            store: store1,
            historyStore: history1,
            pickDestination: { _ in dest },
            pickInputFiles: { [photoA, photoB, impostorSrc, goneSrc, noteTXT] },
            revealOutputs: { _ in }
        )

        session1.chooseDestination()
        session1.updateSelected {
            $0.name = "Web Screenshots"
            $0.maxEdge = 1200
            $0.outputFormat = .jpeg
            $0.quality = 0.85
            $0.suffix = "-web"
        }
        session1.chooseInputFiles()
        XCTAssertEqual(session1.plan?.readyCount, 4)
        XCTAssertEqual(session1.plan?.unsupportedCount, 1)

        // Move the destination after the first publish. Restoring the same
        // directory preserves its identity and makes the later retry possible.
        let parkedDestination = root.appendingPathComponent("ParkedExport")
        let run1 = try XCTUnwrap(session1.startRun(beforeEachItem: { item in
            if item.input.url.path == photoB.standardizedFileURL.path {
                try? FileManager.default.moveItem(at: dest, to: parkedDestination)
            }
        }))
        await run1.value
        try FileManager.default.moveItem(at: parkedDestination, to: dest)

        guard case .finished(let summary1) = session1.phase else {
            return XCTFail("expected finished summary after run 1")
        }
        XCTAssertEqual(summary1.succeededCount, 1)
        XCTAssertEqual(summary1.failedCount, 3)
        XCTAssertEqual(summary1.skippedCount, 1)
        XCTAssertEqual(summary1.cancelledCount, 0)
        XCTAssertEqual(summary1.succeededURLs.map(\.lastPathComponent), ["photo-web-2.jpg"])
        XCTAssertEqual(history1.batches.count, 1)

        // Verify private POSIX permissions: 0700 directory, 0600 JSON file.
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: historyFile.deletingLastPathComponent().path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: historyFile.path)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertEqual((fileAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let out2 = dest.appendingPathComponent("photo-web-2.jpg")
        let out2HashBefore = try sha256(out2)

        // Between launches:
        // 1) Replace `impostor.png` with a brand-new different PNG at the same path.
        // 2) Remove `gone.png`.
        // 3) Edit the saved recipe in Settings (must NOT alter the old batch's immutable snapshot).
        try FileManager.default.removeItem(at: impostorSrc)
        try writeImage(to: impostorSrc, width: 640, height: 640, type: .png, color: .systemRed)
        try FileManager.default.removeItem(at: goneSrc)

        // RELAUNCH: brand-new stores, session, and UI against the same isolated profile.
        let defaults2 = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let droppyStore2 = DroppyStore(defaults: defaults2)
        let store2 = DropRecipeStore(defaults: defaults2)
        store2.update(DropRecipe(
            id: try XCTUnwrap(store2.selectedRecipe?.id),
            name: "Web Screenshots",
            maxEdge: 640,
            outputFormat: .png,
            quality: 0.9,
            suffix: "-changed",
            destinationPath: dest.path
        ))
        let history2 = DropRecipeHistoryStore(fileURL: historyFile)
        var revealedBatches: [[URL]] = []
        let session2 = DropRecipeSession(
            store: store2,
            historyStore: history2,
            revealOutputs: { revealedBatches.append($0) }
        )

        // Ordinary MenuBarPopupView open after relaunch MUST perform 0 DropRecipeFS checks
        // and MUST NOT auto-resume or auto-retry.
        final class AtomicCount: @unchecked Sendable {
            private let lock = NSLock()
            private var n = 0
            func inc() { lock.lock(); n += 1; lock.unlock() }
            func value() -> Int { lock.lock(); defer { lock.unlock() }; return n }
        }
        let fsCount = AtomicCount()
        DropRecipeFS.setAccessProbe { _ in fsCount.inc() }
        let (popupWin, popupHost) = hostOffscreen(
            MenuBarPopupView(
                store: droppyStore2,
                displays: DisplaySummary(),
                recipeStore: store2,
                recipeSession: session2,
                onShowNotch: {},
                onQuit: {}
            ),
            size: CGSize(width: 360, height: 560)
        )
        popupHost.layoutSubtreeIfNeeded()
        popupWin.displayIfNeeded()
        DropRecipeFS.setAccessProbe(nil)
        XCTAssertEqual(fsCount.value(), 0, "ordinary MenuBarPopupView open must perform 0 DropRecipeFS checks")
        XCTAssertEqual(session2.startedJobCount, 0, "must never auto-resume or auto-retry on relaunch")
        XCTAssertEqual(session2.phase, .idle)

        // Open everyday DropRecipesQuickView on Recent tab (lazy-loads history from disk).
        let controller2 = DropRecipesWindowController(
            store: store2,
            session: session2,
            historyStore: history2,
            onOpenSettings: {}
        )
        let runnerSize = CGSize(width: 420, height: 520)
        let (recentWin, recentHost) = hostOffscreen(controller2.makeRootView(initialTab: .recent), size: runnerSize)
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(25))
            recentHost.layoutSubtreeIfNeeded()
            recentWin.displayIfNeeded()
            if history2.isLoaded { break }
        }
        try await settle(recentHost, in: recentWin)

        XCTAssertEqual(history2.batches.count, 1)
        let persistedBatch = try XCTUnwrap(history2.batches.first)
        XCTAssertEqual(persistedBatch.recipe.maxEdge, 1200, "persisted batch keeps immutable recipe snapshot")
        XCTAssertEqual(persistedBatch.recipe.outputFormat, .jpeg)
        XCTAssertEqual(persistedBatch.recipe.suffix, "-web")
        XCTAssertEqual(persistedBatch.succeededCount, 1)
        XCTAssertEqual(persistedBatch.failedCount, 3)
        XCTAssertEqual(persistedBatch.skippedCount, 1)

        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_HISTORY_SHOT_DIR"] {
            try capture(hosting: recentHost, to: URL(fileURLWithPath: shotDir).appendingPathComponent("recent-batches-relaunch.png"))
        }

        // Explicit Preview Retry Failed -> ONLY 1 eligible item (`SourceB/photo.png` -> `photo-web-3.jpg`)!
        let outcome = session2.prepareRetryFailed(for: persistedBatch)
        guard case .staged(let retryPlan, let inspection) = outcome else {
            return XCTFail("expected .staged retry preview, got \(outcome)")
        }
        XCTAssertEqual(inspection.totalFailedCount, 3)
        XCTAssertEqual(inspection.eligibleInputs.count, 1)
        XCTAssertEqual(inspection.eligibleInputs.first?.url.path, photoB.standardizedFileURL.path)
        XCTAssertEqual(inspection.replacedCount, 1)
        XCTAssertEqual(inspection.missingCount, 1)
        XCTAssertEqual(retryPlan.recipe.maxEdge, 1200, "retry uses original immutable recipe snapshot")
        XCTAssertEqual(retryPlan.recipe.outputFormat, .jpeg)
        XCTAssertEqual(retryPlan.recipe.suffix, "-web")
        XCTAssertEqual(retryPlan.items.count, 1)
        XCTAssertEqual(retryPlan.items.first?.outcome, .ready(
            proposedFilename: "photo-web-3.jpg",
            destinationURL: dest.appendingPathComponent("photo-web-3.jpg"),
            collisionRenamed: true
        ))
        XCTAssertEqual(session2.stagedBatch?.retryContext?.excludedReplacedCount, 1)
        XCTAssertEqual(session2.stagedBatch?.retryContext?.excludedMissingCount, 1)

        let (retryWin, retryHost) = hostOffscreen(controller2.makeRootView(initialTab: .run), size: runnerSize)
        try await settle(retryHost, in: retryWin)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_HISTORY_SHOT_DIR"] {
            try capture(hosting: retryHost, to: URL(fileURLWithPath: shotDir).appendingPathComponent("retry-failed-preview.png"))
        }

        // Explicit Run Retry through the same runner!
        let retryTask = try XCTUnwrap(session2.startRun())
        await retryTask.value
        guard case .finished(let retrySummary) = session2.phase else {
            return XCTFail("expected finished retry summary")
        }
        XCTAssertEqual(session2.startedJobCount, 1)
        XCTAssertEqual(retrySummary.succeededCount, 1)
        XCTAssertEqual(retrySummary.failedCount, 0)
        XCTAssertEqual(retrySummary.skippedCount, 0)
        XCTAssertEqual(retrySummary.cancelledCount, 0)
        XCTAssertEqual(retrySummary.succeededURLs.map(\.lastPathComponent), ["photo-web-3.jpg"])
        XCTAssertEqual(history2.batches.count, 2)

        // Decode photo-web-3.jpg -> proves SourceB/photo.png (1800x1800 -> 1200x1200 JPEG) ran!
        let out3 = dest.appendingPathComponent("photo-web-3.jpg")
        let info3 = try decodeImageInfo(out3)
        XCTAssertEqual(info3.utType, UTType.jpeg.identifier)
        XCTAssertEqual(info3.width, 1200)
        XCTAssertEqual(info3.height, 1200)

        // Preexisting bytes, earlier output photo-web-2.jpg, and source hashes are ALL untouched!
        XCTAssertEqual(try Data(contentsOf: preexisting), preexistingBytes)
        XCTAssertEqual(try sha256(out2), out2HashBefore)
        let info2 = try decodeImageInfo(out2)
        XCTAssertEqual(info2.width, 1200)
        XCTAssertEqual(info2.height, 600)
        for (file, expectedHash) in sourceHashesBefore {
            XCTAssertEqual(try sha256(file), expectedHash)
        }
        let dirListing = try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()
        XCTAssertEqual(dirListing, ["photo-web-2.jpg", "photo-web-3.jpg", "photo-web.jpg"])

        // Safe Reveal: valid output reveals cleanly; replaced output & missing output are refused!
        let retryBatch = try XCTUnwrap(history2.batches.first)
        let okReveal = session2.revealBatchOutputs(retryBatch)
        XCTAssertEqual(okReveal.verifiedURLs.map(\.lastPathComponent), ["photo-web-3.jpg"])
        XCTAssertEqual(revealedBatches.count, 1)
        XCTAssertNil(session2.actionNotice)

        // Swap photo-web-2.jpg with a same-path impostor -> Reveal MUST refuse it!
        try FileManager.default.removeItem(at: out2)
        try writeImage(to: out2, width: 200, height: 200, type: .jpeg, color: .systemPink)
        let impostorReveal = session2.revealBatchOutputs(persistedBatch)
        XCTAssertEqual(impostorReveal.verifiedURLs, [], "impostor output must never be revealed")
        XCTAssertEqual(impostorReveal.replacedCount, 1)
        XCTAssertEqual(revealedBatches.count, 1, "revealOutputs callback must NOT be invoked for impostor")
        XCTAssertNotNil(session2.actionNotice)

        // Delete photo-web-3.jpg -> Reveal MUST distinguish missing and refuse!
        try FileManager.default.removeItem(at: out3)
        let missingReveal = session2.revealBatchOutputs(retryBatch)
        XCTAssertEqual(missingReveal.verifiedURLs, [])
        XCTAssertEqual(missingReveal.missingCount, 1)
        XCTAssertEqual(revealedBatches.count, 1)
        XCTAssertNotNil(session2.actionNotice)

        // Clear individual & clear all history MUST NOT delete any files on disk!
        await session2.deleteHistoryBatch(id: retryBatch.id)
        XCTAssertEqual(history2.batches.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: preexisting.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: out2.path))

        await session2.clearAllHistory()
        XCTAssertTrue(history2.batches.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: preexisting.path))
        XCTAssertEqual(try Data(contentsOf: preexisting), preexistingBytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out2.path))

        let history3 = DropRecipeHistoryStore(fileURL: historyFile)
        await history3.ensureLoaded()
        XCTAssertTrue(history3.batches.isEmpty)
    }

    // MARK: - 2. Cancelled batch never treats cancelled untouched files as failed or retries them

    func testCancelledBatchNeverTreatsCancelledAsFailedAndRefusesRetry() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        let historyFile = root.appendingPathComponent("history.v1.json")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let f1 = root.appendingPathComponent("a.png")
        let f2 = root.appendingPathComponent("b.png")
        let f3 = root.appendingPathComponent("c.png")
        try writeImage(to: f1, width: 1000, height: 600, type: .png, color: .systemBlue)
        try writeImage(to: f2, width: 1000, height: 600, type: .png, color: .systemGreen)
        try writeImage(to: f3, width: 1000, height: 600, type: .png, color: .systemOrange)

        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        let history = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles([f1, f2, f3])

        let reachedTwo = BroadcastGate()
        let gate = BroadcastGate()
        let task = try XCTUnwrap(session.startRun(beforeEachItem: { item in
            if item.sourceName == "b.png" {
                reachedTwo.open()
                gate.wait()
            }
        }))
        await reachedTwo.waitAsync()
        session.cancelRun()
        gate.open()
        await task.value

        XCTAssertEqual(history.batches.count, 1)
        let batch = try XCTUnwrap(history.batches.first)
        XCTAssertTrue(batch.wasCancelled)
        XCTAssertEqual(batch.succeededCount, 1)
        XCTAssertEqual(batch.failedCount, 0, "cancelled untouched files must NEVER be counted as failed")
        XCTAssertEqual(batch.cancelledCount, 2)
        await session.ensureDraftLoaded()
        XCTAssertEqual(session.prepareRetryFailed(for: batch), .noFailedItems, "cancelled batch with 0 failed files must not stage a retry")

        // Verify pt-PT Recent Batches rendering & optional screenshot.
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_HISTORY_SHOT_DIR"] {
            L10n.applyOverride("pt-PT")
            defer { L10n.applyOverride(nil) }
            let controller = DropRecipesWindowController(store: store, session: session, historyStore: history, onOpenSettings: {})
            let (win, host) = hostOffscreen(controller.makeRootView(initialTab: .recent), size: CGSize(width: 420, height: 520))
            try await settle(host, in: win)
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir).appendingPathComponent("recent-batches-cancelled-pt.png"))
        }
    }

    // MARK: - 3. Malformed JSON, unknown schema, symlink target, partial corruption, and bounded retention

    func testMalformedUnknownSchemaSymlinkAndBoundedHistoryFailSafely() async throws {
        let root = try makeFolder()

        // Corrupt JSON fails safely.
        let corruptURL = root.appendingPathComponent("corrupt.json")
        try Data("{broken json".utf8).write(to: corruptURL)
        let corruptStore = DropRecipeHistoryStore(fileURL: corruptURL)
        await corruptStore.ensureLoaded()
        XCTAssertTrue(corruptStore.batches.isEmpty)
        XCTAssertNotNil(corruptStore.loadWarning)

        // Unknown schema fails safely.
        let badSchemaURL = root.appendingPathComponent("schema99.json")
        try Data(#"{"schemaVersion":99,"batches":[]}"#.utf8).write(to: badSchemaURL)
        let badSchemaStore = DropRecipeHistoryStore(fileURL: badSchemaURL)
        await badSchemaStore.ensureLoaded()
        XCTAssertTrue(badSchemaStore.batches.isEmpty)
        XCTAssertNotNil(badSchemaStore.loadWarning)

        // Symlink history file is refused.
        let realTarget = root.appendingPathComponent("real.json")
        try Data(#"{"schemaVersion":1,"batches":[]}"#.utf8).write(to: realTarget)
        let symlinkURL = root.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: realTarget)
        let symStore = DropRecipeHistoryStore(fileURL: symlinkURL)
        await symStore.ensureLoaded()
        XCTAssertTrue(symStore.batches.isEmpty)
        XCTAssertNotNil(symStore.loadWarning)

        // Partial corruption keeps valid entries and sets warning.
        let validRecord = DropRecipeBatchRecord(
            recipe: DropRecipe(name: "Valid", maxEdge: 1200, outputFormat: .jpeg, quality: 0.85, suffix: "-ok", destinationPath: root.path),
            reports: [],
            wasCancelled: false
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let validJSON = String(data: try enc.encode(validRecord), encoding: .utf8)!
        let partialURL = root.appendingPathComponent("partial.json")
        let partialPayload = #"{"schemaVersion":1,"batches":["# + validJSON + #",{"id":"bad","recipe":123}]}"#
        try Data(partialPayload.utf8).write(to: partialURL)
        let partialStore = DropRecipeHistoryStore(fileURL: partialURL)
        await partialStore.ensureLoaded()
        XCTAssertEqual(partialStore.batches.count, 1)
        XCTAssertEqual(partialStore.batches.first?.recipe.name, "Valid")
        XCTAssertNotNil(partialStore.loadWarning)

        // Bounded retention caps at maxBatches (20), newest-first.
        let boundedURL = root.appendingPathComponent("bounded.json")
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        let records = (0..<25).map { i in
            DropRecipeBatchRecord(
                finishedAt: baseDate.addingTimeInterval(Double(i) * 60),
                recipe: DropRecipe(name: "Batch \(i)", maxEdge: 1200, outputFormat: .jpeg, quality: 0.85, suffix: "-b", destinationPath: root.path),
                reports: [],
                wasCancelled: false
            )
        }
        try enc.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: records)).write(to: boundedURL)

        let reloaded = DropRecipeHistoryStore(fileURL: boundedURL)
        await reloaded.ensureLoaded()
        XCTAssertEqual(reloaded.batches.count, DropRecipeHistoryStore.maxBatches)
        XCTAssertEqual(reloaded.batches.first?.recipe.name, "Batch 24")
    }

    // MARK: - 4. Real two-process full app restart in an isolated profile (zero activation/focus)

    func testRealTwoProcessFullRestartInIsolatedProfile() throws {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("DroppyApp executable not built alongside test bundle at \(executable.path)")
        }

        let root = try makeFolder()
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let srcB = root.appendingPathComponent("SourceB", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let photoA = srcA.appendingPathComponent("photo.png")
        let photoB = srcB.appendingPathComponent("photo.png")
        let impostorSrc = srcA.appendingPathComponent("impostor.png")
        let note = srcA.appendingPathComponent("note.txt")
        let preexisting = dest.appendingPathComponent("photo-web.jpg")
        let preexistingBytes = Data("PREEXISTING-TWO-PROCESS-BYTES".utf8)

        try writeImage(to: photoA, width: 2400, height: 1200, type: .png, color: .systemBlue)
        try writeImage(to: photoB, width: 1800, height: 1800, type: .png, color: .systemGreen)
        try writeImage(to: impostorSrc, width: 1000, height: 800, type: .png, color: .systemPurple)
        try Data("skip".utf8).write(to: note)
        try preexistingBytes.write(to: preexisting)

        let hashA = try sha256(photoA)
        let hashB = try sha256(photoB)

        // Process 1: run initial batch with deterministic recoverable failure and persist history.
        let status1 = try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "phase1", root.path])
        XCTAssertEqual(status1, 0, "phase1 isolated process must exit cleanly")
        let p1 = try readJSONDict(root.appendingPathComponent("phase1.json"))
        let pid1 = try XCTUnwrap(p1["pid"] as? Int)
        XCTAssertEqual(p1["appIsActive"] as? Bool, false)
        XCTAssertEqual(p1["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(p1["succeeded"] as? Int, 1)
        XCTAssertEqual(p1["failed"] as? Int, 2)
        XCTAssertEqual(p1["skipped"] as? Int, 1)
        XCTAssertEqual(p1["historyCount"] as? Int, 1)
        XCTAssertEqual(p1["succeededNames"] as? [String], ["photo-web-2.jpg"])

        // Between processes: replace impostor.png at the exact same path!
        try FileManager.default.removeItem(at: impostorSrc)
        try writeImage(to: impostorSrc, width: 500, height: 500, type: .png, color: .systemRed)

        // Process 2: brand-new OS process reading persisted Recent Batches from disk!
        let status2 = try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "phase2", root.path])
        XCTAssertEqual(status2, 0, "phase2 isolated relaunch process must exit cleanly")
        let p2 = try readJSONDict(root.appendingPathComponent("phase2.json"))
        let pid2 = try XCTUnwrap(p2["pid"] as? Int)
        XCTAssertNotEqual(pid1, pid2, "must prove real full process restart with distinct PIDs")
        XCTAssertEqual(p2["appIsActive"] as? Bool, false)
        XCTAssertEqual(p2["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(p2["autoStartedJobsOnLaunch"] as? Int, 0)
        XCTAssertEqual(p2["initialPhaseIsIdle"] as? Bool, true)
        XCTAssertEqual(p2["stagedRetryCount"] as? Int, 1)
        XCTAssertEqual(p2["excludedReplacedCount"] as? Int, 1)
        XCTAssertEqual(p2["proposedRetryNames"] as? [String], ["photo-web-3.jpg"])
        XCTAssertEqual(p2["retrySucceeded"] as? Int, 1)
        XCTAssertEqual(p2["retryFailed"] as? Int, 0)
        XCTAssertEqual(p2["retrySucceededNames"] as? [String], ["photo-web-3.jpg"])
        XCTAssertEqual(p2["finalHistoryCount"] as? Int, 2)
        XCTAssertEqual(p2["revealVerifiedCount"] as? Int, 1)

        // Verify decoded outputs, preexisting bytes, and source hashes on disk.
        XCTAssertEqual(try Data(contentsOf: preexisting), preexistingBytes)
        let info2 = try decodeImageInfo(dest.appendingPathComponent("photo-web-2.jpg"))
        XCTAssertEqual(info2.width, 1200)
        XCTAssertEqual(info2.height, 600)
        let info3 = try decodeImageInfo(dest.appendingPathComponent("photo-web-3.jpg"))
        XCTAssertEqual(info3.utType, UTType.jpeg.identifier)
        XCTAssertEqual(info3.width, 1200)
        XCTAssertEqual(info3.height, 1200)
        XCTAssertEqual(try sha256(photoA), hashA)
        XCTAssertEqual(try sha256(photoB), hashB)
        print("DROP_RECIPES_TWO_PROCESS_RESTART pid1=\(pid1) pid2=\(pid2) menuFSChecks1=0 menuFSChecks2=0 stagedRetry=1 excludedReplaced=1 outputs=photo-web-2.jpg,photo-web-3.jpg")
    }

    // MARK: - Helpers

    private final class BroadcastGate: @unchecked Sendable {
        private let cond = NSCondition()
        private var isOpen = false

        func open() {
            cond.lock()
            isOpen = true
            cond.broadcast()
            cond.unlock()
        }

        func wait() {
            cond.lock()
            while !isOpen { cond.wait() }
            cond.unlock()
        }

        func waitAsync() async {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    self.wait()
                    c.resume()
                }
            }
        }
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
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private func readJSONDict(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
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
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(30))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeHistory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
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
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            XCTFail("failed to create fixture image at \(url.path)")
            return
        }
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func decodeImageInfo(_ url: URL) throws -> (width: Int, height: Int, utType: String) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), "unreadable output \(url.lastPathComponent)")
        let utType = try XCTUnwrap(CGImageSourceGetType(source) as String?)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height, utType)
    }

    private func sha256(_ url: URL) throws -> String {
        let digest = SHA256.hash(data: try Data(contentsOf: url))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func capture(hosting: NSView, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: url, options: .atomic)
    }
}
