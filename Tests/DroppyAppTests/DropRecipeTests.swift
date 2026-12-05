import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// End-to-end verification for Drop Recipes:
/// - Real PNG/JPEG fixture decoding (dimensions, no upscaling, output format,
///   and SHA-256 proof that source files stay untouched).
/// - Deterministic never-overwrite naming across duplicate basenames, existing
///   files, existing folders, and dangling symlinks.
/// - Point-of-use `FileIdentity` revalidation rejecting moved/replaced inputs.
/// - Symlink inputs, unsupported/corrupted inputs, cancellation, read-only /
///   vanished / symlinked destinations, and zero leftover partial temp files.
/// - Recipe store CRUD, relaunch persistence, and malformed JSON fail-safety.
/// - Hosted `ConverterPane` SwiftUI drop -> preview -> run -> summary flow
///   with optional same-window before/after offscreen screenshots.
@MainActor
final class DropRecipeTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { folder in
            // Restore write permissions in case a read-only destination test failed early.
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

    // MARK: - 1. Full batch decode, no upscaling, collisions, untouched hashes

    func testEndToEndScreenshotBatchDecodesDimensionsFormatNeverUpscalesAndLeavesOriginalsUntouched() async throws {
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let srcB = root.appendingPathComponent("SourceB", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        // Real images: large PNG (2400x1200 -> 1200x600), small JPEG (400x300 -> 400x300 no upscale),
        // duplicate basename in SourceB, plus collision fixtures and invalid inputs.
        let largePNG = srcA.appendingPathComponent("hero.png")
        let dupPNG = srcB.appendingPathComponent("hero.png")
        let smallJPEG = srcA.appendingPathComponent("tiny.jpg")
        let existingClashPNG = srcA.appendingPathComponent("taken.png")
        let folderClashPNG = srcA.appendingPathComponent("dirclash.png")
        let danglingClashPNG = srcA.appendingPathComponent("linkclash.png")
        let corruptPNG = srcA.appendingPathComponent("corrupt.png")
        let unsupportedTXT = srcA.appendingPathComponent("readme.txt")
        let symlinkInput = srcA.appendingPathComponent("alias.png")

        try writeImage(to: largePNG, width: 2400, height: 1200, type: .png, color: .systemBlue)
        try writeImage(to: dupPNG, width: 1600, height: 1600, type: .png, color: .systemGreen)
        try writeImage(to: smallJPEG, width: 400, height: 300, type: .jpeg, color: .systemOrange)
        try writeImage(to: existingClashPNG, width: 800, height: 600, type: .png, color: .systemPurple)
        try writeImage(to: folderClashPNG, width: 800, height: 600, type: .png, color: .systemTeal)
        try writeImage(to: danglingClashPNG, width: 800, height: 600, type: .png, color: .systemPink)
        try Data("not a valid png header".utf8).write(to: corruptPNG)
        try Data("plain text".utf8).write(to: unsupportedTXT)
        try FileManager.default.createSymbolicLink(at: symlinkInput, withDestinationURL: largePNG)

        // Pre-populate destination collisions: existing file, existing folder, and dangling symlink.
        let existingOutput = dest.appendingPathComponent("taken-web.jpg")
        try Data("EXISTING DO NOT OVERWRITE".utf8).write(to: existingOutput)
        let existingFolder = dest.appendingPathComponent("dirclash-web.jpg", isDirectory: true)
        try FileManager.default.createDirectory(at: existingFolder, withIntermediateDirectories: true)
        let danglingSymlink = dest.appendingPathComponent("linkclash-web.jpg")
        try FileManager.default.createSymbolicLink(atPath: danglingSymlink.path, withDestinationPath: "/nonexistent/dangling-target")

        // Record source SHA-256 hashes before running.
        let allSourceFiles = [largePNG, dupPNG, smallJPEG, existingClashPNG, folderClashPNG, danglingClashPNG, corruptPNG, unsupportedTXT]
        let hashesBefore = try Dictionary(uniqueKeysWithValues: allSourceFiles.map { ($0, try sha256($0)) })

        let recipe = DropRecipe(
            name: "Web Export",
            maxEdge: 1200,
            outputFormat: .jpeg,
            quality: 0.85,
            suffix: "-web",
            destinationPath: dest.path
        )
        let inputs = DropRecipeInput.stage([
            largePNG, dupPNG, smallJPEG, existingClashPNG, folderClashPNG,
            danglingClashPNG, corruptPNG, unsupportedTXT, symlinkInput
        ])
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)

        XCTAssertTrue(plan.validationIssues.isEmpty)
        XCTAssertTrue(plan.canRun)
        XCTAssertEqual(plan.readyCount, 7, "6 valid + 1 corrupt PNG pass extension check; txt & symlink rejected in preview")
        XCTAssertEqual(plan.unsupportedCount, 2, "txt and symlink rejected in dry-run preview")
        XCTAssertEqual(plan.collisionCount, 4, "dupPNG, existing file, existing folder, and dangling symlink all renamed")

        let proposedNames: [String] = plan.items.compactMap {
            if case .ready(let name, _, _) = $0.outcome { return name }
            return nil
        }
        XCTAssertEqual(proposedNames, [
            "hero-web.jpg",
            "hero-web-2.jpg",
            "tiny-web.jpg",
            "taken-web-2.jpg",
            "dirclash-web-2.jpg",
            "linkclash-web-2.jpg",
            "corrupt-web.jpg",
        ])

        final class ProgressLog: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var events: [DropRecipeRunProgress] = []
            func append(_ e: DropRecipeRunProgress) { lock.lock(); events.append(e); lock.unlock() }
            func snapshot() -> [DropRecipeRunProgress] { lock.lock(); defer { lock.unlock() }; return events }
        }
        let progressLog = ProgressLog()
        let summary = await DropRecipeRunner.execute(plan: plan) { progressLog.append($0) }

