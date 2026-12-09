import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
extension DropRecipeReceiptTests {

    func testJobResultsScopeResolvesOnlyProvenMembersAndInvalidates() throws {
        let recipe = DropRecipe(name: "Scoped", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("a.png", status: .succeeded(
                                 outputURL: URL(fileURLWithPath: "/tmp/a-w.jpg"), width: 8, height: 8))],
                             finishedAt: t0)
        let continuation = batch(recipe: recipe,
                                 reports: [report("b.png", status: .succeeded(
                                     outputURL: URL(fileURLWithPath: "/tmp/b-w.jpg"), width: 8, height: 8))],
                                 unapprovedReadyCount: 0,
                                 finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id,
                                 jobPartIndex: 2)
        // Same-recipe batches without provenance must never join the scope.
        let unrelated = batch(recipe: recipe,
                              reports: [report("unrelated.png", status: .succeeded(
                                  outputURL: URL(fileURLWithPath: "/tmp/u-w.jpg"), width: 8, height: 8))],
                              finishedAt: t0.addingTimeInterval(30))
        let orphan = batch(recipe: recipe, reports: [],
                           finishedAt: t0.addingTimeInterval(40), jobID: UUID())
        let archive = [rootPart, continuation, unrelated, orphan]

        // Opening from either member resolves the same canonical scope.
        let fromRoot = try XCTUnwrap(DropRecipeJobResultsScope.open(for: rootPart, in: archive))
        let fromContinuation = try XCTUnwrap(DropRecipeJobResultsScope.open(for: continuation, in: archive))
        XCTAssertEqual(fromRoot, fromContinuation)
        XCTAssertEqual(fromRoot.rootID, rootPart.id)
        XCTAssertEqual(fromRoot.members, [rootPart, continuation])
        XCTAssertEqual(fromRoot.partLabel(for: rootPart)?.index, 1)
        XCTAssertEqual(fromRoot.partLabel(for: continuation)?.index, 2)
        XCTAssertNil(fromRoot.partLabel(for: unrelated))
        XCTAssertNil(DropRecipeJobResultsScope.open(for: unrelated, in: archive))
        XCTAssertNil(DropRecipeJobResultsScope.open(for: orphan, in: archive))

        // An unrelated archive append keeps the scope valid.
        let appended = archive + [batch(recipe: recipe, reports: [], finishedAt: t0.addingTimeInterval(90))]
        XCTAssertNotNil(fromRoot.resolve(in: appended))

