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
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            if let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            }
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
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let alpha = srcA.appendingPathComponent("alpha.png")
        let beta = srcA.appendingPathComponent("beta.png")
        let gamma = srcA.appendingPathComponent("gamma.png")
        try writeImage(to: alpha, width: 2000, height: 1000, type: .png, color: .systemBlue)
        try writeImage(to: beta, width: 1600, height: 1600, type: .png, color: .systemGreen)
        try writeImage(to: gamma, width: 1200, height: 800, type: .png, color: .systemPurple)

        let hashesBefore = try Dictionary(uniqueKeysWithValues: [alpha, beta, gamma].map { ($0, try sha256($0)) })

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
        XCTAssertEqual(rec["revealVerifiedBeforeRemainder"] as? [String], ["alpha-web.jpg"],
                       "must never infer or adopt beta-web.jpg without a durable receipt")
        XCTAssertEqual(rec["stagedRemainderSources"] as? [String], ["gamma.png"],
                       "ambiguous unconfirmed beta.png must be excluded from remaining preview")
        XCTAssertEqual(rec["unconfirmedNames"] as? [String], ["beta.png"])
        XCTAssertEqual(rec["remainderSucceededNames"] as? [String], ["gamma-web.jpg"])

        // Prove zero overwrites, zero deletion of beta-web.jpg, and untouched source hashes!
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted(),
                       ["alpha-web.jpg", "beta-web.jpg", "gamma-web.jpg"])
        XCTAssertEqual(try sha256(alphaOut), alphaOutHash)
        XCTAssertEqual(try sha256(betaOut), betaOutHash, "published-before-receipt output must stay byte-for-byte intact")
        for (src, h) in hashesBefore {
            XCTAssertEqual(try sha256(src), h)
        }
        print("DROP_RECIPES_PUBLISH_BOUNDARY pid1=\(pid1) pid2=\(pid2) menuFSChecks=0 unconfirmed=beta.png staged=gamma.png intactOutputs=alpha-web.jpg,beta-web.jpg,gamma-web.jpg")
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
        legacyStore.ensureLoaded()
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
        _ = legacyStore.storage.upsert(inProgressBatch)

        // Reload as on relaunch -> normalizes `.inProgress` to `.interrupted` with beta = `.unconfirmed`.
        let defaults = TestDefaults.make().defaults
        let recipeStore = DropRecipeStore(defaults: defaults)
        let historyStore = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: recipeStore, historyStore: historyStore, revealOutputs: { _ in })
        historyStore.ensureLoaded()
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
        session.deleteHistoryBatch(id: interrupted.id)
        XCTAssertFalse(historyStore.batches.contains(where: { $0.id == interrupted.id }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: alphaOut.path), "clear must never delete saved outputs")
        XCTAssertTrue(FileManager.default.fileExists(atPath: betaOut.path), "clear must never delete unconfirmed files")
    }

    // MARK: - 4. Explicit persistence error reporting, zero menu I/O, and same-size UI captures

    func testPersistenceFailureSurfacesExplicitErrorAndCapturesSameSizeInterruptedUIShots() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("Src", isDirectory: true)
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        let roHistoryDir = root.appendingPathComponent("ReadOnlyHistory", isDirectory: true)
        let roHistoryFile = roHistoryDir.appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: roHistoryDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roHistoryDir.path) }

        let img = src.appendingPathComponent("shot.png")
        try writeImage(to: img, width: 1000, height: 600, type: .png, color: .systemTeal)

        // Lock history directory read-only so atomic persistence fails explicitly.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roHistoryDir.path)

        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        let roHistory = DropRecipeHistoryStore(fileURL: roHistoryFile)
        let session = DropRecipeSession(store: store, historyStore: roHistory, pickDestination: { _ in dest }, revealOutputs: { _ in })
        session.chooseDestination()
        session.stageFiles([img])

        let runTask = try XCTUnwrap(session.startRun())
        await runTask.value
        XCTAssertNotNil(roHistory.persistenceError, "persistence failure must be surfaced explicitly rather than silently promising recovery")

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
        _ = shotHistory.record(batch)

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

    private func runSubprocess(executable: URL, args: [String]) throws -> Int32 {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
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
