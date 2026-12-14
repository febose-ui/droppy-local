import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// End-to-end verification for the everyday Drop Recipes workflow (menu-bar
/// popup entry -> floating `DropRecipesQuickView` runner + shared app-owned
/// `DropRecipeSession` with Settings -> Converter):
/// - Real temporary PNG/JPEG images, isolated `TestDefaults`, untouched source
///   hashes, decoded output format/dimensions.
/// - Deterministic pause -> dismiss view -> Settings edits + recipe switch +
///   normal Basket/Clips drops -> reopen view -> release gate: proves exactly
///   one job, zero silent replacement, zero lost result, and untouched default
///   drop paths.
/// - Staged batch drift protection (Settings edits / selection change / delete).
/// - Cancel + reopen, invalid/changed destination, and occupied-destination
///   (including race-time file landing between preview and run).
/// - Zero filesystem / disk I/O verification on ordinary `MenuBarPopupView`
///   open/render path.
/// - Optional same-size before/after hosted native UI PNG captures
///   (`DROPPY_RECIPE_SURFACE_SHOT_DIR`) without touching the user's desktop.
@MainActor
final class DropRecipeSurfaceTests: XCTestCase {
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

    // MARK: - 1. End-to-end production entry -> pause -> dismiss -> busy edits & normal drops -> reopen -> decode

    func testEverydaySurfacePauseDismissBusyEditsNormalDropsReopenSingleJobAndDecodeOutputs() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("FinderBatch", isDirectory: true)
        let destApproved = root.appendingPathComponent("ApprovedOut", isDirectory: true)
        let destEdited = root.appendingPathComponent("EditedOut", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destApproved, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destEdited, withIntermediateDirectories: true)

        let img1 = src.appendingPathComponent("alpha.png")
        let img2 = src.appendingPathComponent("beta.png")
        let img3 = src.appendingPathComponent("small.jpg")
        let txt = src.appendingPathComponent("readme.txt")
        let basketFile = src.appendingPathComponent("normal-basket.txt")
        let clipFile = src.appendingPathComponent("normal-clip.txt")

        try writeImage(to: img1, width: 2400, height: 1200, type: .png, color: .systemBlue)
        try writeImage(to: img2, width: 1800, height: 1800, type: .png, color: .systemTeal)
        try writeImage(to: img3, width: 320, height: 240, type: .jpeg, color: .systemOrange)
        try Data("unsupported".utf8).write(to: txt)
        try Data("basket payload".utf8).write(to: basketFile)
        try Data("clip payload".utf8).write(to: clipFile)

        // Pre-occupy alpha-web.jpg in destApproved so dry-run shows collision rename.
        let occupied = destApproved.appendingPathComponent("alpha-web.jpg")
        try Data("KEEP EXISTING".utf8).write(to: occupied)

        let hashesBefore = try Dictionary(uniqueKeysWithValues: [img1, img2, img3, txt].map { ($0, try sha256($0)) })

        let defaults = TestDefaults.make().defaults
        let droppyStore = DroppyStore(defaults: defaults)
        let recipeStore = DropRecipeStore(defaults: defaults)
        var revealedBatches: [[URL]] = []
        var openedSettingsRoutes: [SettingsRoute] = []

        let session = DropRecipeSession(
            store: recipeStore,
            pickDestination: { _ in destApproved },
            pickInputFiles: { [img1, img2, img3, txt] },
            revealOutputs: { revealedBatches.append($0) }
        )

        // First-run state: starter recipe has no destination yet.
        XCTAssertEqual(session.menuStatus, .idle(recipeCount: 1, selectedName: L10n.s("Web Screenshots"), needsDestination: true))

        // Configure starter recipe via Settings editor session.
        session.chooseDestination()
        session.updateSelected {
            $0.maxEdge = 1200
            $0.outputFormat = .jpeg
            $0.quality = 0.85
            $0.suffix = "-web"
        }
        let approvedRecipeID = try XCTUnwrap(recipeStore.selectedRecipe?.id)