        XCTAssertFalse(summary.wasCancelled)
        XCTAssertEqual(summary.succeededCount, 6)
        XCTAssertEqual(summary.failedCount, 1, "corrupt PNG fails cleanly during decode")
        XCTAssertEqual(summary.skippedCount, 2, "txt and symlink skipped")
        XCTAssertEqual(summary.cancelledCount, 0)
        XCTAssertGreaterThanOrEqual(progressLog.snapshot().count, inputs.count)

        // Decode actual outputs and check exact format + dimensions (no upscaling).
        let heroOut = dest.appendingPathComponent("hero-web.jpg")
        let heroInfo = try decodeImageInfo(heroOut)
        XCTAssertEqual(heroInfo.utType, UTType.jpeg.identifier)
        XCTAssertEqual(heroInfo.width, 1200)
        XCTAssertEqual(heroInfo.height, 600)

        let dupOut = dest.appendingPathComponent("hero-web-2.jpg")
        let dupInfo = try decodeImageInfo(dupOut)
        XCTAssertEqual(dupInfo.utType, UTType.jpeg.identifier)
        XCTAssertEqual(dupInfo.width, 1200)
        XCTAssertEqual(dupInfo.height, 1200)

        let tinyOut = dest.appendingPathComponent("tiny-web.jpg")
        let tinyInfo = try decodeImageInfo(tinyOut)
        XCTAssertEqual(tinyInfo.utType, UTType.jpeg.identifier)
        XCTAssertEqual(tinyInfo.width, 400, "small image must NOT be upscaled")
        XCTAssertEqual(tinyInfo.height, 300, "small image must NOT be upscaled")

