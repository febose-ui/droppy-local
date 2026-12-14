import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
extension DropRecipeReceiptTests {
    /// The lone-root gap: part 1 archived with zero continuations, durable
    /// draft proven by persisted jobID — the Recent card itself offers
    /// "Review saved remainder". Offscreen, English and Portuguese.
    func testLoneRootRemainderButtonRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Lone Root", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-job", destinationPath: nil)
        // Exactly the gap state: one root batch, no continuation records.
        let lone = batch(recipe: recipe,
                         reports: [report("one.png", status: .succeeded(
                             outputURL: URL(fileURLWithPath: "/tmp/one-job.jpg"), width: 20, height: 20))],
                         unapprovedReadyCount: 1)
        try writeArchive([lone], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        XCTAssertNil(DropRecipeJobReceipt.members(for: lone, in: history.batches),
                     "fixture must reproduce the lone-root gap")

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        let draftStorage = DropRecipeHistoryStorage(fileURL: archive)
        _ = try await draftStorage.saveDraft(recipe: draftRecipe,
                                             destinationIdentity: FileIdentity.current(for: destDir),
                                             inputs: DropRecipeInput.stage([remainderFile]),
                                             limit: 1, jobID: lone.id, replacing: nil)

        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        XCTAssertNotNil(session.recentRemainderHandoff(for: lone, in: history.batches))

        let (window, host) = hostOffscreen(
            DropRecipesQuickView(store: session.store, session: session,
                                 historyStore: history, initialTab: .recent,
                                 onOpenSettings: {}),
            size: CGSize(width: 560, height: 640)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "lone-root preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("lone-root-remainder-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("lone-root-remainder-pt.png"))
        }
    }

    /// The removal classifier: proven job members gate the confirmation,
    /// everything else stays an ordinary single-batch delete.
    func testHistoryRemovalImpactClassifiesLinkedAndStandalone() throws {
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let root = batch(recipe: recipe,
                         reports: [report("a.png", status: .succeeded(
                             outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                         finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          finishedAt: t0.addingTimeInterval(60), jobID: root.id,
                          jobPartIndex: 2)
        let part3 = batch(recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          finishedAt: t0.addingTimeInterval(120), jobID: root.id,
                          jobPartIndex: 3)
        let lone = batch(recipe: recipe, reports: [], finishedAt: t0.addingTimeInterval(10))
        let unrelated = batch(recipe: recipe, reports: [], finishedAt: t0.addingTimeInterval(20))
        let dangling = batch(recipe: recipe, reports: [],
                             finishedAt: t0.addingTimeInterval(30), jobID: UUID())
        let archive = [root, part2, part3, lone, unrelated, dangling]

        let rootImpact = DropRecipeJobReceipt.removalImpact(for: root, in: archive)
        XCTAssertEqual(rootImpact.members?.count, 3)
        XCTAssertTrue(rootImpact.isRoot)
        XCTAssertNil(rootImpact.partIndex)

        let midImpact = DropRecipeJobReceipt.removalImpact(for: part2, in: archive)
        XCTAssertEqual(midImpact.members?.count, 3)
        XCTAssertFalse(midImpact.isRoot)
        XCTAssertEqual(midImpact.partIndex, 2)

        XCTAssertNil(DropRecipeJobReceipt.removalImpact(for: lone, in: archive).members)
        XCTAssertNil(DropRecipeJobReceipt.removalImpact(for: unrelated, in: archive).members)
        XCTAssertNil(DropRecipeJobReceipt.removalImpact(for: dangling, in: archive).members,
                     "a dangling link reaches no provable job")
    }

    /// Middle-part removal through the real Recent action path: request →
    /// pending → cancel → request → confirm removes ONLY that archive entry;
    /// the surviving job reports the proven gap honestly after relaunch and
    /// the saved draft plus unrelated records stay untouched.
    func testHistoryRemovalMiddlePartConfirmLeavesTruthfulGap() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 1,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        let part3 = batch(recipe: recipe,
                          reports: [report("c.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/c-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(120), jobID: rootPart.id,
                          jobPartIndex: 3)
        let unrelated = batch(recipe: recipe, reports: [],
                              finishedAt: t0.addingTimeInterval(10))
        try writeArchive([rootPart, part2, part3, unrelated], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        // Seed a durable remainder proven to this job — removal must never
        // touch it.
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: rootPart.id, replacing: nil)
        await session.ensureDraftLoaded()

        // Standalone entries still delete immediately — no confirmation.
        let removedUnrelated = await session.requestHistoryRemoval(for: unrelated)
        XCTAssertTrue(removedUnrelated)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.count, 3)

        // The linked middle part waits for explicit confirmation.
        let requestedPart2 = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedPart2)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertEqual(pending.batchID, part2.id)
        XCTAssertEqual(pending.impact.partIndex, 2)
        XCTAssertEqual(pending.impact.members?.count, 3)
        XCTAssertFalse(pending.remainderShortcut)
        XCTAssertEqual(history.batches.count, 3, "request alone must not remove anything")

        // Cancel leaves every record untouched.
        session.cancelHistoryRemoval()
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.count, 3)

        // Confirm removes only the middle entry's archive row.
        let requestedAgain = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedAgain)
        let confirmed = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmed)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(Set(history.batches.map(\.id)), [rootPart.id, part3.id])

        // The saved remainder survives untouched.
        guard case .saved(let savedDraft) = await history.storage.loadDraft() else {
            return XCTFail("saved remainder draft must survive history removal")
        }
        XCTAssertEqual(savedDraft.jobID, rootPart.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: remainderFile.path))

        // Relaunch: the surviving job reports the proven gap — never complete.
        let reader = DropRecipeHistoryStore(fileURL: archive)
        await reader.ensureLoaded()
        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: rootPart, in: reader.batches))
        XCTAssertEqual(members.map(\.id), [rootPart.id, part3.id])
        let job = DropRecipeJobReceipt(members: members)
        XCTAssertEqual(job.status, "incomplete")
        XCTAssertEqual(job.missingPartIndices, [2])
        XCTAssertFalse(job.coverageProven)
    }

    /// Removing a proven job root leaves the continuation records in Recent
    /// as honest singles — the combined job view is gone, the saved draft
    /// and every file stay, and the surviving card can still reach the
    /// proven remainder through persisted jobID.
    func testHistoryRemovalRootOrphansJobButKeepsDraftAndFiles() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        try writeArchive([rootPart, part2], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: rootPart.id, replacing: nil)
        await session.ensureDraftLoaded()

        let requestedRoot = await session.requestHistoryRemoval(for: rootPart)
        XCTAssertFalse(requestedRoot)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertTrue(pending.impact.isRoot)
        XCTAssertEqual(pending.impact.members?.count, 2)
        XCTAssertEqual(DropRecipeSession.historyRemovalMessage(for: pending),
                       """
                       This entry anchors a multi-part job. Removing only it leaves 1 other part(s) in Recent as individual entries — the combined job view and job receipt will no longer include them. Source files, exported outputs, and saved remainders are not deleted.
                       """)

        let confirmedRoot = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmedRoot)
        XCTAssertEqual(history.batches.map(\.id), [part2.id])

        // The continuation stays as an honest single — no job claim.
        XCTAssertNil(DropRecipeJobReceipt.members(for: part2, in: history.batches))
        // Its persisted jobID still reaches the proven saved remainder.
        XCTAssertNotNil(session.recentRemainderHandoff(for: part2, in: history.batches))
        guard case .saved = await history.storage.loadDraft() else {
            return XCTFail("saved remainder draft must survive root removal")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: remainderFile.path))
    }

    /// A confirmation captured against one archive generation refuses once
    /// the archive moved — nothing is removed, including unrelated entries.
    func testHistoryRemovalStaleConfirmationRefusesWithoutTouching() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        try writeArchive([rootPart, part2], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })
        await session.ensureDraftLoaded()

        let requestedStale = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedStale)
        XCTAssertNotNil(session.pendingHistoryRemoval)

        // The archive moves before the user confirms — the captured
        // generation no longer matches, so the delete must refuse.
        await session.deleteHistoryBatch(id: rootPart.id)
        XCTAssertEqual(history.batches.map(\.id), [part2.id])

        let confirmedStale = await session.confirmHistoryRemoval()
        XCTAssertFalse(confirmedStale)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.map(\.id), [part2.id],
                       "stale confirmation must not remove anything")
        XCTAssertNotNil(session.actionNotice)
    }

    /// A lone root with a proven saved remainder confirms through the same
    /// gate — the draft survives — while a lone root without one deletes
    /// immediately like any single batch.
    func testHistoryRemovalLoneRootRemainderAndStandalone() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let lone = batch(recipe: recipe,
                         reports: [report("a.png", status: .succeeded(
                             outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                         unapprovedReadyCount: 1)
        let plain = batch(recipe: recipe, reports: [],
                          finishedAt: Date(timeIntervalSince1970: 1_700_000_100))
        try writeArchive([lone, plain], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: lone.id, replacing: nil)
        await session.ensureDraftLoaded()

        // The plain single deletes immediately — the foreign-job draft
        // must not gate it.
        let removedPlain = await session.requestHistoryRemoval(for: plain)
        XCTAssertTrue(removedPlain)
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.map(\.id), [lone.id])

        // The lone root with a proven remainder waits for confirmation.
        let requestedLone = await session.requestHistoryRemoval(for: lone)
        XCTAssertFalse(requestedLone)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertTrue(pending.remainderShortcut)
        XCTAssertNil(pending.impact.members)
        XCTAssertTrue(DropRecipeSession.historyRemovalMessage(for: pending).contains("saved remainder"))
        XCTAssertTrue(DropRecipeSession.historyRemovalMessage(for: pending).contains("not deleted"))

        let confirmedLone = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmedLone)
        XCTAssertTrue(history.batches.isEmpty)
        guard case .saved = await history.storage.loadDraft() else {
            return XCTFail("saved remainder draft must survive lone-root removal")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: remainderFile.path))
    }

    /// Confirmation copy stays plain in English and Portuguese: what is
    /// forgotten, what remains, and that files and saved remainders stay.
    func testHistoryRemovalMessagesEnglishAndPortuguese() throws {
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let root = batch(recipe: recipe, reports: [],
                         finishedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let part2 = batch(recipe: recipe, reports: [],
                          finishedAt: Date(timeIntervalSince1970: 1_700_000_060),
                          jobID: root.id, jobPartIndex: 2)
        let members = [root, part2]

        let rootPending = DropRecipeSession.PendingHistoryRemoval(
            batchID: root.id, archiveRevision: 0,
            impact: DropRecipeJobReceipt.removalImpact(for: root, in: members),
            remainderShortcut: false)
        let partPending = DropRecipeSession.PendingHistoryRemoval(
            batchID: part2.id, archiveRevision: 0,
            impact: DropRecipeJobReceipt.removalImpact(for: part2, in: members),
            remainderShortcut: false)
        let remainderPending = DropRecipeSession.PendingHistoryRemoval(
            batchID: root.id, archiveRevision: 0,
            impact: DropRecipeJobReceipt.removalImpact(for: root, in: [root]),
            remainderShortcut: true)

        let rootEN = DropRecipeSession.historyRemovalMessage(for: rootPending)
        XCTAssertTrue(rootEN.contains("anchors a multi-part job"))
        XCTAssertTrue(rootEN.contains("1 other part(s)"))
        XCTAssertTrue(rootEN.contains("not deleted"))
        let partEN = DropRecipeSession.historyRemovalMessage(for: partPending)
        XCTAssertTrue(partEN.contains("approved part 2"))
        XCTAssertTrue(partEN.contains("show the gap"))
        let remainderEN = DropRecipeSession.historyRemovalMessage(for: remainderPending)
        XCTAssertTrue(remainderEN.contains("saved remainder"))
        XCTAssertTrue(remainderEN.contains("Recent shortcut"))

        L10n.applyOverride("pt-PT")
        let rootPT = DropRecipeSession.historyRemovalMessage(for: rootPending)
        XCTAssertTrue(rootPT.contains("trabalho multi-parte"))
        XCTAssertTrue(rootPT.contains("não são eliminados"))
        let partPT = DropRecipeSession.historyRemovalMessage(for: partPending)
        XCTAssertTrue(partPT.contains("parte aprovada 2"))
        let remainderPT = DropRecipeSession.historyRemovalMessage(for: remainderPending)
        XCTAssertTrue(remainderPT.contains("restante guardado"))
        XCTAssertTrue(remainderPT.contains("atalho"))
        L10n.applyOverride(nil)
    }

    /// The gate driven through the real Recent window: hosting the actual
    /// controller root view, the same request the trash button issues sets
    /// `pendingHistoryRemoval` (the alert's isPresented source), cancel
    /// clears it without touching the archive, and confirm removes only the
    /// captured entry. Modal alert chrome does not render inside an
    /// offscreen host, so captures show the underlying Recent list; the
    /// pending state and archive effects are asserted directly.
    func testHistoryRemovalGateThroughRecentWindowOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gate", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             unapprovedReadyCount: 1, finishedAt: t0)
        let part2 = batch(recipe: recipe,
                          reports: [report("b.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                          jobPartIndex: 2)
        try writeArchive([rootPart, part2], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let uiStore = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let session = DropRecipeSession(
            store: uiStore, historyStore: history, revealOutputs: { _ in })

        // Seed the durable remainder up front — hosting loads draft state
        // once, so it must exist before the view appears. Proven by
        // persisted jobID it never changes the linked-member gate above.
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let destDir = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let remainderFile = srcDir.appendingPathComponent("rem-1.png")
        try Data("remainder".utf8).write(to: remainderFile)
        let draftRecipe = DropRecipe(name: recipe.name, maxEdge: recipe.maxEdge,
                                     outputFormat: recipe.outputFormat, quality: recipe.quality,
                                     suffix: recipe.suffix, destinationPath: destDir.path)
        _ = try await history.storage.saveDraft(
            recipe: draftRecipe, destinationIdentity: FileIdentity.current(for: destDir),
            inputs: DropRecipeInput.stage([remainderFile]),
            limit: 1, jobID: rootPart.id, replacing: nil)
        await session.ensureDraftLoaded()

        let controller = DropRecipesWindowController(
            store: uiStore, session: session, historyStore: history, onOpenSettings: {})
        let (window, host) = hostOffscreen(
            controller.makeRootView(initialTab: .recent), size: CGSize(width: 560, height: 720))
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "recent view must stay offscreen")

        // Same call the trash button issues — a proven job member waits.
        let requested = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requested)
        let pending = try XCTUnwrap(session.pendingHistoryRemoval)
        XCTAssertEqual(pending.batchID, part2.id)
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("history-removal-gate-en.png"))
        }

        // Cancel through the alert's binding path — nothing is removed.
        session.cancelHistoryRemoval()
        XCTAssertNil(session.pendingHistoryRemoval)
        XCTAssertEqual(history.batches.count, 2)

        // Confirm removes only the captured archive entry.
        let requestedAgain = await session.requestHistoryRemoval(for: part2)
        XCTAssertFalse(requestedAgain)
        let confirmed = await session.confirmHistoryRemoval()
        XCTAssertTrue(confirmed)
        XCTAssertEqual(history.batches.map(\.id), [rootPart.id])

        // Portuguese pass: the surviving lone root now anchors a proven
        // saved remainder, so the same request waits for confirmation.
        L10n.applyOverride("pt-PT")
        let requestedLone = await session.requestHistoryRemoval(for: rootPart)
        XCTAssertFalse(requestedLone)
        XCTAssertEqual(session.pendingHistoryRemoval?.remainderShortcut, true)
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("history-removal-gate-pt.png"))
        }
        session.cancelHistoryRemoval()
        L10n.applyOverride(nil)
    }
}
