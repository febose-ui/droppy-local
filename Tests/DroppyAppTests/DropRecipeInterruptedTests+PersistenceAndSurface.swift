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
}
