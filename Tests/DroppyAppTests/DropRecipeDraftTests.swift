import AppKit
import CryptoKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class DropRecipeDraftTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        L10n.applyOverride(nil)
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders.removeAll()
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testDraftOpensInOrderAndRefusesMissingReplacedSourcesAndDestination() async throws {
        let (root, files, dest, recipe, storage) = try fixture()
        let hashes = try files.map(hash)
        let inputs = DropRecipeInput.stage([files[2], files[0], files[1]])
        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: FileIdentity.current(for: dest),
                                                inputs: inputs, limit: 3, replacing: nil)
        let moved = root.appendingPathComponent("moved.png")
        let original = root.appendingPathComponent("original.png")
        try FileManager.default.moveItem(at: files[0], to: moved)
        try FileManager.default.moveItem(at: files[1], to: original)
        try Data("impostor".utf8).write(to: files[1])
        let movedDestination = root.appendingPathComponent("OldExport")
        try FileManager.default.moveItem(at: dest, to: movedDestination)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let history = DropRecipeHistoryStore(storage: storage)
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let session = DropRecipeSession(store: store, historyStore: history, pickDestination: { _ in movedDestination },
                                        revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await captureIfRequested(session, language: "en", name: "draft-card-en")
        await session.openDraft(draft)
        let preview = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(preview.inputs.map(\.id), inputs.map(\.id))
        XCTAssertEqual(preview.plan.items.map(\.sourceName), ["file-2.png", "file-0.png", "file-1.png"])
        XCTAssertEqual(preview.plan.items.map(\.isReady), [true, false, false])
        XCTAssertEqual(preview.plan.items[1].outcome, .unsupported(reason: .moved))
        XCTAssertEqual(preview.plan.items[2].outcome, .unsupported(reason: .replaced))
        XCTAssertTrue(preview.plan.validationIssues.contains(.destinationIdentityUnverified))
        XCTAssertNil(session.startRun(reviewing: preview.id))
        XCTAssertEqual(session.startedJobCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        await captureIfRequested(session, language: "pt-PT", name: "draft-preview-pt")

        await session.choosePartDestination(reviewing: preview.id)?.value
        let reviewed = try XCTUnwrap(session.stagedBatch)
        XCTAssertNotEqual(preview.id, reviewed.id)
        XCTAssertEqual(reviewed.plan.readyCount, 1)
        XCTAssertTrue(reviewed.plan.canRun)
        XCTAssertNil(session.startRun(reviewing: preview.id))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: movedDestination.path).isEmpty)
        try await XCTUnwrap(session.startRun(reviewing: reviewed.id)).value
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, 1)
        XCTAssertEqual(session.draftState, .absent)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: movedDestination.path), ["file-2-web.jpg"])
        XCTAssertEqual(try [moved, original, files[2]].map(hash), hashes)
        XCTAssertEqual(try Data(contentsOf: files[1]), Data("impostor".utf8))
    }

    func testCancelAndSaveAgainRestoresOnlyUnpublishedRowsAndDiscardIsMetadataOnly() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let originalHashes = try files.map(hash)
        let inputs = DropRecipeInput.stage(files)
        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: FileIdentity.current(for: dest),
                                                inputs: inputs, limit: 2, replacing: nil)
        let history = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults), historyStore: history,
                                        revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await session.openDraft(draft)
        let gate = Pause()
        let stopped = try XCTUnwrap(session.startRun(reviewing: session.stagedBatch?.id, beforeEachItem: { item in
            if item.sourceName == "file-1.png" { await gate.waitForRelease() }
        }))
        await gate.waitUntilPaused()
        session.cancelRun()
        await gate.release()
        await stopped.value
        let summary = try XCTUnwrap(session.phase.finishedSummary)
        XCTAssertEqual(summary.succeededCount, 1)
        XCTAssertEqual(summary.cancelledCount, 1)
        XCTAssertEqual(session.pendingPartCount, 2)
        guard case .saved(let remaining) = session.draftState else { return XCTFail("later row must stay saved") }
        XCTAssertEqual(remaining.sources.map(\.id), [inputs[2].id], "cancelled row is not saved without consent")
        XCTAssertFalse(session.isPendingPartSaved)
        XCTAssertTrue(session.canSaveRemainingDraft)
        await session.saveRemainingDraft(after: summary.id)
        guard case .saved(let savedAgain) = session.draftState else { return XCTFail("expected explicit save") }
        XCTAssertEqual(savedAgain.sources.map(\.id), inputs.dropFirst().map(\.id))
        XCTAssertTrue(session.isPendingPartSaved)
        let archiveBytes = try Data(contentsOf: history.fileURL)
        let output = dest.appendingPathComponent("file-0-web.jpg")
        let outputHash = try hash(output)
        await session.discardDraft(expected: .saved(remaining))
        XCTAssertEqual(session.draftState, .saved(savedAgain), "stale discard must not remove the newer draft")
        await session.discardDraft(expected: .saved(savedAgain))
        XCTAssertEqual(session.draftState, .absent)
        XCTAssertEqual(session.pendingPartCount, 2, "discarding the local record does not clear the live list")
        XCTAssertFalse(session.isPendingPartSaved)
        XCTAssertEqual(try Data(contentsOf: history.fileURL), archiveBytes)
        XCTAssertEqual(try hash(output), outputHash)
        XCTAssertEqual(try files.map(hash), originalHashes)
        let reopened = await storage.loadDraft()
        XCTAssertEqual(reopened, .absent)
    }

    func testStaleApprovalAndUnrelatedDuplicateCannotExportOverDraft() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let identity = FileIdentity.current(for: dest)
        let original = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity, inputs: inputs, limit: 1, replacing: nil)
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let history = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: store, historyStore: history, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await session.openDraft(original)
        let preview = try XCTUnwrap(session.stagedBatch)
        let updated = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity,
                                                  inputs: Array(inputs.reversed()), limit: 1, replacing: original)
        try await XCTUnwrap(session.startRun(reviewing: preview.id)).value
        XCTAssertEqual(session.draftState, .saved(updated))
        XCTAssertEqual(session.pendingPartCount, 0)
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, 0)
        XCTAssertNotNil(history.runError)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.journalURL.path))

        session.clearBatch()
        session.stageFiles([files[0]], for: recipe)
        try await XCTUnwrap(session.startRun()).value
        XCTAssertTrue(history.runError?.contains(L10n.s(DropRecipeDraftError.overlap.messageKey)) == true)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, 0)
    }

    func testStrictBoundsCorruptionAndFailedSaveNeverPublishADraft() async throws {
        let (root, files, dest, recipe, storage) = try fixture()
        let identity = FileIdentity.current(for: dest)
        let inputs = DropRecipeInput.stage(files)
        do {
            _ = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity,
                                            inputs: Array(repeating: inputs[0], count: DropRecipeDraft.maxFiles + 1), limit: 1, replacing: nil)
            XCTFail("over-limit draft was accepted")
        } catch DropRecipeDraftError.limit {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.draftURL.path))

        let saved = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity, inputs: inputs, limit: 2, replacing: nil)
        let good = try Data(contentsOf: storage.draftURL)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [String: Any])
        object["version"] = 900
        try JSONSerialization.data(withJSONObject: object).write(to: storage.draftURL, options: .atomic)
        let badVersion = await storage.loadDraft()
        XCTAssertEqual(badVersion, .unreadable)
        object["version"] = 1
        object["executable"] = true
        try JSONSerialization.data(withJSONObject: object).write(to: storage.draftURL, options: .atomic)
        let unknownField = await storage.loadDraft()
        XCTAssertEqual(unknownField, .unreadable)
        try await storage.discardDraft(expected: .unreadable)
        let discarded = await storage.loadDraft()
        XCTAssertEqual(discarded, .absent)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)

        let moved = root.appendingPathComponent("moved-dest")
        try FileManager.default.moveItem(at: dest, to: moved)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        do {
            _ = try await storage.saveDraft(recipe: recipe, destinationIdentity: saved.destinationIdentity, inputs: inputs, limit: 2, replacing: nil)
            XCTFail("a replaced destination must not create a pending save")
        } catch DropRecipeDraftError.destination {}
        let afterFailure = await storage.loadDraft()
        XCTAssertEqual(afterFailure, .absent)
    }

    func testTransferCorruptionIsFailClosedAndExplicitDiscardIsMetadataOnly() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let originalHashes = try files.map(hash)
        let inputs = DropRecipeInput.stage(files)
        let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: FileIdentity.current(for: dest), inputs: [inputs[0]], limit: 1)
        try writeTransfer(transfer, to: storage)
        var inspection = await storage.inspectTransfer()
        XCTAssertEqual(inspection, .reviewable(transfer, overlapsDraft: false))

        try Data("not json".utf8).write(to: storage.transferURL)
        inspection = await storage.inspectTransfer()
        XCTAssertEqual(inspection, .unreadable)
        do {
            _ = try await storage.saveDraft(recipe: recipe, destinationIdentity: FileIdentity.current(for: dest),
                                            inputs: inputs, limit: 1, replacing: nil)
            XCTFail("an unreadable transfer must block a new pending save")
        } catch DropRecipeDraftError.transferUnreadable {}
        try await storage.discardTransfer(expected: .unreadable)
        let discardedTransfer = await storage.loadTransfer()
        XCTAssertEqual(discardedTransfer, .absent)
        XCTAssertEqual(try files.map(hash), originalHashes)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)

        try writeTransfer(transfer, to: storage)
        try FileManager.default.createDirectory(at: storage.journalURL, withIntermediateDirectories: false)
        inspection = await storage.inspectTransfer()
        XCTAssertEqual(inspection, .unverifiable(transfer, .journalUnreadable))
        try FileManager.default.removeItem(at: storage.journalURL)
        inspection = await storage.inspectTransfer()
        XCTAssertEqual(inspection, .reviewable(transfer, overlapsDraft: false))
    }

    func testStaleTransferReplacementCannotWriteJournalOrExport() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let destinationIdentity = FileIdentity.current(for: dest)
        _ = try await storage.saveDraft(recipe: recipe, destinationIdentity: destinationIdentity,
                                        inputs: inputs, limit: 1, replacing: nil)
        let original = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: destinationIdentity, inputs: [inputs[0]], limit: 1)
        try writeTransfer(original, to: storage)
        let history = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: history, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await session.openTransfer(original)
        let preview = try XCTUnwrap(session.stagedBatch)
        let replacement = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: destinationIdentity, inputs: [inputs[0]], limit: 1)
        try writeTransfer(replacement, to: storage)
        try await XCTUnwrap(session.startRun(reviewing: preview.id)).value
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, 0)
        XCTAssertTrue(history.runError?.contains(L10n.s(DropRecipeDraftError.unresolvedTransfer.messageKey)) == true)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.journalURL.path))
        let staleInspection = await storage.inspectTransfer()
        XCTAssertEqual(staleInspection, .reviewable(replacement, overlapsDraft: true))
    }

    func testArchiveOwnedTransferCannotReopenAndClearRetiresItWithoutResurrection() async throws {
        let (root, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let batchID = UUID()
        let transfer = try DropRecipePartTransfer.make(batchID: batchID, recipe: recipe,
            destinationIdentity: FileIdentity.current(for: dest), inputs: [inputs[0]], limit: 1)
        try writeTransfer(transfer, to: storage)
        let report = DropRecipeItemReport(id: inputs[0].id, sourceURL: files[0], sourceName: files[0].lastPathComponent,
                                          sourceIdentity: inputs[0].capturedIdentity, status: .failed(reason: "stopped"))
        let batch = DropRecipeBatchRecord(id: batchID, recipe: recipe, reports: [report], wasCancelled: false,
                                          destinationIdentity: transfer.destinationIdentity, inputCount: 1)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: [batch]))
            .write(to: root.appendingPathComponent("recent-batches.v1.json"))
        let ownedInspection = await storage.inspectTransfer()
        XCTAssertEqual(ownedInspection, .owned(transfer, .archive))

        let history = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: history, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await session.openTransfer(transfer)
        XCTAssertNil(session.stagedBatch, "archive ownership is the authority; the transfer is not reopenable")
        await history.clearAll()
        XCTAssertNil(history.editError)
        let clearedTransfer = await storage.loadTransfer()
        let clearedInspection = await storage.inspectTransfer()
        XCTAssertEqual(clearedTransfer, .absent)
        XCTAssertEqual(clearedInspection, .absent)
        let reopened = DropRecipeHistoryStore(storage: DropRecipeHistoryStorage(fileURL: history.fileURL))
        await reopened.ensureLoaded()
        XCTAssertEqual(reopened.batches, [])
    }

    func testTransferReapprovalReusesBatchIdentityAndExplicitDestinationChangeIsReviewed() async throws {
        let (root, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let originalIdentity = try XCTUnwrap(FileIdentity.current(for: dest))
        let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: originalIdentity, inputs: [inputs[0]], limit: 1)
        try writeTransfer(transfer, to: storage)
        let moved = root.appendingPathComponent("MovedExport", isDirectory: true)
        let replacement = root.appendingPathComponent("ReplacementExport", isDirectory: true)
        try FileManager.default.moveItem(at: dest, to: moved)
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)

        let history = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: history,
                                        pickDestination: { _ in replacement }, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await session.openTransfer(transfer)
        let blocked = try XCTUnwrap(session.stagedBatch)
        XCTAssertFalse(blocked.plan.canRun)
        try await XCTUnwrap(session.choosePartDestination(reviewing: blocked.id))?.value
        let reviewed = try XCTUnwrap(session.stagedBatch)
        XCTAssertTrue(reviewed.plan.canRun)
        XCTAssertEqual(reviewed.plan.recipe.destinationURL?.standardizedFileURL, replacement.standardizedFileURL)
        try await XCTUnwrap(session.startRun(reviewing: reviewed.id)).value
        XCTAssertEqual(session.phase.finishedSummary?.id, transfer.batchID)
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, 1)
        XCTAssertEqual(history.batches.first?.id, transfer.batchID)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: replacement.path), ["file-0-web.jpg"])
        let retiredTransfer = await storage.loadTransfer()
        XCTAssertEqual(retiredTransfer, .absent)
    }

    func testUnwritableTransferRecordBlocksBeforeJournalOutputOrDraftMutation() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let destinationIdentity = FileIdentity.current(for: dest)
        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: destinationIdentity,
                                                inputs: inputs, limit: 1, replacing: nil)
        let history = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: history, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        await session.openDraft(draft)
        let preview = try XCTUnwrap(session.stagedBatch)
        try FileManager.default.createDirectory(at: storage.transferURL, withIntermediateDirectories: false)
        try await XCTUnwrap(session.startRun(reviewing: preview.id)).value
        XCTAssertEqual(session.phase.finishedSummary?.succeededCount, 0)
        XCTAssertTrue(history.runError?.contains(L10n.s(DropRecipeDraftError.transferUnreadable.messageKey)) == true)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.journalURL.path))
        let unchangedDraft = await storage.loadDraft()
        XCTAssertEqual(unchangedDraft, .saved(draft))
    }

    func testInterruptedTransferCardAndPreviewAreExplicitAndCapturable() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let destinationIdentity = FileIdentity.current(for: dest)
        _ = try await storage.saveDraft(recipe: recipe, destinationIdentity: destinationIdentity,
                                        inputs: inputs, limit: 1, replacing: nil)
        let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: destinationIdentity, inputs: [inputs[0]], limit: 1)
        try writeTransfer(transfer, to: storage)
        let history = DropRecipeHistoryStore(storage: storage)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: history, revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        XCTAssertTrue(session.hasUnresolvedTransfer)
        XCTAssertFalse(session.canOpenDraft)
        await captureIfRequested(session, language: "en", name: "transfer-card-en")
        await session.openTransfer(transfer)
        let preview = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(preview.inputs.map(\.id), [inputs[0].id])
        XCTAssertEqual(preview.plan.part?.remainingReadyCount, 0)
        XCTAssertEqual(session.startedJobCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        await captureIfRequested(session, language: "pt-PT", name: "transfer-preview-pt")
        session.clearBatch(reviewing: preview.id)
        XCTAssertNil(session.stagedBatch)
        let retainedInspection = await storage.inspectTransfer()
        XCTAssertEqual(retainedInspection, .reviewable(transfer, overlapsDraft: true))
    }

    func testTransferStrictDecodingAndV1DraftArchiveRemainReadable() async throws {
        let (root, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: FileIdentity.current(for: dest), inputs: [inputs[0]], limit: 1)
        try writeTransfer(transfer, to: storage)
        let good = try Data(contentsOf: storage.transferURL)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [String: Any])
        object["state"] = "approved"
        try JSONSerialization.data(withJSONObject: object).write(to: storage.transferURL)
        var transferState = await storage.loadTransfer()
        XCTAssertEqual(transferState, .unreadable)
        object["state"] = "pendingJournal"
        object["executable"] = true
        try JSONSerialization.data(withJSONObject: object).write(to: storage.transferURL)
        transferState = await storage.loadTransfer()
        XCTAssertEqual(transferState, .unreadable)
        try await storage.discardTransfer(expected: .unreadable)

        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: FileIdentity.current(for: dest),
                                                inputs: inputs, limit: 1, replacing: nil)
        let draftObject = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: storage.draftURL)) as? [String: Any])
        XCTAssertEqual(draftObject["version"] as? Int, 1)
        let legacyDraftState = await storage.loadDraft()
        XCTAssertEqual(legacyDraftState, .saved(draft))
        try Data(#"{"schemaVersion":1,"batches":[]}"#.utf8).write(to: root.appendingPathComponent("recent-batches.v1.json"))
        let history = DropRecipeHistoryStore(storage: storage)
        await history.ensureLoaded()
        XCTAssertEqual(history.batches, [])
        XCTAssertNil(history.loadWarning)
    }

    func testJobRemainderHandoffProvesOnlyPersistedJobMembership() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let inputs = DropRecipeInput.stage(files)
        let identity = FileIdentity.current(for: dest)
        let jobRoot = UUID()
        let otherRoot = UUID()
        func makeSession() -> DropRecipeSession {
            DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                              historyStore: DropRecipeHistoryStore(storage: storage),
                              revealOutputs: { _ in })
        }

        // Durable state not loaded yet: checking, never a guess.
        var session = makeSession()
        XCTAssertEqual(session.jobRemainderHandoff(rootID: jobRoot).unavailable, .checking)
        await session.ensureDraftLoaded()
        XCTAssertEqual(session.jobRemainderHandoff(rootID: jobRoot).unavailable, DropRecipeSession.JobRemainderHandoff.Unavailable.none)

        // A legacy draft saved before job linkage cannot be proven for any job.
        let legacy = try await storage.saveDraft(recipe: recipe,
            destinationIdentity: identity, inputs: inputs, limit: 1, replacing: nil)
        session = makeSession()
        await session.ensureDraftLoaded()
        XCTAssertEqual(session.jobRemainderHandoff(rootID: jobRoot).unavailable, .unproven)
        XCTAssertEqual(session.jobRemainderHandoff(rootID: UUID()).unavailable, .unproven)

        // The same recipe name under a different persisted root is excluded —
        // only jobID equality proves membership.
        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity,
                                                inputs: inputs, limit: 1, jobID: jobRoot,
                                                replacing: legacy)
        session = makeSession()
        await session.ensureDraftLoaded()
        let proven = session.jobRemainderHandoff(rootID: jobRoot)
        XCTAssertEqual(proven.records, [.draft(draft)])
        XCTAssertNil(proven.unavailable)
        XCTAssertEqual(proven.records.first?.pendingCount, inputs.count)
        XCTAssertEqual(proven.records.first?.recipe?.name, recipe.name)
        for foreign in [otherRoot, UUID()] {
            let handoff = session.jobRemainderHandoff(rootID: foreign)
            XCTAssertTrue(handoff.records.isEmpty)
            XCTAssertEqual(handoff.unavailable, .otherJob)
        }

        // A busy session keeps the provenance but refuses staging: an
        // unrelated staged preview is never clobbered by the handoff.
        session.stageFiles([files[0]], for: recipe)
        XCTAssertNotNil(session.stagedBatch)
        XCTAssertFalse(session.canOpenDraft)
        XCTAssertEqual(session.jobRemainderHandoff(rootID: jobRoot).records, [.draft(draft)])
        session.clearBatch()
        XCTAssertTrue(session.canOpenDraft)

        // An unreadable durable record fails closed as unproven.
        try Data("not a draft".utf8).write(to: storage.draftURL)
        session = makeSession()
        await session.ensureDraftLoaded()
        XCTAssertEqual(session.draftState, .unreadable)
        XCTAssertEqual(session.jobRemainderHandoff(rootID: jobRoot).unavailable, .unproven)
    }

    func testJobRemainderHandoffResolvesReviewableTransferForSameJob() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let identity = FileIdentity.current(for: dest)
        let jobRoot = UUID()
        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity,
                                                inputs: DropRecipeInput.stage([files[0]]),
                                                limit: 1, jobID: jobRoot, replacing: nil)
        let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: identity,
            inputs: DropRecipeInput.stage([files[1], files[2]]), limit: 1, jobID: jobRoot)
        try writeTransfer(transfer, to: storage)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: DropRecipeHistoryStore(storage: storage),
                                        revealOutputs: { _ in })
        await session.ensureDraftLoaded()

        // Both durable records proven for the same job: draft first, then the
        // explicitly recoverable transfer — each keeps its own overlap flag.
        let handoff = session.jobRemainderHandoff(rootID: jobRoot)
        XCTAssertNil(handoff.unavailable)
        XCTAssertEqual(handoff.records.count, 2)
        XCTAssertEqual(handoff.records.first, .draft(draft))
        XCTAssertEqual(handoff.records.last, .transfer(transfer, overlapsDraft: false))
        XCTAssertEqual(handoff.records.last?.pendingCount, 2)

        // A foreign root sees neither record — no fallback across jobs.
        let foreign = session.jobRemainderHandoff(rootID: UUID())
        XCTAssertTrue(foreign.records.isEmpty)
        XCTAssertEqual(foreign.unavailable, .otherJob)
    }

    func testRecentRemainderHandoffOnlyFillsTheLoneRootGap() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let identity = FileIdentity.current(for: dest)
        let jobRoot = UUID()
        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity,
                                                inputs: DropRecipeInput.stage(files), limit: 1,
                                                jobID: jobRoot, replacing: nil)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: DropRecipeHistoryStore(storage: storage),
                                        revealOutputs: { _ in })
        await session.ensureDraftLoaded()

        func batch(_ id: UUID, jobID: UUID? = nil) -> DropRecipeBatchRecord {
            DropRecipeBatchRecord(id: id, recipe: recipe, reports: [], wasCancelled: false, jobID: jobID)
        }

        // The gap: a lone root — part 1 archived, no continuation yet — offers
        // the proven remainder straight from its card.
        let lone = batch(jobRoot)
        let loneHandoff = try XCTUnwrap(session.recentRemainderHandoff(for: lone, in: [lone]))
        XCTAssertEqual(loneHandoff.records, [.draft(draft)])

        // Once any continuation is archived the job-results scope covers it —
        // the card stays quiet instead of duplicating the affordance.
        let continuation = batch(UUID(), jobID: jobRoot)
        XCTAssertNil(session.recentRemainderHandoff(for: lone, in: [lone, continuation]))
        XCTAssertNil(session.recentRemainderHandoff(for: continuation, in: [lone, continuation]))

        // An unrelated lone batch never inherits another job's remainder.
        let stranger = batch(UUID())
        XCTAssertNil(session.recentRemainderHandoff(for: stranger, in: [stranger]))

        // A continuation whose root left the archive still resolves through
        // its own persisted jobID — durable linkage, not archive membership.
        XCTAssertNotNil(session.recentRemainderHandoff(for: continuation, in: [continuation]))

        // With the durable draft gone there is nothing proven to offer.
        try FileManager.default.removeItem(at: storage.draftURL)
        let empty = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                      historyStore: DropRecipeHistoryStore(storage: storage),
                                      revealOutputs: { _ in })
        await empty.ensureDraftLoaded()
        XCTAssertNil(empty.recentRemainderHandoff(for: lone, in: [lone]))
    }

    /// The approved part position rides the same durable handoff as jobID:
    /// saved drafts and pre-journal transfers persist it, strict decoding
    /// keeps pre-index records readable, and an index without a job root is
    /// never valid.
    func testJobPartIndexPersistsThroughDraftAndTransfer() async throws {
        let (_, files, dest, recipe, storage) = try fixture()
        let identity = FileIdentity.current(for: dest)
        let jobRoot = UUID()

        let draft = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity,
                                                inputs: DropRecipeInput.stage(files), limit: 1,
                                                jobID: jobRoot, jobPartIndex: 3, replacing: nil)
        XCTAssertEqual(draft.jobID, jobRoot)
        XCTAssertEqual(draft.jobPartIndex, 3)
        // A fresh session re-reads the durable record with the index intact.
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: DropRecipeHistoryStore(storage: storage),
                                        revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        guard case .saved(let reloaded) = session.draftState else {
            return XCTFail("expected saved draft, got \(String(describing: session.draftState))")
        }
        XCTAssertEqual(reloaded.jobPartIndex, 3)
        // Removing files keeps the approved position.
        XCTAssertEqual(draft.removing([draft.sources[0].id]).jobPartIndex, 3)

        let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: identity,
            inputs: DropRecipeInput.stage([files[0]]), limit: 1,
            jobID: jobRoot, jobPartIndex: 2)
        XCTAssertEqual(transfer.jobPartIndex, 2)
        let transferData = try JSONEncoder().encode(transfer)
        XCTAssertEqual(DropRecipePartTransfer.decode(transferData)?.jobPartIndex, 2)

        // Pre-index durable records (no jobPartIndex key) still decode.
        let legacyDraft = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity,
                                                      inputs: DropRecipeInput.stage(files), limit: 1,
                                                      jobID: jobRoot, replacing: draft)
        XCTAssertNil(legacyDraft.jobPartIndex)
        XCTAssertNotNil(DropRecipeDraft.decode(try JSONEncoder().encode(legacyDraft)))

        // An approved position without its job root is never valid: creation
        // refuses it and strict decoding rejects a hand-edited record.
        XCTAssertThrowsError(try DropRecipeDraft.make(recipe: recipe, destinationIdentity: identity,
            inputs: DropRecipeInput.stage(files), limit: 1, jobPartIndex: 2))
        XCTAssertThrowsError(try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe,
            destinationIdentity: identity,
            inputs: DropRecipeInput.stage([files[0]]), limit: 1, jobPartIndex: 2))
        var forged = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(legacyDraft)) as? [String: Any])
        forged.removeValue(forKey: "jobID")
        forged["jobPartIndex"] = 2
        XCTAssertNil(DropRecipeDraft.decode(try JSONSerialization.data(withJSONObject: forged)),
                     "an index with no job root must not decode")
    }

    private actor Pause {
        private var isPaused = false
        private var observer: CheckedContinuation<Void, Never>?
        private var runner: CheckedContinuation<Void, Never>?

        func waitForRelease() async {
            isPaused = true
            observer?.resume()
            observer = nil
            await withCheckedContinuation { runner = $0 }
        }
        func waitUntilPaused() async {
            if !isPaused { await withCheckedContinuation { observer = $0 } }
        }
        func release() { runner?.resume(); runner = nil }
    }

    private func fixture() throws -> (URL, [URL], URL, DropRecipe, DropRecipeHistoryStorage) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyDraft-\(UUID())", isDirectory: true)
        folders.append(root)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let files = try (0..<3).map { index in
            let url = root.appendingPathComponent("file-\(index).png")
            let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
            return url
        }
        return (root, files, dest, DropRecipe(name: "Draft screenshots", destinationPath: dest.path),
                DropRecipeHistoryStorage(fileURL: root.appendingPathComponent("recent-batches.v1.json")))
    }

    private func writeTransfer(_ transfer: DropRecipePartTransfer, to storage: DropRecipeHistoryStorage) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(transfer).write(to: storage.transferURL, options: .atomic)
    }

    private func hash(_ url: URL) throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: url)) }

    private func captureIfRequested(_ session: DropRecipeSession, language: String, name: String) async {
        guard let directory = ProcessInfo.processInfo.environment["DROPPY_RECIPE_DRAFT_SHOT_DIR"] else { return }
        L10n.applyOverride(language)
        defer { L10n.applyOverride(nil) }
        let controller = DropRecipesWindowController(store: session.store, session: session, onOpenSettings: {})
        let host = NSHostingView(rootView: controller.makeRootView())
        let bounds = NSRect(x: 0, y: 0, width: 420, height: 560)
        host.frame = bounds
        let window = NSWindow(contentRect: bounds.offsetBy(dx: -30000, dy: -30000),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.contentView = NSView(); window.close() }
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        do {
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: bounds))
            host.cacheDisplay(in: bounds, to: rep)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name + ".png"))
        } catch {
            XCTFail("could not capture draft preview: \(error)")
        }
    }
}