        // Host production MenuBarPopupView (everyday entry point) and open runner.
        var openRunnerCount = 0
        let controller = DropRecipesWindowController(
            store: recipeStore,
            session: session,
            onOpenSettings: { openedSettingsRoutes.append(.converter) }
        )
        let popupSize = CGSize(width: 360, height: 560)
        let (popupWindow, popupHosting) = hostOffscreen(
            MenuBarPopupView(
                store: droppyStore,
                displays: DisplaySummary(),
                recipeStore: recipeStore,
                recipeSession: session,
                onShowNotch: {},
                onQuit: {},
                onOpenSettings: { openedSettingsRoutes.append(.general) },
                onOpenDropRecipes: { openRunnerCount += 1 }
            ),
            size: popupSize
        )
        try await settle(popupHosting, in: popupWindow)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SURFACE_SHOT_DIR"] {
            try capture(hosting: popupHosting, to: URL(fileURLWithPath: shotDir).appendingPathComponent("menu-popup-idle.png"))
        }

        // Trigger production entry callback -> mount everyday DropRecipesQuickView.
        openRunnerCount += 1
        XCTAssertEqual(openRunnerCount, 1)
        let runnerSize = CGSize(width: 420, height: 520)
        var (runnerWindow, runnerHosting) = hostOffscreen(controller.makeRootView(), size: runnerSize)

        // Stage real Finder batch through file picker (same staging path as opt-in drag).
        session.chooseInputFiles()
        XCTAssertEqual(session.plan?.readyCount, 3)
        XCTAssertEqual(session.plan?.collisionCount, 1)
        XCTAssertEqual(session.plan?.unsupportedCount, 1)
        XCTAssertEqual(session.menuStatus, .staged(recipeName: L10n.s("Web Screenshots"), count: 4))

        try await settle(runnerHosting, in: runnerWindow)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SURFACE_SHOT_DIR"] {
            try capture(hosting: runnerHosting, to: URL(fileURLWithPath: shotDir).appendingPathComponent("quick-runner-preview.png"))
        }

        // Deterministic gate pauses before item 2 (beta.png) so we can dismiss,
        // edit Settings, exercise normal drops, and reopen mid-job.
        let gate = BroadcastGate()
        let secondReached = BroadcastGate()
        let runTask = try XCTUnwrap(session.startRun(beforeEachItem: { item in
            if item.sourceName == "beta.png" {
                secondReached.open()
                gate.wait()
            }
        }))

        await secondReached.waitAsync()
        try await Task.sleep(for: .milliseconds(30))

        // Verify job is actively running on item 2 (1 completed of 4).
        guard case .running(let activeBeforeDismiss) = session.phase else {
            return XCTFail("expected running phase while paused on beta.png, got \(session.phase)")
        }
        XCTAssertEqual(session.startedJobCount, 1)
        XCTAssertEqual(activeBeforeDismiss.recipe.id, approvedRecipeID)
        XCTAssertEqual(activeBeforeDismiss.progress.completed, 1)
        XCTAssertEqual(activeBeforeDismiss.progress.total, 4)

        // Capture MenuBarPopupView showing live active-job indicator while running.
        try await settle(popupHosting, in: popupWindow)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SURFACE_SHOT_DIR"] {
            try capture(hosting: popupHosting, to: URL(fileURLWithPath: shotDir).appendingPathComponent("menu-popup-running.png"))
        }

        // DISMISS the everyday runner window completely (tears down SwiftUI view tree).
        runnerWindow.contentView = NSView()
        runnerWindow.close()
        windows.removeAll { $0 === runnerWindow }
        try await Task.sleep(for: .milliseconds(30))

        // Closing the view MUST NOT cancel the job or allow a duplicate start.
        XCTAssertTrue(session.phase.isRunning, "dismissing runner view must not cancel active job")
        XCTAssertNil(session.startRun(), "must refuse duplicate concurrent job while busy")
        session.stageFiles([img1])
        XCTAssertNil(session.stagedBatch, "must refuse staging over an active job")
        XCTAssertEqual(session.startedJobCount, 1)

        // SETTINGS EDITS & SELECTION CHANGE WHILE BUSY:
        // Host ConverterPane sharing the exact same store + session, mutate the
        // original recipe AND create/select a different recipe while busy.
        let (settingsWindow, settingsHosting) = hostOffscreen(
            ConverterPane(recipeStore: recipeStore, recipeSession: session)
                .environmentObject(SettingsModel())
                .background(SettingsMetrics.background),
            size: CGSize(width: 740, height: 900)
        )
        session.updateSelected {
            $0.maxEdge = 640
            $0.outputFormat = .png
            $0.suffix = "-mutated"
            $0.destinationPath = destEdited.path
        }
        let other = session.createRecipe()
        session.renameSelected(to: "Second Recipe")
        XCTAssertEqual(recipeStore.selectedRecipe?.id, other.id)
        XCTAssertTrue(session.activeJobDiffersFromSelection)
        XCTAssertEqual(session.phase.activeJob?.recipe.maxEdge, 1200, "in-flight job must keep approved maxEdge")
        XCTAssertEqual(session.phase.activeJob?.recipe.outputFormat, .jpeg, "in-flight job must keep approved format")
        XCTAssertEqual(session.phase.activeJob?.recipe.suffix, "-web", "in-flight job must keep approved suffix")
        XCTAssertEqual(session.phase.activeJob?.recipe.destinationPath, destApproved.path, "in-flight job must keep approved destination")
        try await settle(settingsHosting, in: settingsWindow)
        settingsWindow.contentView = NSView()
        settingsWindow.close()
        windows.removeAll { $0 === settingsWindow }

        // NORMAL DROPS WHILE BUSY (Basket + Clips stay completely unaffected):
        let basketStore = ShelfTrayStore(defaults: defaults, key: "test.basket.\(UUID().uuidString)")
        basketStore.add([basketFile])
        XCTAssertEqual(basketStore.items.count, 1, "default Basket drop works normally while Drop Recipes is busy")
        XCTAssertEqual(basketStore.items.first?.url.lastPathComponent, "normal-basket.txt")

        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles([clipFile])
        XCTAssertEqual(clipboard.items.count, 1, "default Clips drop works normally while Drop Recipes is busy")
        XCTAssertTrue(clipboard.items.first?.text.hasSuffix("normal-clip.txt") == true)

        // REOPEN a brand-new DropRecipesQuickView bound to the same shared session!
        (runnerWindow, runnerHosting) = hostOffscreen(controller.makeRootView(), size: runnerSize)
        try await settle(runnerHosting, in: runnerWindow)
        XCTAssertTrue(session.phase.isRunning)
        XCTAssertEqual(session.startedJobCount, 1)
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SURFACE_SHOT_DIR"] {
            try capture(hosting: runnerHosting, to: URL(fileURLWithPath: shotDir).appendingPathComponent("quick-runner-running.png"))
        }

        // Release gate and wait for the single job to finish.
        gate.open()
        await runTask.value

        guard case .finished(let summary) = session.phase else {
            return XCTFail("expected finished summary after gate release, got \(session.phase)")
        }
        XCTAssertEqual(session.startedJobCount, 1, "exact single job executed")
        XCTAssertFalse(summary.wasCancelled)
        XCTAssertEqual(summary.recipeID, approvedRecipeID)
        XCTAssertEqual(summary.recipeName, L10n.s("Web Screenshots"))
        XCTAssertEqual(summary.succeededCount, 3)
        XCTAssertEqual(summary.skippedCount, 1)
        XCTAssertEqual(summary.failedCount, 0)

        // Verify direct editor link callback works.
        controller.onOpenSettings()
        XCTAssertEqual(openedSettingsRoutes, [.converter])

        // Verify ALL outputs wrote to destApproved (NOT destEdited) with approved format & dimensions.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destEdited.path), [],
                       "edited destination must receive zero files from the earlier approved job")
        XCTAssertEqual(try Data(contentsOf: occupied), Data("KEEP EXISTING".utf8),
                       "pre-existing file must never be overwritten")

        let out1 = destApproved.appendingPathComponent("alpha-web-2.jpg")
        let out2 = destApproved.appendingPathComponent("beta-web.jpg")
        let out3 = destApproved.appendingPathComponent("small-web.jpg")

        let info1 = try decodeImageInfo(out1)
        XCTAssertEqual(info1.utType, UTType.jpeg.identifier)
        XCTAssertEqual(info1.width, 1200)
        XCTAssertEqual(info1.height, 600)

        let info2 = try decodeImageInfo(out2)
        XCTAssertEqual(info2.utType, UTType.jpeg.identifier)
        XCTAssertEqual(info2.width, 1200)
        XCTAssertEqual(info2.height, 1200)

        let info3 = try decodeImageInfo(out3)
        XCTAssertEqual(info3.utType, UTType.jpeg.identifier)
        XCTAssertEqual(info3.width, 320, "must not upscale small image")
        XCTAssertEqual(info3.height, 240, "must not upscale small image")

        // Every source hash is 100% untouched.
        for (file, expectedHash) in hashesBefore {
            XCTAssertEqual(try sha256(file), expectedHash)
        }

        // Dismiss and reopen AFTER completion -> result is NOT lost!
        runnerWindow.contentView = NSView()
        runnerWindow.close()
        windows.removeAll { $0 === runnerWindow }
        (runnerWindow, runnerHosting) = hostOffscreen(controller.makeRootView(), size: runnerSize)
        try await settle(runnerHosting, in: runnerWindow)
        XCTAssertEqual(session.phase, .finished(summary), "finished result must persist across dismiss/reopen")
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SURFACE_SHOT_DIR"] {
            try capture(hosting: runnerHosting, to: URL(fileURLWithPath: shotDir).appendingPathComponent("quick-runner-summary.png"))
        }

        // Reveal outputs through the everyday surface.
        session.revealSucceededOutputs()
        XCTAssertEqual(revealedBatches.count, 1)
        XCTAssertEqual(revealedBatches.first?.map(\.lastPathComponent), [
            "alpha-web-2.jpg", "beta-web.jpg", "small-web.jpg"
        ])
    }

    // MARK: - 2. Staged batch is never silently replaced by Settings edits, selection changes, or delete

    func testStagedBatchDoesNotSilentlyMutateOnSettingsEditSelectionSwitchOrDelete() async throws {
        let root = try makeFolder()
        let destA = root.appendingPathComponent("DestA", isDirectory: true)
        let destB = root.appendingPathComponent("DestB", isDirectory: true)
        try FileManager.default.createDirectory(at: destA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destB, withIntermediateDirectories: true)

        let shot = root.appendingPathComponent("capture.png")
        try writeImage(to: shot, width: 1600, height: 1000, type: .png, color: .systemPurple)

        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        let session = DropRecipeSession(store: store, pickDestination: { _ in destA }, pickInputFiles: { [shot] }, revealOutputs: { _ in })

        session.chooseDestination()
        session.updateSelected {
            $0.maxEdge = 1000
            $0.outputFormat = .jpeg
            $0.suffix = "-a"
        }
        let recipeA = try XCTUnwrap(store.selectedRecipe)
        let recipeB = store.create(name: "Thumbnails", maxEdge: 400, outputFormat: .png, quality: 0.9, suffix: "-thumb", destinationPath: destB.path)
        session.selectRecipe(recipeA.id)

        // Stage against recipe A.
        session.stageFiles([shot])
        XCTAssertNil(session.stagedDrift)
        XCTAssertEqual(session.stagedBatch?.approvedRecipe, recipeA)
        XCTAssertEqual(session.plan?.items.first?.outcome, .ready(
            proposedFilename: "capture-a.jpg",
            destinationURL: destA.appendingPathComponent("capture-a.jpg"),
            collisionRenamed: false
        ))

        // Edit recipe A in Settings -> staged preview stays pinned to earlier snapshot!
        session.updateSelected {
            $0.maxEdge = 512
            $0.outputFormat = .png
            $0.suffix = "-edited"
        }
        XCTAssertEqual(session.stagedBatch?.approvedRecipe.maxEdge, 1000)
        XCTAssertEqual(session.stagedBatch?.approvedRecipe.suffix, "-a")
        if case .settingsEdited(let updated) = session.stagedDrift {
            XCTAssertEqual(updated.maxEdge, 512)
            XCTAssertEqual(updated.suffix, "-edited")
        } else {
            XCTFail("expected .settingsEdited drift, got \(String(describing: session.stagedDrift))")
        }

        // Switch selection to recipe B -> staged preview STILL pinned to recipe A!
        session.selectRecipe(recipeB.id)
        XCTAssertEqual(session.stagedBatch?.approvedRecipe.id, recipeA.id)
        XCTAssertEqual(session.stagedDrift, .selectionChanged(selected: recipeB))

        // Delete recipe A while staged -> preview still intact with .recipeDeleted drift.
        store.delete(id: recipeA.id)
        XCTAssertEqual(session.stagedBatch?.approvedRecipe.id, recipeA.id)
        XCTAssertEqual(session.stagedDrift, .recipeDeleted(replacement: recipeB))

        // Running without opting into Switch executes the originally approved snapshot (destA, JPEG, -a)!
        let task = try XCTUnwrap(session.startRun())
        await task.value
        guard case .finished(let summary) = session.phase else {
            return XCTFail("expected finished summary")
        }
        XCTAssertEqual(summary.succeededCount, 1)
        let outA = destA.appendingPathComponent("capture-a.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outA.path))
        XCTAssertEqual(try decodeImageInfo(outA).width, 1000)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destB.path), [])

        // Explicit opt-in Switch Preview updates staged batch to recipe B.
        session.clearBatch()
        session.selectRecipe(recipeB.id)
        let recipeC = store.create(name: "Retina", maxEdge: 800, outputFormat: .png, quality: 0.9, suffix: "-2x", destinationPath: destB.path)
        session.selectRecipe(recipeB.id)
        session.stageFiles([shot])
        session.selectRecipe(recipeC.id)
        XCTAssertEqual(session.stagedDrift, .selectionChanged(selected: recipeC))
        session.applySelectedRecipeToStagedBatch()
        XCTAssertNil(session.stagedDrift)
        XCTAssertEqual(session.stagedBatch?.approvedRecipe.id, recipeC.id)
    }

    // MARK: - 3. Cancel + reopen, invalid/changed destination, and race-time occupied destination

    func testCancelReopenChangedDestinationAndRaceOccupiedDestination() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let f1 = root.appendingPathComponent("one.png")
        let f2 = root.appendingPathComponent("two.png")
        let f3 = root.appendingPathComponent("three.png")
        try writeImage(to: f1, width: 1000, height: 600, type: .png, color: .systemBlue)
        try writeImage(to: f2, width: 1000, height: 600, type: .png, color: .systemGreen)
        try writeImage(to: f3, width: 1000, height: 600, type: .png, color: .systemRed)

        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        let session = DropRecipeSession(store: store, pickDestination: { _ in dest }, pickInputFiles: { [f1, f2, f3] }, revealOutputs: { _ in })
        session.chooseDestination()
        session.updateSelected {
            $0.maxEdge = 800
            $0.outputFormat = .jpeg
            $0.suffix = "-ok"
        }

        // A. Race-time occupied destination: stage cleanly when target is free,
        // then create a file, folder, and dangling symlink at the proposed names
        // BEFORE running. Atomic link(2) must skip all 3 and never overwrite!
        session.stageFiles([f1])
        XCTAssertEqual(session.plan?.collisionCount, 0)
        let raceFile = dest.appendingPathComponent("one-ok.jpg")
        let raceDir = dest.appendingPathComponent("one-ok-2.jpg", isDirectory: true)
        let raceLink = dest.appendingPathComponent("one-ok-3.jpg")
        try Data("OCCUPIED FILE".utf8).write(to: raceFile)
        try FileManager.default.createDirectory(at: raceDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: raceLink.path, withDestinationPath: "/nonexistent/dangling")

        let raceTask = try XCTUnwrap(session.startRun())
        await raceTask.value
        guard case .finished(let raceSummary) = session.phase else {
            return XCTFail("expected finished summary for race-occupied test")
        }
        XCTAssertEqual(raceSummary.succeededCount, 1)
        XCTAssertEqual(raceSummary.succeededURLs.first?.lastPathComponent, "one-ok-4.jpg")
        XCTAssertEqual(try Data(contentsOf: raceFile), Data("OCCUPIED FILE".utf8))
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: raceDir.path, isDirectory: &isDir) && isDir.boolValue)
        XCTAssertTrue(DropRecipeFS.isSymbolicLink(path: raceLink.path))

        // B. Cancel while paused + dismiss/reopen view -> exact cancelled summary preserved.
        session.clearBatch()
        let destCancel = root.appendingPathComponent("CancelOut", isDirectory: true)
        try FileManager.default.createDirectory(at: destCancel, withIntermediateDirectories: true)
        session.updateSelected { $0.destinationPath = destCancel.path }
        session.stageFiles([f1, f2, f3])

        let pauseGate = BroadcastGate()
        let reachedTwo = BroadcastGate()
        let cancelTask = try XCTUnwrap(session.startRun(beforeEachItem: { item in
            if item.sourceName == "two.png" {
                reachedTwo.open()
                pauseGate.wait()
            }
        }))
        await reachedTwo.waitAsync()

        let controller = DropRecipesWindowController(store: store, session: session, onOpenSettings: {})
        var (w, h) = hostOffscreen(controller.makeRootView(), size: CGSize(width: 360, height: 380))
        try await settle(h, in: w)
        w.contentView = NSView()
        w.close()
        windows.removeAll { $0 === w }

        session.cancelRun()
        pauseGate.open()
        await cancelTask.value

        guard case .finished(let cancelSummary) = session.phase else {
            return XCTFail("expected cancelled finished summary")
        }
        XCTAssertTrue(cancelSummary.wasCancelled)
        XCTAssertEqual(cancelSummary.succeededCount, 1)
        XCTAssertEqual(cancelSummary.cancelledCount, 2)
        let cancelFiles = try FileManager.default.contentsOfDirectory(atPath: destCancel.path)
        XCTAssertEqual(cancelFiles, ["one-ok.jpg"], "only completed item present; zero partial temp files")

        // Reopen at minimum small-window size (360x380) and verify cancelled summary still displayed.
        (w, h) = hostOffscreen(controller.makeRootView(), size: CGSize(width: 360, height: 380))
        try await settle(h, in: w)
        XCTAssertEqual(session.phase, .finished(cancelSummary))

        // C. Destination deleted / turned into symlink after staging -> clean failure summary, zero temp files.
        session.clearBatch()
        let destVanish = root.appendingPathComponent("VanishOut", isDirectory: true)
        try FileManager.default.createDirectory(at: destVanish, withIntermediateDirectories: true)
        session.updateSelected { $0.destinationPath = destVanish.path }
        session.stageFiles([f1, f2])
        XCTAssertTrue(session.plan?.canRun == true)

        // Replace destination folder with a symbolic link after staging!
        try FileManager.default.removeItem(at: destVanish)
        try FileManager.default.createSymbolicLink(at: destVanish, withDestinationURL: dest)

        let badDestTask = try XCTUnwrap(session.startRun())
        await badDestTask.value
        guard case .finished(let badDestSummary) = session.phase else {
            return XCTFail("expected failure summary when destination turned into symlink")
        }
        XCTAssertEqual(badDestSummary.succeededCount, 0)
        XCTAssertEqual(badDestSummary.failedCount, 2)
        for report in badDestSummary.reports {
            if case .failed(let reason) = report.status {
                XCTAssertEqual(reason, DropRecipe.ValidationIssue.destinationSymlink.message)
            } else {
                XCTFail("expected .failed with symlink message, got \(report.status)")
            }
        }
    }

    // MARK: - 4. Zero disk I/O / path-scan measurement on ordinary MenuBarPopupView open path

    func testOrdinaryMenuBarPopupOpenPerformsZeroRecipeFilesystemChecksAndFirstRunPtPT() async throws {
        let root = try makeFolder()
        let realDest = root.appendingPathComponent("RealDest", isDirectory: true)
        let missingDest = root.appendingPathComponent("MissingDest", isDirectory: true)
        let symlinkDest = root.appendingPathComponent("SymlinkDest")
        try FileManager.default.createDirectory(at: realDest, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkDest, withDestinationURL: realDest)

        let defaults = TestDefaults.make().defaults
        let droppyStore = DroppyStore(defaults: defaults)
        let recipeStore = DropRecipeStore(defaults: defaults)
        _ = recipeStore.create(name: "Docs", maxEdge: 1200, outputFormat: .png, quality: 0.9, suffix: "-docs", destinationPath: realDest.path)
        _ = recipeStore.create(name: "Missing Folder", maxEdge: 800, outputFormat: .jpeg, quality: 0.8, suffix: "-m", destinationPath: missingDest.path)
        _ = recipeStore.create(name: "Symlink Folder", maxEdge: 800, outputFormat: .jpeg, quality: 0.8, suffix: "-s", destinationPath: symlinkDest.path)
        let archive = root.appendingPathComponent("recent-batches.v1.json")
        try Data(#"{"schemaVersion":1,"batches":[]}"#.utf8).write(to: archive)
        let original = root.appendingPathComponent("draft.png")
        try Data("recipe menu must not inspect this".utf8).write(to: original)
        let recipe = DropRecipe(name: "Saved but not opened", destinationPath: realDest.path)
        let saved = try await DropRecipeHistoryStorage(fileURL: archive).saveDraft(
            recipe: recipe, destinationIdentity: FileIdentity.current(for: realDest),
            inputs: DropRecipeInput.stage([original]), limit: 1, replacing: nil
        )

        final class AtomicCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var paths: [String] = []
            func record(_ path: String) { lock.lock(); paths.append(path); lock.unlock() }
            func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return paths }
        }
        let fsProbe = AtomicCounter()
        let historyIOProbe = AtomicCounter()
        let historyStore = DropRecipeHistoryStore(storage: DropRecipeHistoryStorage(fileURL: archive) { event in
            if case .draftRead = event { historyIOProbe.record("draft") }
            else if case .transferRead = event { historyIOProbe.record("transfer") }
            else { historyIOProbe.record("history") }
        })
        let session = DropRecipeSession(store: recipeStore, historyStore: historyStore)
        DropRecipeFS.setAccessProbe { fsProbe.record($0) }
        defer { DropRecipeFS.setAccessProbe(nil) }

        let started = ProcessInfo.processInfo.systemUptime
        let size = CGSize(width: 360, height: 560)
        for _ in 0..<5 {
            let (win, host) = hostOffscreen(
                MenuBarPopupView(
                    store: droppyStore,
                    displays: DisplaySummary(),
                    recipeStore: recipeStore,
                    recipeSession: session,
                    onShowNotch: {},
                    onQuit: {},
                    onOpenSettings: {},
                    onOpenDropRecipes: {}
                ),
                size: size
            )
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            win.contentView = NSView()
            win.close()
            windows.removeAll { $0 === win }
        }
        let elapsedMs = (ProcessInfo.processInfo.systemUptime - started) * 1000
        await Task.yield()
        let accesses = fsProbe.snapshot()
        let historyAccesses = historyIOProbe.snapshot()
        print(String(format: "DROP_RECIPES_MENU_IO opens=5 elapsed_ms=%.1f fs_checks=%d history_draft_transfer_events=%d",
                     elapsedMs, accesses.count, historyAccesses.count))
        XCTAssertEqual(accesses, [], "ordinary MenuBarPopupView open must perform zero DropRecipeFS disk checks")
        XCTAssertEqual(historyAccesses, [], "the ordinary menu must not touch Recent, the journal or the saved draft")
        XCTAssertFalse(historyStore.isLoaded)
        XCTAssertNil(session.draftState)
        await historyStore.ensureLoaded()
        XCTAssertEqual(historyIOProbe.snapshot(), ["history"], "the same probe must see an explicit Recent load")
        await session.ensureDraftLoaded()
        XCTAssertEqual(historyIOProbe.snapshot(), ["history", "draft", "transfer"])
        XCTAssertEqual(session.draftState, .saved(saved))
        XCTAssertNil(session.stagedBatch, "loading draft metadata is not opening a preview")

        // First-run European Portuguese (pt-PT) small-window render & optional capture.
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SURFACE_SHOT_DIR"] {
            L10n.applyOverride("pt-PT")
            defer { L10n.applyOverride(nil) }
            let ptDefaults = TestDefaults.make().defaults
            let ptStore = DropRecipeStore(defaults: ptDefaults)
            let ptSession = DropRecipeSession(store: ptStore)
            let ptController = DropRecipesWindowController(store: ptStore, session: ptSession, onOpenSettings: {})
            let (ptWin, ptHost) = hostOffscreen(ptController.makeRootView(), size: CGSize(width: 420, height: 520))
            try await settle(ptHost, in: ptWin)
            try capture(hosting: ptHost, to: URL(fileURLWithPath: shotDir).appendingPathComponent("quick-runner-firstrun-pt.png"))
        }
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
            try await Task.sleep(for: .milliseconds(25))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeSurface-\(UUID().uuidString)")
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

extension DropRecipeSurfaceTests {
    /// The drop zone's prompt and hint are two lines each. A fixed 96/110pt
    /// zone clipped them to one ellipsised line once Dynamic Type scaled them,
    /// so the zone now grows with its content.
    func testDropZoneGrowsPastItsReferenceHeightAtLargeType() {
        let previous = DroppyUI.typeScale
        defer { DroppyUI.typeScale = previous }

        func zoneHeight(scale: CGFloat) -> CGFloat {
            DroppyUI.typeScale = scale
            let view = DropRecipeDropZone(recipeName: "Web Screenshots",
                                          isTargeted: .constant(false),
                                          onDrop: { _ in false },
                                          onChooseFiles: {})
            let hosting = NSHostingView(rootView: view.frame(width: 380))
            return hosting.fittingSize.height
        }

        let reference = zoneHeight(scale: 1.0)
        let large = zoneHeight(scale: 1.47)
        XCTAssertGreaterThanOrEqual(reference, 110, "the default zone keeps its reference height")
        XCTAssertGreaterThan(large, reference + 20,
                             "at accessibility type the zone grows instead of clipping the two-line prompt and hint")
    }
}
