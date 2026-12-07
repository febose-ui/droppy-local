import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp


private final class DropRecipeWorkflowOffscreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class DropRecipeWorkflowVisualPassTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testSyntheticSetupAndMixedResultsSurfacesRenderForVisualPass() async throws {
        let fixture = try makeWorkflowFixture()
        XCTAssertEqual(fixture.plan.readyCount, 3)
        XCTAssertEqual(fixture.plan.collisionCount, 1)
        XCTAssertEqual(fixture.plan.unsupportedCount, 1)
        XCTAssertTrue(fixture.plan.canRun)
        XCTAssertEqual(fixture.summary.succeededCount, 2)
        XCTAssertEqual(fixture.summary.skippedCount, 1)
        XCTAssertEqual(fixture.summary.failedCount, 1)

        let shotDir = ProcessInfo.processInfo.environment["DROPPY_WORKFLOW_VISUAL_SHOT_DIR"]
        let prefix = ProcessInfo.processInfo.environment["DROPPY_WORKFLOW_VISUAL_PREFIX"] ?? "workflow"
        let dir = shotDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
        func output(_ name: String) -> URL? {
            dir?.appendingPathComponent("\(prefix)-\(name).png")
        }
        L10n.applyOverride("en")

        let actionCounter = ActionCounter()
        var surfaceShots: [String: URL] = [:]
        for scheme in [(name: "dark", appearance: NSAppearance(named: .darkAqua)),
                       (name: "light", appearance: NSAppearance(named: .aqua))] {
            for size in [(name: "desktop", value: CGSize(width: 704, height: 760)),
                         (name: "narrow", value: CGSize(width: 420, height: 680))] {
                let setupName = "setup-\(size.name)-\(scheme.name)"
                let setupURL = output(setupName)
                let setup = setupSurface(fixture: fixture, compact: size.name == "narrow")
                try await renderSurface(setup, size: size.value, appearance: scheme.appearance, to: setupURL)
                if let setupURL { surfaceShots[setupName] = setupURL }

                let resultsName = "results-\(size.name)-\(scheme.name)"
                let resultsURL = output(resultsName)
                let results = resultsSurface(fixture: fixture, compact: size.name == "narrow", actionCounter: actionCounter)
                try await renderSurface(results, size: size.value, appearance: scheme.appearance, to: resultsURL)
                if let resultsURL { surfaceShots[resultsName] = resultsURL }
            }
        }
        XCTAssertEqual(actionCounter.count, 0, "rendering must never invoke reveal, retry, save, receipt, or done actions")

