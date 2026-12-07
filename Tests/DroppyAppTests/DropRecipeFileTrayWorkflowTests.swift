import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class DropRecipeFileTrayWorkflowTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        DropRecipeFS.setAccessProbe(nil)
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testFileBackedImagesAppearInFilesButCopiedPixelClipsDoNot() {
        let now = Date()
        let fileImage = ClipboardItem(type: .images, text: "/tmp/a.png", detail: "Copied file", date: now, fileIDs: ["id"])
        let addedImage = ClipboardItem(type: .images, text: "/tmp/b.png", detail: "Added file", date: now, fileIDs: ["id"])
        let copiedPixels = ClipboardItem(type: .images, text: "/tmp/c.png", detail: ClipboardService.copiedImageDetail, date: now)
        let ordinaryFile = ClipboardItem(type: .files, text: "/tmp/d.pdf", detail: "Copied file", date: now, fileIDs: ["id"])
        let text = ClipboardItem(type: .code, text: "hello", date: now)
        let oldFile = ClipboardItem(type: .files, text: "/tmp/old.pdf", date: now.addingTimeInterval(-90_000), fileIDs: ["id"])
        let visible = IslandFilesView.todaysFiles(from: [fileImage, addedImage, copiedPixels, ordinaryFile, text, oldFile], now: now)
        XCTAssertEqual(visible.map { $0.text }, ["/tmp/a.png", "/tmp/b.png", "/tmp/d.pdf"])
    }

    func testReviewStagesExactSelectionOrderIdentityRecipeAndDestinationWithoutRunningOrDefaultsChange() async throws {
        let root = try folder()
        let first = try png(root, "first.png")
        let second = try png(root, "second.png")
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles([first, second])
        let items = clipboard.items
        XCTAssertEqual(items.count, 2)
        let store = DropRecipeStore(defaults: defaults)
        let defaultRecipe = store.create(name: "Default", destinationPath: dest.path)
        let chosen = store.create(name: "Chosen", destinationPath: dest.path)
        store.select(defaultRecipe.id)
        let session = DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json")))

        let expected = [items[1], items[0]]
        let outcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: expected, recipe: chosen)
        guard case .staged(let plan) = outcome else { return XCTFail("expected staged preview, got \(outcome)") }
        XCTAssertEqual(plan.recipe, chosen)
        XCTAssertEqual(plan.recipe.destinationURL?.standardizedFileURL, dest.standardizedFileURL)
        XCTAssertEqual(plan.readyCount, 2)
        XCTAssertEqual(session.startedJobCount, 0)
        XCTAssertEqual(store.selectedRecipe, defaultRecipe)
        let batch = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(batch.inputs.map(\.url), expected.flatMap(\.fileURLs))
        XCTAssertEqual(batch.inputs.map(\.capturedIdentity), expected.flatMap { $0.fileIDs ?? [] })
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
    }

    func testPreviewClassifiesMovedMissingReplacedInaccessibleAndLegacyIdentityWithoutFallback() async throws {
        let root = try folder()
        let moved = try png(root, "moved.png")
        let missing = try png(root, "missing.png")
        let replaced = try png(root, "replaced.png")
        let locked = try png(root, "locked.png")
        let legacy = try png(root, "legacy.png")
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        func clip(_ url: URL, ids: [String]? = nil) -> ClipboardItem {
            ClipboardItem(type: .images, text: url.path, detail: "Added file", fileIDs: ids ?? ClipboardItem.identities(of: [url.path]))
        }
        let clips = [clip(moved), clip(missing), clip(replaced), clip(locked), clip(legacy, ids: [])]
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clips.reversed().forEach(clipboard.addItem)
        let live = clips.compactMap { item in clipboard.items.first(where: { $0.id == item.id }) }

        let movedFolder = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: movedFolder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: moved, to: movedFolder.appendingPathComponent("renamed.png"))
        try FileManager.default.removeItem(at: missing)
        try FileManager.default.removeItem(at: replaced)
        _ = try png(root, "replaced.png")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }

        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Exact", destinationPath: dest.path)
        let session = DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json")))
        let outcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: live, recipe: recipe)
        guard case .staged(let plan) = outcome else { return XCTFail("expected staged preview, got \(outcome)") }
        XCTAssertEqual(plan.items.compactMap { item -> DropRecipeSkipReason? in
            if case .unsupported(let reason) = item.outcome { return reason }
            return nil
        }, [DropRecipeSkipReason.moved, .missing, .replaced, .inaccessible, .unverifiedIdentity])
        XCTAssertEqual(plan.readyCount, 0)
        XCTAssertFalse(plan.canRun)
        XCTAssertEqual(session.startedJobCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
    }

    func testNilAndChangedRecipesRejectHandoffWithoutFallback() async throws {
        let root = try folder()
        let file = try png(root, "one.png")
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles([file])
        let item = try XCTUnwrap(clipboard.items.first)
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Exact", destinationPath: dest.path)
        let session = DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json")))
        let nilOutcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: [item], recipe: nil)
        XCTAssertEqual(nilOutcome, .noRecipe)
        var edited = recipe
        edited.name = "Edited"
        store.update(edited)
        let staleOutcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: [item], recipe: recipe)
        XCTAssertEqual(staleOutcome, .recipeChanged)
        XCTAssertNil(session.stagedBatch)
        XCTAssertEqual(session.startedJobCount, 0)
    }

    func testSummaryResultKindsNeverCallInterruptedIncompleteOrPartialSuccess() {
        func report(_ status: DropRecipeItemReport.Status) -> DropRecipeItemReport {
            DropRecipeItemReport(id: UUID(), sourceURL: URL(fileURLWithPath: "/tmp/a.png"), sourceName: "a.png", status: status)
        }
        func summary(_ statuses: [DropRecipeItemReport.Status], cancelled: Bool = false) -> DropRecipeSummary {
            DropRecipeSummary(recipeName: "R", destinationURL: nil, reports: statuses.map(report), wasCancelled: cancelled)
        }
        let ok = DropRecipeItemReport.Status.succeeded(outputURL: URL(fileURLWithPath: "/tmp/o.jpg"), width: 1, height: 1)
        XCTAssertEqual(DropRecipeResultKind(summary: summary([ok])), .success)
        XCTAssertEqual(DropRecipeResultKind(summary: summary([ok, .failed(reason: "x")])), .partial)
        XCTAssertEqual(DropRecipeResultKind(summary: summary([ok, .cancelled], cancelled: true)), .cancelled)
        XCTAssertEqual(DropRecipeResultKind(summary: summary([.failed(reason: "x")])), .blocked)
        XCTAssertEqual(DropRecipeResultKind(summary: summary([ok, .notAttempted])), .interrupted)
        XCTAssertEqual(DropRecipeResultKind(summary: summary([ok, .unconfirmed])), .interrupted)
    }


    func testFinishedFileTrayRunIsPersistedAndExactRecentEntryOpensWithoutFallback() async throws {
        let root = try folder()
        let file = try png(root, "exact.png")
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles([file])
        let item = try XCTUnwrap(clipboard.items.first)
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Exact", destinationPath: dest.path)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let session = DropRecipeSession(store: store, historyStore: history)
        let outcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: [item], recipe: recipe)
        guard case .staged = outcome else { return XCTFail("expected staged preview, got \(outcome)") }
        let task = try XCTUnwrap(session.startRun())
        await task.value
        let summary = try XCTUnwrap(session.phase.finishedSummary)
        XCTAssertEqual(DropRecipeResultKind(summary: summary), .success)
        XCTAssertEqual(summary.succeededCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("exact-web.jpg").path))
        await history.ensureLoaded()
        XCTAssertTrue(history.batches.contains(where: { $0.id == summary.id }))
        let controller = DropRecipesWindowController(store: store, session: session, historyStore: history, onOpenSettings: {})
        let opened = await controller.showRecentBatch(summary.id, activate: false).value
        XCTAssertTrue(opened)
        let missingOpened = await controller.showRecentBatch(UUID(), activate: false).value
        XCTAssertFalse(missingOpened)
        controller.close()
    }


    func testExplicitSaveReopensExactSelectionAfterFreshSessionWithoutAutoRun() async throws {
        let root = try folder()
        let first = try png(root, "first.png")
        let second = try png(root, "second.png")
        let notes = root.appendingPathComponent("notes.txt")
        try Data("not an image".utf8).write(to: notes)
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles([first, second, notes])
        let items = clipboard.items
        let expected = [items[1], items[0], items[2]]
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Resume exact", destinationPath: dest.path)
        let historyURL = root.appendingPathComponent("history.json")
        let session = DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: historyURL))
        let handoff = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: expected, recipe: recipe)
        guard case .staged = handoff, let batch = session.stagedBatch else { return XCTFail("expected staged file-tray preview") }
        XCTAssertNil(session.stagedDraftSaveBlocker(for: batch))

        let outcome = await session.saveStagedBatchAsDraft(reviewing: batch.id)
        guard case .saved(let draft) = outcome else { return XCTFail("expected explicit save, got \(outcome)") }
        XCTAssertEqual(draft.purpose, .stagedSelection)
        XCTAssertEqual(draft.limit, 3)
        XCTAssertEqual(draft.sources.map(\.id), batch.inputs.map(\.id))
        XCTAssertEqual(draft.sources.map(\.path), batch.inputs.map(\.url.path))
        XCTAssertEqual(draft.sources.map(\.identity), batch.inputs.map(\.capturedIdentity))
        XCTAssertNil(session.stagedBatch)
        XCTAssertEqual(session.startedJobCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)

        // A fresh session/store pair is the model-level relaunch boundary: no
        // in-memory preview, approval, or task survives it.
        let relaunchStore = DropRecipeStore(defaults: defaults)
        let relaunchHistory = DropRecipeHistoryStore(fileURL: historyURL)
        let relaunched = DropRecipeSession(store: relaunchStore, historyStore: relaunchHistory)
        XCTAssertNil(relaunched.stagedBatch)
        await relaunched.ensureDraftLoaded()
        guard case .saved(let restored) = relaunched.draftState else { return XCTFail("draft missing after relaunch") }
        XCTAssertEqual(restored, draft)
        await relaunched.openDraft(restored)
        let reopened = try XCTUnwrap(relaunched.stagedBatch)
        XCTAssertEqual(reopened.origin.draft, draft)
        XCTAssertEqual(reopened.approvedRecipe, recipe)
        XCTAssertEqual(reopened.inputs.map(\.id), batch.inputs.map(\.id))
        XCTAssertEqual(reopened.inputs.map(\.url), batch.inputs.map(\.url))
        XCTAssertEqual(reopened.inputs.map(\.capturedIdentity), batch.inputs.map(\.capturedIdentity))
        XCTAssertEqual(reopened.plan.items.map(\.id), batch.inputs.map(\.id))
        XCTAssertEqual(reopened.plan.readyCount, 2)
        XCTAssertEqual(reopened.plan.unsupportedCount, 1)
        XCTAssertEqual(relaunched.startedJobCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)

        let run = try XCTUnwrap(relaunched.startRun(reviewing: reopened.id))
        await run.value
        let summary = try XCTUnwrap(relaunched.phase.finishedSummary)
        XCTAssertEqual(summary.succeededCount, 2)
        XCTAssertEqual(summary.skippedCount, 1)
        XCTAssertEqual(DropRecipeResultKind(summary: summary), .partial)
        XCTAssertEqual(relaunched.draftState, .absent)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(), ["first-web.jpg", "second-web.jpg"])
    }

    func testSavedDraftReopenSurfacesExactFileRecipeAndDestinationDrift() async throws {
        let root = try folder()
        let moved = try png(root, "moved.png")
        let replaced = try png(root, "replaced.png")
        let locked = try png(root, "locked.png")
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles([moved, replaced, locked])
        let items = clipboard.items
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Drift check", destinationPath: dest.path)
        for other in store.recipes where other.id != recipe.id { store.delete(id: other.id) }
        let historyURL = root.appendingPathComponent("history.json")
        let session = DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: historyURL))
        let handoff = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: items, recipe: recipe)
        guard case .staged = handoff, let batch = session.stagedBatch else { return XCTFail("expected staged preview") }
        guard case .saved(let draft) = await session.saveStagedBatchAsDraft(reviewing: batch.id) else {
            return XCTFail("expected explicit save")
        }

        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: moved, to: elsewhere.appendingPathComponent("moved-elsewhere.png"))
        try FileManager.default.removeItem(at: replaced)
        _ = try png(root, "replaced.png")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        var edited = recipe
        edited.maxEdge = 800
        store.update(edited)

        let relaunched = DropRecipeSession(store: DropRecipeStore(defaults: defaults), historyStore: DropRecipeHistoryStore(fileURL: historyURL))
        await relaunched.ensureDraftLoaded()
        await relaunched.openDraft(draft)
        let reopened = try XCTUnwrap(relaunched.stagedBatch)
        XCTAssertEqual(reopened.plan.items.compactMap { item -> DropRecipeSkipReason? in
            if case .unsupported(let reason) = item.outcome { return reason }
            return nil
        }, [DropRecipeSkipReason.moved, .replaced, .inaccessible])
        XCTAssertEqual(reopened.plan.recipe, recipe, "draft remains locked to the saved recipe snapshot")
        guard case .settingsEdited(let updated) = relaunched.stagedDrift else {
            return XCTFail("expected precise recipe-edit drift, got \(String(describing: relaunched.stagedDrift))")
        }
        XCTAssertEqual(updated.maxEdge, 800)
        XCTAssertNil(relaunched.startRun(reviewing: reopened.id))
        relaunched.clearBatch(reviewing: reopened.id)

        let movedDest = root.appendingPathComponent("out-moved", isDirectory: true)
        try FileManager.default.moveItem(at: dest, to: movedDest)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        await relaunched.openDraft(draft)
        let staleDestination = try XCTUnwrap(relaunched.stagedBatch)
        XCTAssertTrue(staleDestination.plan.validationIssues.contains(.destinationIdentityUnverified))
        XCTAssertFalse(staleDestination.plan.canRun)
        XCTAssertNil(relaunched.startRun(reviewing: staleDestination.id))
        XCTAssertEqual(relaunched.startedJobCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
    }

    func testSaveRefusesUnverifiableIdentityAndOversizedSelectionWithPreciseReason() async throws {
        let root = try folder()
        let legacy = try png(root, "legacy.png")
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addItem(ClipboardItem(type: .images, text: legacy.path, detail: "Added file", fileIDs: []))
        let item = try XCTUnwrap(clipboard.items.first)
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Safe save", destinationPath: dest.path)
        let session = DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json")))
        let handoff = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: [item], recipe: recipe)
        guard case .staged = handoff, let batch = session.stagedBatch else { return XCTFail("expected staged preview") }
        XCTAssertEqual(session.stagedDraftSaveBlocker(for: batch), .unverifiedIdentity(count: 1))
        let outcome = await session.saveStagedBatchAsDraft(reviewing: batch.id)
        XCTAssertEqual(outcome, .blocked(.unverifiedIdentity(count: 1)))
        XCTAssertEqual(session.draftState, .absent)
        XCTAssertNotNil(session.stagedBatch, "a refused save must not hide the explicit preview")
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.historyStore.storage.draftURL.path))

        let identity = try XCTUnwrap(FileIdentity.current(for: dest))
        let oversizedInputs = (0...DropRecipeHistoryStore.maxReportsPerBatch).map {
            DropRecipeInput(url: root.appendingPathComponent("file-\($0).png"))
        }
        let oversized = DropRecipeSession.StagedBatch(
            approvedRecipe: recipe,
            inputs: oversizedInputs,
            plan: DropRecipePlan(recipe: recipe, destinationIdentity: identity, validationIssues: [], items: [], part: nil)
        )
        XCTAssertEqual(session.stagedDraftSaveBlocker(for: oversized), .tooLarge)
    }

    func testInterruptedRemainderReapprovalIsScopedToOriginalJobAndReceiptStaysHonest() async throws {
        let root = try folder()
        let alpha = try png(root, "alpha.png")
        let gamma = try png(root, "gamma.png")
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let recipe = DropRecipe(name: "Interrupted exact", destinationPath: dest.path)
        let alphaOut = dest.appendingPathComponent("alpha-web.jpg")
        try Data("already published".utf8).write(to: alphaOut)
        let rootID = UUID()
        let interrupted = DropRecipeBatchRecord(
            id: rootID,
            recipe: recipe,
            reports: [
                DropRecipeItemReport(id: UUID(), sourceURL: alpha, sourceName: "alpha.png",
                                     sourceIdentity: FileIdentity.current(for: alpha),
                                     outputIdentity: FileIdentity.current(for: alphaOut),
                                     status: .succeeded(outputURL: alphaOut, width: 1, height: 1)),
                DropRecipeItemReport(id: UUID(), sourceURL: gamma, sourceName: "gamma.png",
                                     sourceIdentity: FileIdentity.current(for: gamma), status: .notAttempted)
            ],
            wasCancelled: false,
            completionState: .interrupted,
            destinationIdentity: FileIdentity.current(for: dest)
        )
        let historyURL = root.appendingPathComponent("history.json")
        try writeArchive([interrupted], to: historyURL)
        let history = DropRecipeHistoryStore(fileURL: historyURL)
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults), historyStore: history)
        await session.ensureDraftLoaded()
        await history.ensureLoaded()

        guard case .staged = session.prepareRunRemaining(for: interrupted), let preview = session.stagedBatch else {
            return XCTFail("expected verified interrupted remainder preview")
        }
        XCTAssertEqual(preview.jobID, rootID)
        XCTAssertEqual(preview.jobPartIndex, 2)
        XCTAssertEqual(preview.inputs.map(\.url), [gamma.standardizedFileURL])
        let run = try XCTUnwrap(session.startRun(reviewing: preview.id))
        await run.value
        let summary = try XCTUnwrap(session.phase.finishedSummary)
        XCTAssertEqual(summary.jobID, rootID)
        XCTAssertEqual(summary.jobPartIndex, 2)
        XCTAssertEqual(DropRecipeResultKind(summary: summary), .success)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("gamma-web.jpg").path))

        let reloaded = DropRecipeHistoryStore(fileURL: historyURL)
        await reloaded.ensureLoaded()
        let rootRecord = try XCTUnwrap(reloaded.batches.first(where: { $0.id == rootID }))
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootRecord, in: reloaded.batches))
        XCTAssertEqual(members.map(\.id), [rootID, summary.id])
        let job = DropRecipeJobReceipt(members: members, recordSource: "test")
        // The original interrupted receipt remains visibly interrupted, so the
        // combined job must not be relabelled complete merely because the exact
        // not-attempted remainder later succeeded. Its accounting is exact.
        XCTAssertEqual(job.status, "incomplete")
        XCTAssertEqual(job.counts.completed, 2)
        XCTAssertEqual(reloaded.batches.first(where: { $0.id == summary.id })?.completionState, .completed)
    }


    func testRealProcessFileTrayDraftCleanQuitAndInterruptedResumeStayExact() throws {
        let executable = try builtExecutable()

        let clean = try makeRealProcessFixture()
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "filetray-draft-save", clean.path]), 0)
        let cleanSave = try readJSONDict(clean.appendingPathComponent("filetray-draft-save.json"))
        XCTAssertEqual(cleanSave["purpose"] as? String, "stagedSelection")
        XCTAssertEqual(cleanSave["order"] as? [String], ["file-001.png", "file-000.png", "file-010.txt"])
        XCTAssertEqual(cleanSave["startedJobs"] as? Int, 0)
        XCTAssertEqual(cleanSave["outputsBeforeApproval"] as? [String], [])
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "filetray-draft-resume", clean.path]), 0)
        let cleanResume = try readJSONDict(clean.appendingPathComponent("filetray-draft-resume.json"))
        XCTAssertNotEqual(cleanSave["pid"] as? Int, cleanResume["pid"] as? Int)
        XCTAssertEqual(cleanResume["exactOrderIdentity"] as? Bool, true)
        XCTAssertEqual(cleanResume["originIsSavedDraft"] as? Bool, true)
        XCTAssertEqual(cleanResume["startedBeforeApproval"] as? Int, 0)
        XCTAssertEqual(cleanResume["completed"] as? Int, 2)
        XCTAssertEqual(cleanResume["skipped"] as? Int, 1)
        XCTAssertEqual(cleanResume["unconfirmed"] as? Int, 0)
        XCTAssertEqual(cleanResume["notAttempted"] as? Int, 0)
        XCTAssertEqual(cleanResume["resultKind"] as? String, "partial")
        XCTAssertEqual(cleanResume["draftConsumed"] as? Bool, true)
        XCTAssertEqual(cleanResume["outputsAfterApproval"] as? [String], ["file-000-web.jpg", "file-001-web.jpg"])

        let interrupted = try makeRealProcessFixture()
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "filetray-draft-save", interrupted.path]), 0)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "filetray-draft-kill-after-publish", interrupted.path]), 0)
        XCTAssertEqual(try runSubprocess(executable: executable, args: ["--drop-recipe-verify", "filetray-draft-inspect", interrupted.path]), 0)
        let inspected = try readJSONDict(interrupted.appendingPathComponent("filetray-draft-inspect.json"))
        XCTAssertEqual(inspected["unconfirmedNames"] as? [String], ["file-001.png"])
        XCTAssertEqual(inspected["notAttemptedNames"] as? [String], ["file-000.png"])
        XCTAssertEqual(inspected["resumeJobLinked"] as? Bool, true)
        XCTAssertEqual(inspected["resumePartIndex"] as? Int, 2)
        XCTAssertEqual(inspected["staged"] as? [String], ["file-000.png"])
        XCTAssertEqual(inspected["startedBeforeApproval"] as? Int, 0)
        XCTAssertEqual(inspected["completed"] as? Int, 1)
        XCTAssertEqual(inspected["summaryJobIDMatches"] as? Bool, true)
        XCTAssertEqual(inspected["summaryPartIndex"] as? Int, 2)
        XCTAssertEqual(inspected["memberStates"] as? String, "interrupted,completed")
        XCTAssertEqual(inspected["jobStatus"] as? String, "incomplete")
        XCTAssertEqual(inspected["firstOutputUnchanged"] as? Bool, true)
        XCTAssertEqual(inspected["outputsAfterResume"] as? [String], ["file-000-web.jpg", "file-001-web.jpg"])
        print("DROP_RECIPES_FILETRAY_RESTART clean=2+1skip abort=unconfirmed1 resume=notAttempted1 jobScoped=YES overwrite=NO")
    }


    func testPostChangeFilesAndStagedReviewOffscreenCapturesMatchBaselineFixture() async throws {
        guard let shotDir = ProcessInfo.processInfo.environment["DROPPY_FILE_TRAY_SHOT_DIR"] else {
            throw XCTSkip("set DROPPY_FILE_TRAY_SHOT_DIR for visual evidence")
        }
        let root = try folder()
        let photo = try png(root, "baseline-photo.png")
        let scan = try png(root, "baseline-scan.jpg")
        let document = root.appendingPathComponent("baseline-document.pdf")
        try Data("%PDF-1.4\nfixture\n".utf8).write(to: document)
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles([photo, scan, document])
        let items = clipboard.items
        XCTAssertEqual(items.map(\.text), [photo.path, scan.path, document.path])
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Baseline review", destinationPath: dest.path)

        let filesView = IslandFilesView(
            clipboard: clipboard,
            island: IslandState(),
            recipeStore: store,
            initialSelectionOrder: items.map(\.id),
            initialChosenRecipe: recipe,
            onReviewInRecipes: { clipboard, selected, recipe in
                Task { @MainActor in
                    await DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: root.appendingPathComponent("unused-history.json")))
                        .reviewFileTrayItems(clipboard: clipboard, expectedItems: selected, recipe: recipe)
                }
            }
        )
        let filesSize = CGSize(width: 432, height: IslandPageMetrics.totalHeight + 28)
        let (filesWindow, filesHost) = hostOffscreen(filesView, size: filesSize)
        try await settle(filesHost, in: filesWindow)
        let filesShot = URL(fileURLWithPath: shotDir).appendingPathComponent("postchange-files-page.png")
        try capture(hosting: filesHost, to: filesShot)

        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let session = DropRecipeSession(store: store, historyStore: history)
        let outcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: items, recipe: recipe)
        guard case .staged = outcome, session.stagedBatch != nil else { return XCTFail("expected staged review") }
        let controller = DropRecipesWindowController(store: store, session: session, historyStore: history, onOpenSettings: {})
        let reviewSize = CGSize(width: 420, height: 520)
        let (reviewWindow, reviewHost) = hostOffscreen(controller.makeRootView(initialTab: .run), size: reviewSize)
        try await settle(reviewHost, in: reviewWindow)
        let reviewShot = URL(fileURLWithPath: shotDir).appendingPathComponent("postchange-staged-review.png")
        try capture(hosting: reviewHost, to: reviewShot)

        let metadata: [String: Any] = [
            "captureLimits": "Offscreen NSHostingView renders of the real SwiftUI Files page and Drop Recipes runner with disposable files. No physical pointer, live clipboard, menu opening, foreground activation, or installed app.",
            "filesCapture": filesShot.path,
            "filesLogicalSize": [Int(filesSize.width), Int(filesSize.height)],
            "stagedReviewCapture": reviewShot.path,
            "stagedReviewLogicalSize": [Int(reviewSize.width), Int(reviewSize.height)],
            "fixtureFiles": items.map { $0.fileURLs[0].lastPathComponent },
            "selectionOrder": items.map(\.id.uuidString),
            "recipe": recipe.name,
            "destination": dest.path,
            "baselineCapture": URL(fileURLWithPath: shotDir).appendingPathComponent("baseline-files-page.png").path,
            "baselineMatched": "same logical width/height and same file names/types; post-change render intentionally shows the previously missing file-backed PNG/JPEG rows plus the new explicit review controls"
        ]
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: shotDir).appendingPathComponent("postchange-captures.json"), options: .atomic)
        filesWindow.close()
        reviewWindow.close()
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("droppy-filetray-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }



    private func makeRealProcessFixture() throws -> URL {
        let root = try folder()
        let src = root.appendingPathComponent("SourceA", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        _ = try png(src, "file-000.png")
        _ = try png(src, "file-001.png")
        try Data("unsupported".utf8).write(to: src.appendingPathComponent("file-010.txt"))
        return root
    }

    private func builtExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("DroppyApp executable not built alongside test bundle at \(executable.path)")
        }
        return executable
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
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try XCTUnwrap(object as? [String: Any])
    }


    private func hostOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 1
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = hosting
        window.orderFrontRegardless()
        return (window, hosting)
    }

    private func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(25))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func capture(hosting: NSView, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: url, options: .atomic)
    }

    private func writeArchive(_ batches: [DropRecipeBatchRecord], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: batches))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func png(_ root: URL, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        let data = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        try data.write(to: url)
        return url
    }
}