        // Root vanished, membership moved, or member record rewritten all fail.
        XCTAssertNil(fromRoot.resolve(in: archive.filter { $0.id != rootPart.id }))
        XCTAssertNil(fromRoot.resolve(in: [rootPart]))
        XCTAssertNil(fromRoot.resolve(in: archive.filter { $0.id != continuation.id }))
        var rewritten = archive
        rewritten[1] = batch(recipe: recipe, reports: continuation.reports,
                             finishedAt: continuation.finishedAt, jobID: rootPart.id)
        XCTAssertNil(fromRoot.resolve(in: rewritten),
                     "a rewritten member record (new batch id) breaks the pinned scope")
        XCTAssertTrue(fromRoot.isComplete)
        XCTAssertEqual(fromRoot.counts.completed, 2)
    }

    func testJobResultsBrowseAndSearchStayInsideJob() throws {
        let recipe = DropRecipe(name: "Scoped", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-w", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let rootPart = batch(recipe: recipe,
                             reports: [report("alpha.png", status: .succeeded(
                                             outputURL: URL(fileURLWithPath: "/tmp/alpha-w.jpg"), width: 8, height: 8)),
                                      report("beta.png", status: .failed(reason: "denied"))],
                             finishedAt: t0)
        let continuation = batch(recipe: recipe,
                                 reports: [report("gamma.png", status: .succeeded(
                                     outputURL: URL(fileURLWithPath: "/tmp/gamma-w.jpg"), width: 8, height: 8)),
                                          report("delta.png", status: .notAttempted)],
                                 finishedAt: t0.addingTimeInterval(60), jobID: rootPart.id)
        let unrelated = batch(recipe: recipe,
                              reports: [report("unrelated-secret.png", status: .succeeded(
                                  outputURL: URL(fileURLWithPath: "/tmp/us-w.jpg"), width: 8, height: 8))],
                              finishedAt: t0.addingTimeInterval(30))
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(
            for: continuation, in: [rootPart, continuation, unrelated]))
        let snapshot = DropRecipeRecentSearchSnapshot(batches: scope.members)

        // Browse shows every retained member row, grouped root-first.
        let browse = snapshot.browse()
        XCTAssertEqual(browse.groups.map(\.batch.id), [rootPart.id, continuation.id])
        XCTAssertEqual(browse.totalMatchCount, 4)
        XCTAssertEqual(browse.shownMatchCount, 4)

        // Search stays inside the job: the unrelated batch's name cannot match.
        XCTAssertEqual(snapshot.search(query: "unrelated-secret").totalMatchCount, 0)
        XCTAssertEqual(snapshot.search(query: "gamma").groups.map(\.batch.id), [continuation.id])
        XCTAssertEqual(snapshot.search(query: "alpha", filter: .completed).totalMatchCount, 1)
        XCTAssertEqual(snapshot.search(query: "beta", filter: .completed).totalMatchCount, 0,
                       "the outcome filter still applies inside the scope")

        // Whole-archive search still finds the unrelated batch — scope is opt-in.
        let all = DropRecipeRecentSearchSnapshot(batches: [rootPart, continuation, unrelated])
        XCTAssertEqual(all.search(query: "unrelated-secret").totalMatchCount, 1)
    }

    func testJobResultsPreviewRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Job Results", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-job", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-job.jpg"), width: 20, height: 20)),
                                   report("two.png", status: .failed(reason: "denied"))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("three.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/three-job.jpg"), width: 20, height: 20))],
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id)
        let unrelated = batch(recipe: recipe,
                              reports: [report("unrelated-secret.png", status: .succeeded(
                                  outputURL: URL(fileURLWithPath: "/tmp/u-job.jpg"), width: 20, height: 20))],
                              finishedAt: t0.addingTimeInterval(30))
        try writeArchive([first, second, unrelated], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(for: first, in: history.batches))
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let (window, host) = hostOffscreen(
            DropRecipeRecentSearchView(session: session, historyStore: history,
                                       compact: false, initiallyOpen: true,
                                       initialJobScope: scope),
            size: CGSize(width: 620, height: 720)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "job results preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-results-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-results-pt.png"))
        }
    }

    /// A job scope over history with a proven-missing middle part: retained
    /// parts keep approved labels, the gap is an explicit Missing row, and the
    /// header never claims a total it can't prove — offscreen EN + pt-PT.
    func testJobResultsGappedScopeRendersMissingPartOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Gapped Job", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-gap", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-gap.jpg"), width: 20, height: 20))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("two.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/two-gap.jpg"), width: 20, height: 20))],
                           unapprovedReadyCount: 0,
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id,
                           jobPartIndex: 2)
        let third = batch(recipe: recipe,
                          reports: [report("three.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/three-gap.jpg"), width: 20, height: 20))],
                          unapprovedReadyCount: 0,
                          finishedAt: t0.addingTimeInterval(120), jobID: first.id,
                          jobPartIndex: 3)
        try writeArchive([first, second, third], to: archive)
        // Real removal of the middle approved part, then reload — the scope
        // must show the gap explicitly instead of renumbering part 3.
        let writer = DropRecipeHistoryStore(fileURL: archive)
        await writer.ensureLoaded()
        await writer.remove(id: second.id)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(for: first, in: history.batches))
        XCTAssertEqual(scope.missingPartIndices, [2])
        XCTAssertFalse(scope.isComplete)
        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })

        let (window, host) = hostOffscreen(
            DropRecipeRecentSearchView(session: session, historyStore: history,
                                       compact: false, initiallyOpen: true,
                                       initialJobScope: scope),
            size: CGSize(width: 620, height: 720)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "gapped scope preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-scope-gapped-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-scope-gapped-pt.png"))
        }
    }

    /// The scoped saved-remainder handoff renders the exact durable draft only
    /// when its persisted jobID proves membership in the viewed job — offscreen,
    /// in English and Portuguese, with the explicit review affordance visible.
    func testJobRemainderPreviewRendersEnglishAndPortugueseOffscreen() async throws {
        let root = try makeFolder()
        let archive = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        let recipe = DropRecipe(name: "Job Results", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.8, suffix: "-job", destinationPath: nil)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = batch(recipe: recipe,
                          reports: [report("one.png", status: .succeeded(
                              outputURL: URL(fileURLWithPath: "/tmp/one-job.jpg"), width: 20, height: 20))],
                          unapprovedReadyCount: 1, finishedAt: t0)
        let second = batch(recipe: recipe,
                           reports: [report("two.png", status: .succeeded(
                               outputURL: URL(fileURLWithPath: "/tmp/two-job.jpg"), width: 20, height: 20))],
                           finishedAt: t0.addingTimeInterval(60), jobID: first.id)
        try writeArchive([first, second], to: archive)
        let history = DropRecipeHistoryStore(fileURL: archive)
        await history.ensureLoaded()
        let scope = try XCTUnwrap(DropRecipeJobResultsScope.open(for: first, in: history.batches))

        // Seed the durable remainder through the real storage path: one saved
        // file proven to belong to this job by persisted root id.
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
                                             limit: 1, jobID: first.id, replacing: nil)

        let defaults = TestDefaults.make().defaults
        let session = DropRecipeSession(
            store: DropRecipeStore(defaults: defaults), historyStore: history,
            revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        XCTAssertEqual(session.jobRemainderHandoff(rootID: scope.rootID).records.count, 1)

        let (window, host) = hostOffscreen(
            DropRecipeRecentSearchView(session: session, historyStore: history,
                                       compact: false, initiallyOpen: true,
                                       initialJobScope: scope),
            size: CGSize(width: 620, height: 900)
        )
        try await settle(host, in: window)
        XCTAssertLessThan(window.frame.origin.x, -1000, "remainder preview must stay offscreen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-remainder-en.png"))
        }

        L10n.applyOverride("pt-PT")
        try await settle(host, in: window)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_RECEIPT_SHOT_DIR"] {
            try capture(hosting: host, to: URL(fileURLWithPath: shotDir)
                .appendingPathComponent("job-remainder-pt.png"))
        }
    }
}
