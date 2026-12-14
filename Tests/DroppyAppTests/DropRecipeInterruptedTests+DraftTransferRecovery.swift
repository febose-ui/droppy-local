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
extension DropRecipeInterruptedTests {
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
}