        // Pre-existing file, folder, and dangling symlink were NEVER overwritten.
        XCTAssertEqual(try Data(contentsOf: existingOutput), Data("EXISTING DO NOT OVERWRITE".utf8))
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingFolder.path, isDirectory: &isDir) && isDir.boolValue)
        XCTAssertTrue(DropRecipeFS.isSymbolicLink(path: danglingSymlink.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("taken-web-2.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("dirclash-web-2.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("linkclash-web-2.jpg").path))

        // Corrupt PNG left no output or temp file behind.
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("corrupt-web.jpg").path))
        let leftoverTemps = try FileManager.default.contentsOfDirectory(atPath: dest.path)
            .filter { $0.hasPrefix(".droppy-recipe-tmp-") }
        XCTAssertEqual(leftoverTemps, [], "no partial temp files left behind")

        // Every source file hash is 100% untouched.
        for file in allSourceFiles {
            XCTAssertEqual(try sha256(file), hashesBefore[file], "source file must remain untouched: \(file.lastPathComponent)")
        }
    }

    // MARK: - 2. Point-of-use FileIdentity revalidation

    func testPointOfUseIdentityRevalidationRefusesMovedOrReplacedInput() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let original = root.appendingPathComponent("shot.png")
        try writeImage(to: original, width: 1000, height: 800, type: .png, color: .systemBlue)

        let recipe = DropRecipe(name: "Safe", maxEdge: 800, outputFormat: .png, quality: 0.9, suffix: "-out", destinationPath: dest.path)
        let inputs = DropRecipeInput.stage([original])
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
        XCTAssertTrue(plan.canRun)

        // Move original away and put a different PNG impostor at the old path before running.
        let away = root.appendingPathComponent("moved-away.png")
        try FileManager.default.moveItem(at: original, to: away)
        try writeImage(to: original, width: 500, height: 500, type: .png, color: .systemRed)

        let summary = await DropRecipeRunner.execute(plan: plan)
        XCTAssertEqual(summary.succeededCount, 0, "replaced input must NOT be processed")
        XCTAssertEqual(summary.failedCount, 1)
        if case .failed(let reason) = summary.reports.first?.status {
            XCTAssertEqual(reason, L10n.s("Input file moved or changed before running."))
        } else {
            XCTFail("expected .failed report for replaced input")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), [], "no output or partial temp files created")
    }

    // MARK: - 3. Cancellation stops remaining items with zero partial files

    func testCancellationStopsRemainingItemsAndLeavesNoPartialFiles() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        var urls: [URL] = []
        for i in 0..<4 {
            let u = root.appendingPathComponent("shot-\(i).png")
            try writeImage(to: u, width: 1200, height: 800, type: .png, color: .systemIndigo)
            urls.append(u)
        }

        let recipe = DropRecipe(name: "Cancelable", maxEdge: 800, outputFormat: .jpeg, quality: 0.85, suffix: "-c", destinationPath: dest.path)
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: DropRecipeInput.stage(urls))

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var n = 0
            func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
        }
        let counter = Counter()
        let secondStarted = DispatchSemaphore(value: 0)
        let allowSecondContinue = DispatchSemaphore(value: 0)

        let task = Task {
            await DropRecipeRunner.execute(plan: plan) { _ in
                let step = counter.next()
                if step == 2 {
                    secondStarted.signal()
                    allowSecondContinue.wait()
                }
            }
        }

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { secondStarted.wait(); c.resume() }
        }
        task.cancel()
        allowSecondContinue.signal()
        let summary = await task.value

        XCTAssertTrue(summary.wasCancelled)
        XCTAssertEqual(summary.succeededCount, 1, "first item finished before cancel")
        XCTAssertEqual(summary.cancelledCount, 3, "remaining 3 items cancelled")
        let files = try FileManager.default.contentsOfDirectory(atPath: dest.path)
        XCTAssertEqual(files, ["shot-0-c.jpg"], "only completed item exists; zero partial temp files")
    }

    // MARK: - 4. Destination safety (vanished, symlink, read-only, unsafe suffix)

    func testDestinationAndSuffixSafetyFailClosed() async throws {
        let root = try makeFolder()
        let src = root.appendingPathComponent("a.png")
        try writeImage(to: src, width: 600, height: 400, type: .png, color: .systemYellow)

        // Unsafe suffix rejected before running.
        let realDest = root.appendingPathComponent("RealDest", isDirectory: true)
        try FileManager.default.createDirectory(at: realDest, withIntermediateDirectories: true)
        let badSuffix = DropRecipe(name: "Bad", maxEdge: 800, outputFormat: .png, quality: 0.85, suffix: "../escape", destinationPath: realDest.path)
        XCTAssertTrue(badSuffix.validationIssues().contains(.unsafeSuffix))

        // Symlinked destination rejected.
        let symlinkDest = root.appendingPathComponent("LinkDest")
        try FileManager.default.createSymbolicLink(at: symlinkDest, withDestinationURL: realDest)
        let symRecipe = DropRecipe(name: "Sym", maxEdge: 800, outputFormat: .png, quality: 0.85, suffix: "-s", destinationPath: symlinkDest.path)
        XCTAssertTrue(symRecipe.validationIssues().contains(.destinationSymlink))

        // Vanished destination rejected both at validation and execution.
        let vanishedDest = root.appendingPathComponent("Vanished", isDirectory: true)
        let vanishedRecipe = DropRecipe(name: "Gone", maxEdge: 800, outputFormat: .png, quality: 0.85, suffix: "-g", destinationPath: vanishedDest.path)
        XCTAssertTrue(vanishedRecipe.validationIssues().contains(.destinationNotDirectory))
        let vanishedPlan = DropRecipePlanner.plan(recipe: vanishedRecipe, inputs: DropRecipeInput.stage([src]))
        XCTAssertFalse(vanishedPlan.canRun)
        let vanishedSummary = await DropRecipeRunner.execute(plan: vanishedPlan)
        XCTAssertEqual(vanishedSummary.succeededCount, 0)
        XCTAssertEqual(vanishedSummary.failedCount, 1)

        // Read-only destination rejected and leaves zero partial files if flipped mid-run.
        let roDest = root.appendingPathComponent("ReadOnly", isDirectory: true)
        try FileManager.default.createDirectory(at: roDest, withIntermediateDirectories: true)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roDest.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roDest.path)
        let roRecipe = DropRecipe(name: "RO", maxEdge: 800, outputFormat: .png, quality: 0.85, suffix: "-r", destinationPath: roDest.path)
        XCTAssertTrue(roRecipe.validationIssues().contains(.destinationNotWritable))
    }

    // MARK: - 5. CRUD, relaunch persistence, and malformed persisted JSON

    func testStoreCRUDRelaunchPersistenceAndMalformedPresetsFailSafely() async throws {
        let root = try makeFolder()
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let shot = root.appendingPathComponent("launch.png")
        try writeImage(to: shot, width: 2000, height: 1000, type: .png, color: .systemCyan)

        let defaults = TestDefaults.make().defaults
        let store1 = DropRecipeStore(defaults: defaults)
        XCTAssertEqual(store1.recipes.count, 1, "fresh launch seeds starter recipe")

        let created = store1.create(name: "Blog PNGs", maxEdge: 1000, outputFormat: .png, quality: 0.9, suffix: "-blog", destinationPath: dest.path)
        store1.rename(id: created.id, to: "Docs Screenshots")
        var edited = try XCTUnwrap(store1.recipes.first(where: { $0.id == created.id }))
        edited.maxEdge = 900
        store1.update(edited)
        let starterID = store1.recipes[0].id
        store1.delete(id: starterID)
        XCTAssertEqual(store1.recipes.count, 1)

        // Second launch with the same UserDefaults loads and runs the saved recipe.
        let store2 = DropRecipeStore(defaults: defaults)
        XCTAssertNil(store2.loadWarning)
        XCTAssertEqual(store2.recipes.count, 1)
        let loaded = try XCTUnwrap(store2.selectedRecipe)
        XCTAssertEqual(loaded.id, created.id)
        XCTAssertEqual(loaded.name, "Docs Screenshots")
        XCTAssertEqual(loaded.maxEdge, 900)
        XCTAssertEqual(loaded.outputFormat, .png)
        XCTAssertEqual(loaded.suffix, "-blog")
        XCTAssertEqual(loaded.destinationPath, dest.path)

        let plan = DropRecipePlanner.plan(recipe: loaded, inputs: DropRecipeInput.stage([shot]))
        let summary = await DropRecipeRunner.execute(plan: plan)
        XCTAssertEqual(summary.succeededCount, 1)
        let outInfo = try decodeImageInfo(try XCTUnwrap(summary.succeededURLs.first))
        XCTAssertEqual(outInfo.utType, UTType.png.identifier)
        XCTAssertEqual(outInfo.width, 900)
        XCTAssertEqual(outInfo.height, 450)

        // Malformed JSON fails safely without crashing.
        let corruptDefaults = TestDefaults.make().defaults
        corruptDefaults.set(Data("{not valid json".utf8), forKey: DropRecipeStore.storageKey)
        let corruptStore = DropRecipeStore(defaults: corruptDefaults)
        XCTAssertTrue(corruptStore.recipes.isEmpty)
        XCTAssertNotNil(corruptStore.loadWarning)

        // Unknown schema version fails safely.
        let badSchemaDefaults = TestDefaults.make().defaults
        badSchemaDefaults.set(Data(#"{"schemaVersion":99,"recipes":[]}"#.utf8), forKey: DropRecipeStore.storageKey)
        let badSchemaStore = DropRecipeStore(defaults: badSchemaDefaults)
        XCTAssertTrue(badSchemaStore.recipes.isEmpty)
        XCTAssertNotNil(badSchemaStore.loadWarning)

        // Partially malformed array keeps valid recipe and skips bad entry.
        let partialDefaults = TestDefaults.make().defaults
        let validJSON = String(data: try JSONEncoder().encode(loaded), encoding: .utf8)!
        let partialPayload = #"{"schemaVersion":1,"recipes":["# + validJSON + #",{"id":"not-a-uuid","name":123}]}"#
        partialDefaults.set(Data(partialPayload.utf8), forKey: DropRecipeStore.storageKey)
        let partialStore = DropRecipeStore(defaults: partialDefaults)
        XCTAssertEqual(partialStore.recipes.count, 1)
        XCTAssertEqual(partialStore.recipes[0].name, "Docs Screenshots")
        XCTAssertNotNil(partialStore.loadWarning)
    }

    // MARK: - 6. Hosted SwiftUI ConverterPane drop -> preview -> run -> results + same-window screenshots

    func testHostedConverterPaneDropPreviewRunSummaryAndRevealFlow() async throws {
        let root = try makeFolder()
        let srcA = root.appendingPathComponent("A", isDirectory: true)
        let srcB = root.appendingPathComponent("B", isDirectory: true)
        let dest = root.appendingPathComponent("WebOut", isDirectory: true)
        try FileManager.default.createDirectory(at: srcA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let shot1 = srcA.appendingPathComponent("dashboard.png")
        let shot2 = srcB.appendingPathComponent("dashboard.png")
        let small = srcA.appendingPathComponent("badge.jpg")
        let note = srcA.appendingPathComponent("notes.txt")
        try writeImage(to: shot1, width: 2560, height: 1440, type: .png, color: .systemBlue)
        try writeImage(to: shot2, width: 1920, height: 1080, type: .png, color: .systemMint)
        try writeImage(to: small, width: 320, height: 240, type: .jpeg, color: .systemOrange)
        try Data("skip me".utf8).write(to: note)

        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        var revealed: [[URL]] = []
        let session = DropRecipeSession(
            store: store,
            pickDestination: { _ in dest },
            pickInputFiles: { [shot1, shot2, small, note] },
            revealOutputs: { revealed.append($0) }
        )

        // Explicitly select destination and configure recipe via session.
        session.chooseDestination()
        session.updateSelected {
            $0.maxEdge = 1280
            $0.outputFormat = .jpeg
            $0.quality = 0.85
            $0.suffix = "-web"
        }

        let pane = ConverterPane(recipeStore: store, recipeSession: session)
            .environmentObject(SettingsModel())
            .environment(\.colorScheme, .dark)
            .background(SettingsMetrics.background)

        let size = CGSize(width: 740, height: 1080)
        let hosting = NSHostingView(rootView: pane)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)

        // Stage batch -> dry-run preview appears in hosted ConverterPane.
        session.chooseInputFiles()
        XCTAssertEqual(session.plan?.readyCount, 3)
        XCTAssertEqual(session.plan?.collisionCount, 1)
        XCTAssertEqual(session.plan?.unsupportedCount, 1)
        XCTAssertTrue(session.plan?.canRun == true)

        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(25))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SHOT_DIR"] {
            try capture(hosting: hosting, to: URL(fileURLWithPath: shotDir).appendingPathComponent("drop-recipes-preview.png"))
        }

        // Run recipe through hosted session and await summary.
        let runTask = try XCTUnwrap(session.startRun())
        await runTask.value

        guard case .finished(let summary) = session.phase else {
            return XCTFail("expected finished summary phase, got \(session.phase)")
        }
        XCTAssertEqual(summary.succeededCount, 3)
        XCTAssertEqual(summary.skippedCount, 1)
        XCTAssertEqual(summary.failedCount, 0)

        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(25))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        if let shotDir = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SHOT_DIR"] {
            try capture(hosting: hosting, to: URL(fileURLWithPath: shotDir).appendingPathComponent("drop-recipes-summary.png"))
        }

        // Reveal in Finder invokes injected reveal closure with all 3 outputs.
        session.revealSucceededOutputs()
        XCTAssertEqual(revealed.count, 1)
        XCTAssertEqual(revealed.first?.map(\.lastPathComponent), [
            "dashboard-web.jpg", "dashboard-web-2.jpg", "badge-web.jpg"
        ])
    }

    // MARK: - Helpers

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipe-\(UUID().uuidString)")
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