        for base in ["setup-desktop", "setup-narrow", "results-desktop", "results-narrow"] {
            guard let darkURL = surfaceShots["\(base)-dark"], let lightURL = surfaceShots["\(base)-light"] else { continue }
            let darkLuminance = try averageLuminance(pngAt: darkURL)
            let lightLuminance = try averageLuminance(pngAt: lightURL)
            XCTAssertGreaterThan(lightLuminance, darkLuminance + 0.05,
                                 "\(base) should visibly adapt instead of keeping a dark-only appearance")
        }
        L10n.applyOverride(nil)
    }


    func testMissingDestinationKeepsEligibilityExplanationAndPreventsAccidentalRun() async throws {
        let root = try makeFolder()
        let source = root.appendingPathComponent("ready.png")
        try Data("png".utf8).write(to: source)
        let store = DropRecipeStore(defaults: TestDefaults.make().defaults)
        let recipe = store.create(name: "Missing Destination Recipe", maxEdge: 1280,
                                  outputFormat: .jpeg, quality: 0.86, suffix: "-web",
                                  destinationPath: nil)
        let inputs = DropRecipeInput.stage([source])
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
        XCTAssertFalse(plan.canRun)
        XCTAssertTrue(plan.validationIssues.contains(.missingDestination))
        XCTAssertEqual(plan.validationIssues.first?.message, L10n.s("Choose a destination folder before running."))

        let historyFile = root.appendingPathComponent("DropRecipes/recent-batches.v1.json")
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let session = DropRecipeSession(store: store,
                                        historyStore: DropRecipeHistoryStore(fileURL: historyFile),
                                        revealOutputs: { _ in })
        let batch = DropRecipeSession.StagedBatch(approvedRecipe: recipe, inputs: inputs, plan: plan)
        let counter = ActionCounter()
        // Rendering the preview must only present the paired explanation and disabled control;
        // it must not stage a run or touch a destination as a side effect.
        let surface = DropRecipePreviewCard(batch: batch, session: session, compact: false,
                                            onOpenEditor: { counter.count += 1 })
        try await renderSurface(surface, size: CGSize(width: 520, height: 420),
                                appearance: NSAppearance(named: .aqua), to: nil)
        XCTAssertEqual(counter.count, 0)
        XCTAssertNil(session.stagedBatch, "directly rendering a preview never stages or starts a batch")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0 != "DropRecipes" }, ["ready.png"])
    }

    private final class ActionCounter {
        var count = 0
    }

    private struct WorkflowFixture {
        let root: URL
        let store: DropRecipeStore
        let session: DropRecipeSession
        let recipe: DropRecipe
        let inputs: [DropRecipeInput]
        let plan: DropRecipePlan
        let batch: DropRecipeSession.StagedBatch
        let summary: DropRecipeSummary
    }

    private func makeWorkflowFixture() throws -> WorkflowFixture {
        let root = try makeFolder()
        let sources = root.appendingPathComponent("Very Long Source Folder for Workflow Screenshots", isDirectory: true)
        let destination = root.appendingPathComponent("Very Long Destination Folder for Web Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        func file(_ folder: URL, _ name: String, _ bytes: String = "png") throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data(bytes.utf8).write(to: url)
            return url
        }
        let readyA = try file(sources, "menu-screenshot-with-a-long-name.png")
        let readyB = try file(sources, "settings-screenshot.png")
        let conflict = try file(sources, "conflicting-screenshot.png")
        let incompatible = try file(sources, "notes-for-the-batch.txt", "plain text")
        _ = try file(destination, "conflicting-screenshot-web.jpg", "already exported")

        let defaults = TestDefaults.make().defaults
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(
            name: "Workflow Visual Pass Recipe With A Long Name",
            maxEdge: 1280,
            outputFormat: .jpeg,
            quality: 0.86,
            suffix: "-web",
            destinationPath: destination.path
        )
        let historyFile = root.appendingPathComponent("DropRecipes/recent-batches.v1.json")
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let history = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: store, historyStore: history, revealOutputs: { _ in })
        let inputs = DropRecipeInput.stage([readyA, readyB, conflict, incompatible])
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
        let batch = DropRecipeSession.StagedBatch(approvedRecipe: recipe, inputs: inputs, plan: plan)

        func report(_ source: URL, _ name: String, status: DropRecipeItemReport.Status) -> DropRecipeItemReport {
            DropRecipeItemReport(
                id: UUID(), sourceURL: source, sourceName: name,
                sourceIdentity: FileIdentity.current(for: source),
                outputIdentity: nil,
                status: status
            )
        }
        let outputA = destination.appendingPathComponent("menu-screenshot-with-a-long-name-web.jpg")
        let outputB = destination.appendingPathComponent("settings-screenshot-web.jpg")
        let summary = DropRecipeSummary(
            recipeID: recipe.id,
            recipeName: recipe.name,
            recipeSnapshot: recipe,
            destinationURL: destination,
            reports: [
                report(readyA, readyA.lastPathComponent, status: .succeeded(outputURL: outputA, width: 640, height: 420)),
                report(incompatible, incompatible.lastPathComponent,
                       status: .skipped(reason: DropRecipeSkipReason.unsupportedImage.message)),
                report(readyB, readyB.lastPathComponent, status: .succeeded(outputURL: outputB, width: 640, height: 420)),
                report(conflict, conflict.lastPathComponent,
                       status: .failed(reason: "The destination volume is full"))
            ],
            wasCancelled: false
        )
        return WorkflowFixture(root: root, store: store, session: session, recipe: recipe,
                               inputs: inputs, plan: plan, batch: batch, summary: summary)
    }

    private func setupSurface(fixture: WorkflowFixture, compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DropRecipePreviewCard(batch: fixture.batch, session: fixture.session,
                                      compact: compact, onOpenEditor: {})
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func resultsSurface(fixture: WorkflowFixture, compact: Bool, actionCounter: ActionCounter) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DropRecipeSummaryCard(
                    summary: fixture.summary,
                    compact: compact,
                    onRetryFailed: { actionCounter.count += 1 },
                    onReceipt: { actionCounter.count += 1 },
                    onReveal: { actionCounter.count += 1 },
                    onDone: { actionCounter.count += 1 }
                )
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func renderSurface<V: View>(_ view: V, size: CGSize, appearance: NSAppearance?, to url: URL?) async throws {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = DropRecipeWorkflowOffscreenWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 1
        window.ignoresMouseEvents = true
        window.appearance = appearance
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
        for _ in 0..<7 {
            try await Task.sleep(for: .milliseconds(40))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
            try png.write(to: url, options: .atomic)
        }
        window.close()
        if let index = windows.firstIndex(of: window) { windows.remove(at: index) }
    }

    private func averageLuminance(pngAt url: URL) throws -> Double {
        let data = try Data(contentsOf: url)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        let bytesPerRow = bitmap.bytesPerRow
        let pixelsWide = bitmap.pixelsWide
        let pixelsHigh = bitmap.pixelsHigh
        let samplesPerPixel = bitmap.samplesPerPixel
        guard let bytes = bitmap.bitmapData, samplesPerPixel >= 3 else {
            XCTFail("visual capture did not expose RGB pixels")
            return 0
        }
        var total = 0.0
        var count = 0
        let xStep = max(1, pixelsWide / 96)
        let yStep = max(1, pixelsHigh / 96)
        let minX = pixelsWide / 8
        let maxX = pixelsWide - minX
        let minY = pixelsHigh / 30
        let maxY = pixelsHigh * 3 / 5
        var y = minY
        while y < maxY {
            var x = minX
            while x < maxX {
                let offset = y * bytesPerRow + x * samplesPerPixel
                total += (0.2126 * Double(bytes[offset]) + 0.7152 * Double(bytes[offset + 1]) + 0.0722 * Double(bytes[offset + 2])) / 255.0
                count += 1
                x += xStep
            }
            y += yStep
        }
        return count == 0 ? 0 : total / Double(count)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropRecipeWorkflowVisual-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }
}
