import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// End-to-end verification for truthful interrupted-batch recovery:
/// 1. Real isolated OS process stop between files (`_exit(0)` after item 1
///    receipt, before item 2) + relaunch: durable output verified, replaced
///    remaining source refused, only verified remaining file previewed & run.
/// 2. Real isolated OS process stop at the publish-before-receipt boundary
///    (`_exit(0)` after atomic `link(2)` publish of item 2, before receipt):
///    published file stays intact on disk, item 2 is marked `.unconfirmed`
///    (never claimed saved, never adopted into Reveal, never implicitly re-run),
///    and only `.notAttempted` item 3 is staged & executed.
/// 3. Moved/missing destination refused (no silent relink), strict separation
///    between Remaining vs Retry Failed, Clear never deletes files, legacy v1
///    history reads unchanged.
/// 4. Explicit persistence failure surfacing + zero menu-bar popup render I/O +
///    same-size (`420x520`) hosted native UI captures (`en` and `pt-PT`).
@MainActor
final class DropRecipeInterruptedTests: XCTestCase {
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

    // MARK: - 1. Real process stop between files + replaced source refusal + relaunch recovery

    func testRealProcessStopBetweenFilesAndRelaunchRecoversOnlyVerifiedRemainder() throws {
        let executable = try builtExecutable()
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let alpha = srcA.appendingPathComponent("alpha.png")
        let beta = srcA.appendingPathComponent("beta.png")
        let gamma = srcA.appendingPathComponent("gamma.png")
        try writeImage(to: alpha, width: 2000, height: 1000, type: .png, color: .systemBlue)
        try writeImage(to: beta, width: 1600, height: 1600, type: .png, color: .systemGreen)
        try writeImage(to: gamma, width: 1200, height: 800, type: .png, color: .systemOrange)

        let alphaHashBefore = try sha256(alpha)
        let gammaHashBefore = try sha256(gamma)

        // Process 1: commits alpha's durable receipt, then stops via _exit(0) before beta.
        let status1 = try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "interrupt-between", root.path])
        XCTAssertEqual(status1, 0)
        let stopInfo = try readJSONDict(root.appendingPathComponent("interrupt-between.json"))
        let pid1 = try XCTUnwrap(stopInfo["pid"] as? Int)
        XCTAssertEqual(stopInfo["stoppedBefore"] as? String, "beta.png")

        let alphaOut = dest.appendingPathComponent("alpha-web.jpg")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), ["alpha-web.jpg"])
        let alphaOutHash = try sha256(alphaOut)

        // Between processes: replace beta.png with a same-path impostor!
        try FileManager.default.removeItem(at: beta)
        try writeImage(to: beta, width: 500, height: 500, type: .png, color: .systemRed)

        // Process 2: brand-new OS process loads interrupted batch, runs ONLY verified gamma.png.
        let status2 = try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "recover-between", root.path])
        XCTAssertEqual(status2, 0)
        let rec = try readJSONDict(root.appendingPathComponent("recover-between.json"))
        let pid2 = try XCTUnwrap(rec["pid"] as? Int)
        XCTAssertNotEqual(pid1, pid2)
        XCTAssertEqual(rec["appIsActive"] as? Bool, false)
        XCTAssertEqual(rec["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(rec["historyLoadedOnMenuOpen"] as? Bool, false)
        XCTAssertEqual(rec["autoStartedJobsOnLaunch"] as? Int, 0)
        XCTAssertEqual(rec["outputsBeforeUserAction"] as? [String], ["alpha-web.jpg"])
        XCTAssertEqual(rec["loadedInterrupted"] as? Bool, true)
        XCTAssertEqual(rec["loadedSucceededCount"] as? Int, 1)
        XCTAssertEqual(rec["loadedNotAttemptedCount"] as? Int, 2)
        XCTAssertEqual(rec["loadedUnconfirmedCount"] as? Int, 0)
        XCTAssertEqual(rec["revealVerifiedBeforeRemainder"] as? [String], ["alpha-web.jpg"])
        XCTAssertEqual(rec["stagedRemainderSources"] as? [String], ["gamma.png"], "replaced beta.png must be refused")
        XCTAssertEqual(rec["excludedNotAttemptedCount"] as? Int, 1)
        XCTAssertEqual(rec["remainderSucceededNames"] as? [String], ["gamma-web.jpg"])
        XCTAssertEqual(rec["remainderFailedCount"] as? Int, 0)

        // Verify exact outputs, decoded dimensions, untouched existing output & source hashes.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), ["alpha-web.jpg", "gamma-web.jpg"])
        XCTAssertEqual(try sha256(alphaOut), alphaOutHash)
        XCTAssertEqual(try sha256(alpha), alphaHashBefore)
        XCTAssertEqual(try sha256(gamma), gammaHashBefore)
        let gammaInfo = try decodeImageInfo(dest.appendingPathComponent("gamma-web.jpg"))
        XCTAssertEqual(gammaInfo.utType, UTType.jpeg.identifier)
        XCTAssertEqual(gammaInfo.width, 1000)
        XCTAssertEqual(gammaInfo.height, 667)
        print("DROP_RECIPES_INTERRUPT_BETWEEN pid1=\(pid1) pid2=\(pid2) menuFSChecks=0 staged=gamma.png excludedReplaced=1")
    }

    // MARK: - 2. Real process stop at publish-before-receipt boundary

    func testRealProcessStopAtPublishBeforeReceiptBoundaryKeepsOutputIntactAndExcludesAmbiguousItem() throws {
        let executable = try builtExecutable()
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let skipDir = root.appendingPathComponent("Skipped", isDirectory: true)
        let deferredDir = root.appendingPathComponent("Deferred", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: skipDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deferredDir, withIntermediateDirectories: true)
        let skipped = try (0..<DropRecipeHistoryStore.maxReportsPerBatch).map { index in
            let file = skipDir.appendingPathComponent("\(index).txt")
            try Data("not an image".utf8).write(to: file)
            return file
        }

        let alpha = srcA.appendingPathComponent("alpha.png")
        let beta = srcA.appendingPathComponent("beta.png")
        let gamma = srcA.appendingPathComponent("gamma.png")
        let failed = srcA.appendingPathComponent("failed.png")
        try writeImage(to: alpha, width: 2000, height: 1000, type: .png, color: .systemBlue)
        try writeImage(to: beta, width: 1600, height: 1600, type: .png, color: .systemGreen)
        try writeImage(to: gamma, width: 1200, height: 800, type: .png, color: .systemPurple)
        try Data("not a decodable PNG".utf8).write(to: failed)
        let sample = root.appendingPathComponent("tiny.png")
        try writeImage(to: sample, width: 16, height: 16, type: .png, color: .systemBlue)
        let sourceData = try Data(contentsOf: sample)
        let deferred = try (0..<(DropRecipeHistoryStore.maxReportsPerBatch - 3)).map { index in
            let file = deferredDir.appendingPathComponent("deferred-\(index).png")
            try sourceData.write(to: file)
            return file
        }

        let hashesBefore = try Dictionary(uniqueKeysWithValues: (skipped + [alpha, failed, beta, gamma] + deferred).map { ($0, try sha256($0)) })

        // Process 1: commits alpha receipt, publishes beta-web.jpg, then stops BEFORE writing beta's receipt!
        let status1 = try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "interrupt-publish", root.path])
        XCTAssertEqual(status1, 0)
        let stopInfo = try readJSONDict(root.appendingPathComponent("interrupt-publish.json"))
        let pid1 = try XCTUnwrap(stopInfo["pid"] as? Int)
        XCTAssertEqual(stopInfo["publishedBeforeStop"] as? String, "beta-web.jpg")

        let alphaOut = dest.appendingPathComponent("alpha-web.jpg")
        let betaOut = dest.appendingPathComponent("beta-web.jpg")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), ["alpha-web.jpg", "beta-web.jpg"])
        let alphaOutHash = try sha256(alphaOut)
        let betaOutHash = try sha256(betaOut)

        // Process 2: relaunches fresh!
        // - Must NOT claim beta succeeded or adopt beta-web.jpg into Reveal.
        // - Must NOT offer or run beta in Preview Remaining (beta is `.unconfirmed`).
        // - Must leave beta-web.jpg completely intact on disk.
        // - Must stage and run ONLY `.notAttempted` gamma.png -> gamma-web.jpg!
        let status2 = try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "recover-publish", root.path])
        XCTAssertEqual(status2, 0)
        let rec = try readJSONDict(root.appendingPathComponent("recover-publish.json"))
        let pid2 = try XCTUnwrap(rec["pid"] as? Int)
        XCTAssertNotEqual(pid1, pid2)
        XCTAssertEqual(rec["appIsActive"] as? Bool, false)
        XCTAssertEqual(rec["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(rec["historyLoadedOnMenuOpen"] as? Bool, false)
        XCTAssertEqual(rec["autoStartedJobsOnLaunch"] as? Int, 0)
        XCTAssertEqual(rec["outputsBeforeUserAction"] as? [String], ["alpha-web.jpg", "beta-web.jpg"])
        XCTAssertEqual(rec["loadedInterrupted"] as? Bool, true)
        XCTAssertEqual(rec["loadedSucceededCount"] as? Int, 1)
        XCTAssertEqual(rec["loadedNotAttemptedCount"] as? Int, 1)
        XCTAssertEqual(rec["loadedUnconfirmedCount"] as? Int, 1)
        XCTAssertEqual(rec["loadedReports"] as? [String], ["alpha.png", "failed.png", "beta.png", "gamma.png"])
        XCTAssertEqual(rec["loadedFailedCount"] as? Int, 1)
        XCTAssertEqual(rec["loadedTotalCount"] as? Int, hashesBefore.count - deferred.count)
        XCTAssertEqual(rec["summarizedSkipCount"] as? Int, skipped.count)
        XCTAssertEqual(rec["unapprovedReadyCount"] as? Int, deferred.count)
        XCTAssertEqual(rec["stagedFilesOnLaunch"] as? Int, 0)
        XCTAssertEqual(rec["stagedRetrySources"] as? [String], ["failed.png"])
        XCTAssertEqual(rec["jobsBeforeApproval"] as? Int, 0)
        XCTAssertEqual(rec["revealVerifiedBeforeRemainder"] as? [String], ["alpha-web.jpg"],
                       "must never infer or adopt beta-web.jpg without a durable receipt")
        XCTAssertEqual(rec["stagedRemainderSources"] as? [String], ["gamma.png"],
                       "ambiguous unconfirmed beta.png must be excluded from remaining preview")
        XCTAssertEqual(rec["unconfirmedNames"] as? [String], ["beta.png"])
        XCTAssertEqual(rec["archivedUnconfirmedNames"] as? [String], ["beta.png"])
        XCTAssertEqual(rec["archivedSummarizedSkipCount"] as? Int, skipped.count)
        XCTAssertEqual(rec["archivedUnapprovedReadyCount"] as? Int, deferred.count)
        XCTAssertEqual(rec["remainderSucceededNames"] as? [String], ["gamma-web.jpg"])

        // Prove zero overwrites, zero deletion of beta-web.jpg, and untouched source hashes!
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(),
                       ["alpha-web.jpg", "beta-web.jpg", "gamma-web.jpg"])
        XCTAssertEqual(try sha256(alphaOut), alphaOutHash)
        XCTAssertEqual(try sha256(betaOut), betaOutHash, "published-before-receipt output must stay byte-for-byte intact")
        for (src, h) in hashesBefore {
            XCTAssertEqual(try sha256(src), h)
        }
        print("DROP_RECIPES_PUBLISH_BOUNDARY pid1=\(pid1) pid2=\(pid2) summarizedSkips=\(skipped.count) approvedReports=4 unapprovedNotRecovered=\(deferred.count) menuFSChecks=0 revealed=alpha-web.jpg unconfirmed=beta.png retryPreview=failed.png remainingPreview=gamma.png sourceHashesUnchanged=YES")
    }

    // MARK: - 3. Refused moved destination, Remaining vs Retry Failed separation, Clear preserves files, Legacy v1 load

    func testMovedDestinationRefusedRemainingSeparateFromFailedRetryClearPreservesFilesAndLegacyV1Loads() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("Src", isDirectory: true)
        let dest = root.appendingPathComponent("Dest", isDirectory: true)
        let historyFile = root.appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let alpha = src.appendingPathComponent("alpha.png")
        let beta = src.appendingPathComponent("beta.png")
        let gamma = src.appendingPathComponent("gamma.png")
        try writeImage(to: alpha, width: 1200, height: 800, type: .png, color: .systemBlue)
        try writeImage(to: beta, width: 1200, height: 800, type: .png, color: .systemGreen)
        try writeImage(to: gamma, width: 1200, height: 800, type: .png, color: .systemOrange)

        let alphaOut = dest.appendingPathComponent("alpha-web.jpg")
        let betaOut = dest.appendingPathComponent("beta-web.jpg")
        try writeImage(to: alphaOut, width: 1000, height: 667, type: .jpeg, color: .systemBlue)
        try writeImage(to: betaOut, width: 1000, height: 667, type: .jpeg, color: .systemGreen)

        let recipe = DropRecipe(name: "Docs Export", maxEdge: 1000, outputFormat: .jpeg, quality: 0.85, suffix: "-web", destinationPath: dest.path)

        // Write a raw v1 legacy JSON record (NO `completionState` field) alongside an `.inProgress` crash record.
        let legacyRecord = """
        {
          "schemaVersion": 1,
          "batches": [
            {
              "id": "\(UUID().uuidString)",
              "finishedAt": "2026-12-05T10:00:00Z",
              "recipe": {
                "id": "\(recipe.id.uuidString)",
                "name": "Legacy Completed",
                "maxEdge": 1000,
                "outputFormat": "JPEG",
                "quality": 0.85,
                "suffix": "-web",
                "destinationPath": "\(dest.path)"
              },
              "reports": [],
              "wasCancelled": false
            }
          ]
        }
        """
        try Data(legacyRecord.utf8).write(to: historyFile)
        let legacyStore = DropRecipeHistoryStore(fileURL: historyFile)
        await legacyStore.ensureLoaded()
        XCTAssertNil(legacyStore.loadWarning)
        XCTAssertEqual(legacyStore.batches.count, 1)
        XCTAssertEqual(legacyStore.batches.first?.recipe.name, "Legacy Completed")
        XCTAssertEqual(legacyStore.batches.first?.completionState, .completed)

        // Now record a simulated in-progress journal record (alpha succeeded, beta inProgress, gamma notAttempted).
        let inProgressBatch = DropRecipeBatchRecord(
            recipe: recipe,
            reports: [
                DropRecipeItemReport(
                    id: UUID(), sourceURL: alpha, sourceName: "alpha.png",
                    sourceIdentity: FileIdentity.current(for: alpha),
                    outputIdentity: FileIdentity.current(for: alphaOut),
                    status: .succeeded(outputURL: alphaOut, width: 1000, height: 667)
                ),
                DropRecipeItemReport(
                    id: UUID(), sourceURL: beta, sourceName: "beta.png",
                    sourceIdentity: FileIdentity.current(for: beta),
                    status: .inProgress
                ),
                DropRecipeItemReport(
                    id: UUID(), sourceURL: gamma, sourceName: "gamma.png",
                    sourceIdentity: FileIdentity.current(for: gamma),
                    status: .notAttempted
                ),
            ],
            wasCancelled: false,
            completionState: .inProgress
        )
        try writeArchive([inProgressBatch] + legacyStore.batches, to: historyFile)

        // Reload as on relaunch -> normalizes `.inProgress` to `.interrupted` with beta = `.unconfirmed`.
        let defaults = TestDefaults.make().defaults
        let recipeStore = DropRecipeStore(defaults: defaults)
        let historyStore = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: recipeStore, historyStore: historyStore, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await historyStore.ensureLoaded()
        XCTAssertEqual(historyStore.batches.count, 2)
        let interrupted = try XCTUnwrap(historyStore.batches.first(where: { $0.id == inProgressBatch.id }))
        let legacy = try XCTUnwrap(historyStore.batches.first(where: { $0.recipe.name == "Legacy Completed" }))
        XCTAssertEqual(interrupted.completionState, .interrupted)
        XCTAssertEqual(interrupted.succeededCount, 1)
        XCTAssertEqual(interrupted.unconfirmedCount, 1)
        XCTAssertEqual(interrupted.notAttemptedCount, 1)

        // Strict separation: Retry Failed refuses interrupted batch with 0 actual `.failed` items;
        // Preview Remaining refuses `.completed` legacy batch!
        XCTAssertEqual(session.prepareRetryFailed(for: interrupted), .noFailedItems)
        XCTAssertEqual(session.prepareRunRemaining(for: legacy), .notInterrupted)

        // Moved/missing destination is REFUSED (never silently relinked)!
        let movedDest = root.appendingPathComponent("DestMoved", isDirectory: true)
        try FileManager.default.moveItem(at: dest, to: movedDest)
        let movedOutcome = session.prepareRunRemaining(for: interrupted)
        guard case .invalidDestination(let destInsp) = movedOutcome else {
            return XCTFail("expected .invalidDestination when destination was moved, got \(movedOutcome)")
        }
        XCTAssertTrue(destInsp.destinationIssues.contains(.destinationNotDirectory))
        XCTAssertNotNil(session.actionNotice)

        // Restore destination and verify Clear removes record ONLY without deleting any files!
        try FileManager.default.moveItem(at: movedDest, to: dest)
        let identified = DropRecipeBatchRecord(
            recipe: interrupted.recipe, reports: interrupted.reports, wasCancelled: false,
            completionState: .interrupted, destinationIdentity: try XCTUnwrap(FileIdentity.current(for: dest))
        )
        guard case .staged = session.prepareRunRemaining(for: identified) else {
            return XCTFail("a matching destination must allow the verified remainder")
        }
        try FileManager.default.moveItem(at: dest, to: movedDest)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        guard case .invalidDestination(let replaced) = session.prepareRunRemaining(for: identified) else {
            return XCTFail("a different directory at the same path must not be accepted")
        }
        XCTAssertEqual(replaced.destinationIssues, [.destinationIdentityUnverified])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        try FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: movedDest, to: dest)
        guard case .invalidDestination(let legacyDestination) = session.prepareRunRemaining(for: interrupted) else {
            return XCTFail("legacy interrupted records without a destination identity require manual restaging")
        }
        XCTAssertEqual(legacyDestination.destinationIssues, [.destinationIdentityUnverified])

        await session.deleteHistoryBatch(id: interrupted.id)
        XCTAssertFalse(historyStore.batches.contains(where: { $0.id == interrupted.id }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: alphaOut.path), "clear must never delete saved outputs")
        XCTAssertTrue(FileManager.default.fileExists(atPath: betaOut.path), "clear must never delete unconfirmed files")
    }

    func testStopAfterFinalHandoffKeepsOneCompletedBatchAndClearCannotResurrectIt() throws {
        let executable = try builtExecutable()
        let root = try makeFolder()
        let src = root.appendingPathComponent("SourceA", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        for folder in [src, dest] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let input = src.appendingPathComponent("alpha.png")
        try writeImage(to: input, width: 96, height: 64, type: .png, color: .systemBlue)
        let sourceHash = try sha256(input)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "interrupt-after-handoff", root.path]), 0)
        let firstPID = try String(contentsOf: root.appendingPathComponent("handoff.pid"), encoding: .utf8)
        let journalURL = root.appendingPathComponent("ApplicationSupport/DropRecipes/recent-batches.v1.json.active")
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalURL.path), "stop must precede journal retirement")
        let output = dest.appendingPathComponent("alpha-web.jpg")
        let outputHash = try sha256(output)
        XCTAssertEqual(try decodeImageInfo(output).utType, UTType.jpeg.identifier)

        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "recover-after-handoff", root.path]), 0)
        let secondPID = try String(contentsOf: root.appendingPathComponent("handoff-recovered.pid"), encoding: .utf8)
        XCTAssertNotEqual(firstPID, secondPID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalURL.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["alpha-web.jpg"])
        XCTAssertEqual(try sha256(input), sourceHash)
        XCTAssertEqual(try sha256(output), outputHash)
        print("DROP_RECIPES_HANDOFF pid1=\(firstPID) pid2=\(secondPID) deduplicated=YES cleared=YES")
    }

    func testLegacyPrefixJournalWithTornReceiptPreservesKnownStatesAndUnknownCount() async throws {
        let root = try makeFolder()
        let url = root.appendingPathComponent("recent-batches.v1.json")
        let storage = DropRecipeHistoryStorage(fileURL: url)
        let limit = DropRecipeHistoryStore.maxReportsPerBatch
        let reports = (0..<limit).map { index in
            DropRecipeItemReport(id: UUID(), sourceURL: root.appendingPathComponent("\(index).png"),
                                 sourceName: "\(index).png", status: index == 0 ? .skipped(reason: "Legacy skip") : .notAttempted)
        }
        let record = DropRecipeBatchRecord(recipe: DropRecipe(name: "Large batch", destinationPath: root.path),
                                           reports: reports, wasCancelled: false, completionState: .inProgress,
                                           inputCount: limit + 2)
        struct LegacyHeader: Encodable {
            let version = 1
            let batch: DropRecipeBatchRecord
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(LegacyHeader(batch: record))
        let checkpoints = [
            "",
            #"{"index":1,"status":{"kind":"inProgress"}}"#,
            #"{"index":1,"status":{"kind":"failed","reason":"Disposable failure"}}"#,
            #"{"index":2,"status":{"kind":"inProgress"}}"#,
            #"{"index":2,"status":{"kind":"success"#,
        ]
        data.append(Data(checkpoints.joined(separator: "\n").utf8))
        try data.write(to: storage.journalURL)

        let recovered = DropRecipeHistoryStore(fileURL: url)
        await recovered.ensureLoaded()
        let batch = try XCTUnwrap(recovered.batches.first)
        XCTAssertEqual(batch.failedCount, 1)
        XCTAssertEqual(batch.unconfirmedCount, 1)
        XCTAssertEqual(batch.notAttemptedCount, limit - 3)
        XCTAssertEqual(batch.skippedCount, 1)
        XCTAssertEqual(batch.summarizedSkipCount, 0)
        XCTAssertEqual(batch.unknownReportCount, 2)
        XCTAssertNotNil(recovered.loadWarning)

        // A malformed complete event is not a torn final append. Fail closed
        // instead of offering any potentially ambiguous files for recovery.
        let corrupt = try FileHandle(forWritingTo: storage.journalURL)
        _ = try corrupt.seekToEnd()
        try corrupt.write(contentsOf: Data("\n".utf8))
        try corrupt.close()
        let invalid = DropRecipeHistoryStore(fileURL: url)
        await invalid.ensureLoaded()
        XCTAssertTrue(invalid.batches.isEmpty)
        XCTAssertNotNil(invalid.loadWarning)
        await invalid.clearAll()
        XCTAssertNil(invalid.persistenceError)
        XCTAssertNil(invalid.loadWarning)
    }

    func testReceiptWriteFailureStopsBeforeAnotherOutput() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let files = [root.appendingPathComponent("one.png"), root.appendingPathComponent("two.png")]
        for file in files {
            try writeImage(to: file, width: 64, height: 64, type: .png, color: .systemBlue)
        }
        let url = root.appendingPathComponent("recent-batches.v1.json")
        let history = DropRecipeHistoryStore(fileURL: url)
        let recipeStore = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let session = DropRecipeSession(store: recipeStore, historyStore: history, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles(files)
        let journal = history.storage.journalURL
        let originalJournal = root.appendingPathComponent("original.active")
        let task = try XCTUnwrap(session.startRun(afterPublishBeforeReceipt: { _, _ in
            // Replace the append target without making the valid prefix unreadable on restart.
            do {
                try FileManager.default.moveItem(at: journal, to: originalJournal)
                try FileManager.default.copyItem(at: originalJournal, to: journal)
            } catch {
                XCTFail("could not replace the disposable journal: \(error)")
            }
        }))
        await task.value
        XCTAssertNotNil(history.runError)
        XCTAssertEqual(try sha256(journal), try sha256(originalJournal))
        XCTAssertEqual(session.phase.finishedSummary?.notAttemptedCount, 1)
        XCTAssertEqual(session.phase.finishedSummary?.unconfirmedCount, 1)
        XCTAssertEqual(session.revealSucceededOutputs()?.verifiedURLs, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["one-web.jpg"])
        let reopened = DropRecipeHistoryStore(fileURL: url)
        await reopened.ensureLoaded()
        XCTAssertEqual(reopened.batches.first?.succeededCount, 0)
        XCTAssertEqual(reopened.batches.first?.unconfirmedCount, 1)
        XCTAssertEqual(reopened.batches.first?.notAttemptedCount, 1)
    }

    func testRealTwoProcessSavedDraftKeepsTheLastOf501UntilApproval() throws {
        let executable = try builtExecutable()
        let (root, files, dest) = try makeDraftRestartFixture()
        let sourceHashes = try files.map(sha256)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-save", root.path]), 0)
        let saved = try readJSONDict(root.appendingPathComponent("draft-save.json"))
        XCTAssertEqual(saved["completed"] as? Int, 500)
        XCTAssertEqual(saved["saved"] as? Int, 1)
        let firstOutputs = try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()
        XCTAssertEqual(firstOutputs.count, 500)
        XCTAssertFalse(firstOutputs.contains("file-500-web.jpg"))
        let firstOutput = dest.appendingPathComponent("file-000-web.jpg")
        let firstHash = try sha256(firstOutput)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-resume", root.path]), 0)
        let restored = try readJSONDict(root.appendingPathComponent("draft-resume.json"))
        XCTAssertNotEqual(saved["pid"] as? Int, restored["pid"] as? Int)
        XCTAssertEqual(restored["active"] as? Bool, false)
        XCTAssertEqual(restored["pending"] as? Int, 1)
        XCTAssertEqual(restored["staged"] as? [String], ["file-500.png"])
        XCTAssertEqual(restored["outputsBeforeApproval"] as? [String], firstOutputs)
        XCTAssertEqual(restored["startedBeforeApproval"] as? Int, 0)
        XCTAssertEqual(restored["completed"] as? Int, 1)
        XCTAssertEqual(restored["draftConsumed"] as? Bool, true)
        XCTAssertEqual(restored["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), firstOutputs + ["file-500-web.jpg"])
        XCTAssertEqual(try files.map(sha256), sourceHashes)
        XCTAssertEqual(try sha256(firstOutput), firstHash)
        print("DROP_RECIPES_DRAFT_RESTART first=500 restored=1 approvals=2 sourceHashesUnchanged=YES save_ms=\(saved["saveMs"] ?? "-") open_ms=\(restored["openMs"] ?? "-")")
    }

    func testRealPublishWithoutReceiptFromDraftStaysInRecentAndOutOfDraft() async throws {
        let executable = try builtExecutable()
        let (root, files, dest) = try makeDraftRestartFixture(count: 3)
        let hashes = try files.map(sha256)
        let history = root.appendingPathComponent("ApplicationSupport/DropRecipes/recent-batches.v1.json")
        let storage = DropRecipeHistoryStorage(fileURL: history)
        _ = try await storage.saveDraft(recipe: DropRecipe(name: "Interrupted draft", destinationPath: dest.path),
                                        destinationIdentity: FileIdentity.current(for: dest),
                                        inputs: DropRecipeInput.stage(files), limit: 1, replacing: nil)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-kill-after-publish", root.path]), 0)
        let output = dest.appendingPathComponent("file-000-web.jpg")
        let outputHash = try sha256(output)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-inspect", root.path]), 0)
        let inspected = try readJSONDict(root.appendingPathComponent("draft-inspect.json"))
        XCTAssertEqual(inspected["transferState"] as? String, "owned")
        XCTAssertEqual(inspected["openedTransfer"] as? Bool, false)
        XCTAssertEqual(inspected["unconfirmed"] as? [String], ["file-000.png"])
        XCTAssertEqual(inspected["revealed"] as? [String], [])
        XCTAssertEqual(inspected["staged"] as? [String], files.dropFirst().map(\.lastPathComponent))
        XCTAssertEqual(inspected["outputsBeforeApproval"] as? [String], [output.lastPathComponent])
        XCTAssertEqual(inspected["startedBeforeApproval"] as? Int, 0)
        XCTAssertEqual(try sha256(output), outputHash)
        XCTAssertEqual(try files.map(sha256), hashes)
        print("DROP_RECIPES_DRAFT_PUBLISH unconfirmedInRecent=1 draftRemaining=2 revealed=0 newOutputs=0 sourceHashesUnchanged=YES")
    }

    func testRealStopBeforeTransferLeavesDraftUntouched() throws {
        let executable = try builtExecutable()
        let (root, files, dest) = try makeDraftRestartFixture()
        let hashes = try files.map(sha256)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-kill-before-transfer", root.path]), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["file-000-web.jpg"])
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-inspect", root.path]), 0)
        let inspected = try readJSONDict(root.appendingPathComponent("draft-inspect.json"))
        XCTAssertEqual(inspected["transferState"] as? String, "absent")
        XCTAssertEqual(inspected["pending"] as? Int, 500)
        XCTAssertEqual(inspected["staged"] as? [String], files.dropFirst().map(\.lastPathComponent))
        XCTAssertEqual(inspected["startedBeforeApproval"] as? Int, 0)
        XCTAssertEqual(inspected["outputsBeforeApproval"] as? [String], ["file-000-web.jpg"])
        XCTAssertEqual(inspected["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(try files.map(sha256), hashes)
        print("DROP_RECIPES_TRANSFER_BEFORE pendingDraft=500 transfer=absent newOutputs=0 sourceHashesUnchanged=YES")
    }

    func testRealStopAfterTransferBeforeDraftAdvanceCanBeReopenedRepeatedlyThenApproved() throws {
        let executable = try builtExecutable()
        let (root, files, dest) = try makeDraftRestartFixture()
        let hashes = try files.map(sha256)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-kill-after-transfer", root.path]), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["file-000-web.jpg"])
        var recoveredTransferID: String?
        for round in 1...2 {
            XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-inspect", root.path]), 0)
            let inspected = try readJSONDict(root.appendingPathComponent("draft-inspect.json"))
            recoveredTransferID = inspected["transferBatchID"] as? String
            XCTAssertEqual(inspected["transferState"] as? String, "reviewable", "round \(round)")
            XCTAssertEqual(inspected["transferPending"] as? Int, 1)
            XCTAssertEqual(inspected["transferOverlapsDraft"] as? Bool, true)
            XCTAssertEqual(inspected["pending"] as? Int, 500)
            XCTAssertEqual(inspected["staged"] as? [String], ["file-001.png"])
            XCTAssertEqual(inspected["startedBeforeApproval"] as? Int, 0)
            XCTAssertEqual(inspected["outputsBeforeApproval"] as? [String], ["file-000-web.jpg"])
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["file-000-web.jpg"])
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-approve-transfer", root.path]), 0)
        let approved = try readJSONDict(root.appendingPathComponent("draft-approve-transfer.json"))
        XCTAssertEqual(approved["completed"] as? Int, 1)
        XCTAssertNotNil(recoveredTransferID)
        XCTAssertEqual(approved["transferBatchID"] as? String, recoveredTransferID)
        XCTAssertEqual(approved["completedBatchID"] as? String, recoveredTransferID)
        XCTAssertEqual(approved["draftRemainingAfterApproval"] as? Int, 499)
        XCTAssertEqual(approved["transferAfterApproval"] as? String, "absent")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), ["file-000-web.jpg", "file-001-web.jpg"])
        XCTAssertEqual(try files.map(sha256), hashes)
        print("DROP_RECIPES_TRANSFER_OVERLAP reopenings=2 overlap=YES dedupedDraft=YES approvals=1 newOutputsBeforeApproval=0")
    }

    func testRealStopAfterTransferAndDraftAdvanceBeforeJournalPreservesPartForExplicitApproval() throws {
        let executable = try builtExecutable()
        let (root, files, dest) = try makeDraftRestartFixture()
        let hashes = try files.map(sha256)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-kill-on-approval", root.path]), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["file-000-web.jpg"])
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-inspect", root.path]), 0)
        let inspected = try readJSONDict(root.appendingPathComponent("draft-inspect.json"))
        XCTAssertEqual(inspected["recentCount"] as? Int, 1, "process stopped before creating the second journal")
        XCTAssertEqual(inspected["transferState"] as? String, "reviewable")
        XCTAssertEqual(inspected["transferPending"] as? Int, 1)
        XCTAssertEqual(inspected["transferOverlapsDraft"] as? Bool, false)
        XCTAssertEqual(inspected["pending"] as? Int, 499)
        XCTAssertEqual(inspected["staged"] as? [String], ["file-001.png"])
        XCTAssertEqual(inspected["startedBeforeApproval"] as? Int, 0)
        XCTAssertEqual(inspected["outputsBeforeApproval"] as? [String], ["file-000-web.jpg"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["file-000-web.jpg"])
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-approve-transfer", root.path]), 0)
        let approved = try readJSONDict(root.appendingPathComponent("draft-approve-transfer.json"))
        XCTAssertEqual(approved["completed"] as? Int, 1)
        XCTAssertEqual(approved["transferBatchID"] as? String, inspected["transferBatchID"] as? String)
        XCTAssertEqual(approved["completedBatchID"] as? String, inspected["transferBatchID"] as? String)
        XCTAssertEqual(approved["transferAfterApproval"] as? String, "absent")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), ["file-000-web.jpg", "file-001-web.jpg"])
        XCTAssertEqual(try files.map(sha256), hashes)
        print("DROP_RECIPES_TRANSFER_HANDOFF recoveredPart=1 laterRows=499 outputBeforeApproval=0 duplicateOutputs=0 sourceHashesUnchanged=YES")
    }

    func testRealStopAfterJournalBeforeFirstIntentUsesJournalNotTransfer() throws {
        let executable = try builtExecutable()
        let (root, files, dest) = try makeDraftRestartFixture()
        let hashes = try files.map(sha256)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-kill-after-journal", root.path]), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["file-000-web.jpg"])
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-inspect", root.path]), 0)
        let inspected = try readJSONDict(root.appendingPathComponent("draft-inspect.json"))
        XCTAssertEqual(inspected["transferState"] as? String, "owned")
        XCTAssertEqual(inspected["openedTransfer"] as? Bool, false)
        XCTAssertEqual(inspected["interruptedNotAttempted"] as? [String], ["file-001.png"])
        XCTAssertEqual(inspected["unconfirmed"] as? [String], [])
        XCTAssertEqual(inspected["staged"] as? [String], files.dropFirst(2).map(\.lastPathComponent))
        XCTAssertEqual(inspected["outputsBeforeApproval"] as? [String], ["file-000-web.jpg"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), ["file-000-web.jpg"])
        XCTAssertEqual(try files.map(sha256), hashes)
        print("DROP_RECIPES_TRANSFER_JOURNAL authority=journal notAttempted=1 transferRestaged=NO newOutputs=0")
    }

    func testRealStopAfterFinalArchiveCommitKeepsTransferOwnedAndDoesNotDuplicateBatch() throws {
        let executable = try builtExecutable()
        let (root, files, dest) = try makeDraftRestartFixture()
        let hashes = try files.map(sha256)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-kill-after-handoff", root.path]), 0)
        let firstOutputs = try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()
        XCTAssertEqual(firstOutputs, ["file-000-web.jpg", "file-001-web.jpg"])
        let outputHashes = try firstOutputs.map { try sha256(dest.appendingPathComponent($0)) }
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "draft-inspect", root.path]), 0)
        let inspected = try readJSONDict(root.appendingPathComponent("draft-inspect.json"))
        XCTAssertEqual(inspected["transferState"] as? String, "owned")
        XCTAssertEqual(inspected["openedTransfer"] as? Bool, false)
        XCTAssertEqual(inspected["recentCount"] as? Int, 2)
        XCTAssertTrue((inspected["completedSucceeded"] as? [String] ?? []).contains("file-001.png"))
        XCTAssertEqual(inspected["outputsBeforeApproval"] as? [String], firstOutputs)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), firstOutputs)
        XCTAssertEqual(try firstOutputs.map { try sha256(dest.appendingPathComponent($0)) }, outputHashes)
        XCTAssertEqual(try files.map(sha256), hashes)
        print("DROP_RECIPES_TRANSFER_ARCHIVE authority=archive batches=2 duplicateOutputs=0 previousHashesUnchanged=YES")
    }

    private func makeDraftRestartFixture(count: Int = 501) throws -> (URL, [URL], URL) {
        let root = try makeFolder()
        let src = root.appendingPathComponent("SourceA", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        for dir in [src, dest] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let sample = root.appendingPathComponent("sample.png")
        try writeImage(to: sample, width: 16, height: 16, type: .png, color: .systemGreen)
        let data = try Data(contentsOf: sample)
        let files = try (0..<count).map { index in
            let file = src.appendingPathComponent(String(format: "file-%03d.png", index))
            try data.write(to: file)
            return file
        }
        try Data("skip".utf8).write(to: src.appendingPathComponent("file-010.txt"))
        return (root, files, dest)
    }

    func testFailedTerminalWriteLeavesVerifiedReceiptsRecoverable() async throws {
        let root = try makeFolder()
        let destination = root.appendingPathComponent("Export", isDirectory: true)
        let archive = root.appendingPathComponent("recent-batches.v1.json")
        let input = root.appendingPathComponent("sample.png")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try writeImage(to: input, width: 64, height: 64, type: .png, color: .systemBlue)
        let history = DropRecipeHistoryStore(fileURL: archive)
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in destination }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles([input])
        let task = try XCTUnwrap(session.startRun(afterPublishBeforeReceipt: { _, _ in
            // Occupy only the archive path. The active journal can still record the receipt.
            try? FileManager.default.createDirectory(at: archive, withIntermediateDirectories: false)
        }))
        await task.value
        XCTAssertNotNil(history.runError)
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, 1)

        let reopened = DropRecipeHistoryStore(fileURL: archive)
        await reopened.ensureLoaded()
        let batch = try XCTUnwrap(reopened.batches.first)
        XCTAssertEqual(batch.completionState, .interrupted)
        XCTAssertEqual(batch.succeededCount, 1)
        XCTAssertEqual(batch.notAttemptedCount, 0)
        XCTAssertEqual(batch.unconfirmedCount, 0)
        XCTAssertEqual(DropRecipeHistoryVerification.checkOutputs(for: batch.reports).verifiedURLs.map(\.lastPathComponent),
                       ["sample-web.jpg"])
    }

    // MARK: - 4. Explicit persistence error reporting, zero menu I/O, and same-size UI captures

    func testPersistenceFailureSurfacesExplicitErrorAndCapturesSameSizeInterruptedUIShots() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("Src", isDirectory: true)
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let img = src.appendingPathComponent("shot.png")
        try writeImage(to: img, width: 1000, height: 600, type: .png, color: .systemTeal)
        let sourceHash = try sha256(img)

        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        let blockedHistory = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        try FileManager.default.createDirectory(at: blockedHistory.storage.journalURL, withIntermediateDirectories: false)
        let session = DropRecipeSession(store: store, historyStore: blockedHistory, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles([img])

        let runTask = try XCTUnwrap(session.startRun())
        await runTask.value
        XCTAssertEqual(blockedHistory.runError, L10n.f("Batch stopped before the remaining files could run. %@",
                                                       L10n.s(DropRecipeHistoryStorage.Failure.unreadableJournal.key)))
        XCTAssertEqual(session.phase.finishedSummary?.notAttemptedCount, 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        XCTAssertEqual(try sha256(img), sourceHash)

        // Now capture same-size (420x520) hosted UI screenshots for Interrupted Recent + Remainder Preview + pt-PT!
        guard let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_INTERRUPTED_SHOT_DIR"] else { return }

        let alpha = src.appendingPathComponent("alpha.png")
        let beta = src.appendingPathComponent("beta.png")
        let gamma = src.appendingPathComponent("gamma.png")
        let alphaOut = dest.appendingPathComponent("alpha-web.jpg")
        try writeImage(to: alpha, width: 2000, height: 1000, type: .png, color: .systemBlue)
        try writeImage(to: beta, width: 1600, height: 1600, type: .png, color: .systemGreen)
        try writeImage(to: gamma, width: 1200, height: 800, type: .png, color: .systemOrange)
        try writeImage(to: alphaOut, width: 1000, height: 500, type: .jpeg, color: .systemBlue)

        let uiDefaults = TestDefaults.make().defaults
        let uiStore = DropRecipeStore(defaults: uiDefaults)
        let existingID = try XCTUnwrap(uiStore.selectedRecipe?.id)
        let shotRecipe = DropRecipe(id: existingID, name: "Web Screenshots", maxEdge: 1000, outputFormat: .jpeg, quality: 0.85, suffix: "-web", destinationPath: dest.path)
        uiStore.update(shotRecipe)
        let shotHistoryFile = root.appendingPathComponent("shots-history.v1.json")
        let shotHistory = DropRecipeHistoryStore(fileURL: shotHistoryFile)
        let batch = DropRecipeBatchRecord(
            recipe: shotRecipe,
            reports: [
                DropRecipeItemReport(
                    id: UUID(), sourceURL: alpha, sourceName: "alpha.png",
                    sourceIdentity: FileIdentity.current(for: alpha),
                    outputIdentity: FileIdentity.current(for: alphaOut),
                    status: .succeeded(outputURL: alphaOut, width: 1000, height: 500)
                ),
                DropRecipeItemReport(
                    id: UUID(), sourceURL: beta, sourceName: "beta.png",
                    sourceIdentity: FileIdentity.current(for: beta),
                    status: .unconfirmed
                ),
                DropRecipeItemReport(
                    id: UUID(), sourceURL: gamma, sourceName: "gamma.png",
                    sourceIdentity: FileIdentity.current(for: gamma),
                    status: .notAttempted
                ),
            ],
            wasCancelled: false,
            completionState: .interrupted
        )
        try writeArchive([batch], to: shotHistory.fileURL)
        await shotHistory.ensureLoaded()

        let uiSession = DropRecipeSession(store: uiStore, historyStore: shotHistory, revealOutputs: { _ in })
        let controller = DropRecipesWindowController(store: uiStore, session: uiSession, historyStore: shotHistory, onOpenSettings: {})
        let size = CGSize(width: 420, height: 520)

        let (win1, host1) = hostOffscreen(controller.makeRootView(initialTab: .recent), size: size)
        try await settle(host1, in: win1)
        try capture(hosting: host1, to: URL(fileURLWithPath: shotDir).appendingPathComponent("interrupted-recent.png"))

        _ = uiSession.prepareRunRemaining(for: batch)
        let (win2, host2) = hostOffscreen(controller.makeRootView(initialTab: .run), size: size)
        try await settle(host2, in: win2)
        try capture(hosting: host2, to: URL(fileURLWithPath: shotDir).appendingPathComponent("interrupted-remainder-preview.png"))

        L10n.applyOverride("pt-PT")
        defer { L10n.applyOverride(nil) }
        let (win3, host3) = hostOffscreen(controller.makeRootView(initialTab: .recent), size: size)
        try await settle(host3, in: win3)
        try capture(hosting: host3, to: URL(fileURLWithPath: shotDir).appendingPathComponent("interrupted-recent-pt.png"))
    }

    // MARK: - Helpers

    private func builtExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("DroppyApp executable not built alongside test bundle at \(executable.path)")
        }
        return executable
    }

    private func writeArchive(_ batches: [DropRecipeBatchRecord], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: batches))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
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
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeInterrupted-\(UUID().uuidString)")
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
