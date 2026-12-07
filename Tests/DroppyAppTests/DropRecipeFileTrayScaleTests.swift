import AppKit
import CryptoKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// Focused scale and cancellation evidence for the daily Files → reviewed
/// preview → saved draft → Recent/Basket path. Fixtures are disposable and
/// bounded at the product's durable receipt cap; these are not generic app
/// profiles.
final class DropRecipeFileTrayScaleTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        for window in windows { window.close() }
        windows.removeAll()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders.removeAll()
        super.tearDown()
    }

    @MainActor
    func testFileTrayFiveHundredPlanningSaveRecentBasketAndCancellationMetrics() async throws {
        let root = try makeFolder()
        let source = root.appendingPathComponent("Source", isDirectory: true)
        let dest = root.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        let files = try (0..<DropRecipeHistoryStore.maxReportsPerBatch).map { index -> URL in
            let url = source.appendingPathComponent(String(format: "scale-%03d.png", index))
            try png.write(to: url, options: .atomic)
            return url
        }
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles(files)
        let items = clipboard.items
        XCTAssertEqual(items.count, DropRecipeHistoryStore.maxReportsPerBatch)
        let store = DropRecipeStore(defaults: defaults)
        let recipe = store.create(name: "Scale review", destinationPath: dest.path)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let session = DropRecipeSession(store: store, historyStore: history)

        var beats: [Date] = []
        var stop = false
        let heartbeat = Task { @MainActor in
            while !stop {
                beats.append(Date())
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        let stageStart = Date()
        let outcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: items, recipe: recipe)
        let stageElapsed = Date().timeIntervalSince(stageStart)
        stop = true
        _ = await heartbeat.value
        guard case .staged(let plan) = outcome, let batch = session.stagedBatch else {
            return XCTFail("500-file exact selection did not stage: \(outcome)")
        }
        XCTAssertEqual(plan.items.count, DropRecipeHistoryStore.maxReportsPerBatch)
        XCTAssertEqual(plan.readyCount, DropRecipeHistoryStore.maxReportsPerBatch)
        XCTAssertTrue(plan.canRun)
        let stageGap = longestGap(beats)
        print(String(format: "DROP_FILES_SCALE_STAGE machine=%@ files=500 stage_ms=%.2f stage_gap_ms=%.2f beats=%d",
                     machineModel(), stageElapsed * 1000, stageGap * 1000, beats.count))

        let saveStart = Date()
        guard case .saved(let draft) = await session.saveStagedBatchAsDraft(reviewing: batch.id) else {
            return XCTFail("500-file reviewed selection did not save")
        }
        let saveElapsed = Date().timeIntervalSince(saveStart)
        XCTAssertNil(session.stagedBatch)
        XCTAssertEqual(draft.sources.count, DropRecipeHistoryStore.maxReportsPerBatch)

        let reopenedSession = DropRecipeSession(store: store, historyStore: history)
        await reopenedSession.ensureDraftLoaded()
        let openStart = Date()
        await reopenedSession.openDraft(draft)
        let openElapsed = Date().timeIntervalSince(openStart)
        XCTAssertEqual(reopenedSession.stagedBatch?.inputs.count, DropRecipeHistoryStore.maxReportsPerBatch)
        XCTAssertEqual(reopenedSession.startedJobCount, 0)
        print(String(format: "DROP_FILES_SCALE_DRAFT machine=%@ files=500 save_ms=%.2f open_ms=%.2f",
                     machineModel(), saveElapsed * 1000, openElapsed * 1000))

        // Cancellation of the same bounded preparation is measured from the
        // session-visible preparing state, as the visible cancel affordance is.
        let cancelRoot = root.appendingPathComponent("CancelRoot", isDirectory: true)
        try FileManager.default.createDirectory(at: cancelRoot, withIntermediateDirectories: true)
        let cancelSession = DropRecipeSession(store: store, historyStore: DropRecipeHistoryStore(fileURL: cancelRoot.appendingPathComponent("cancel-history.json")))
        let cancelTask = Task { @MainActor in
            await cancelSession.reviewFileTrayItems(clipboard: clipboard, expectedItems: items, recipe: recipe)
        }
        let waitStart = Date()
        while !cancelSession.isPreparingBasketReview, Date().timeIntervalSince(waitStart) < 3 { await Task.yield() }
        let sawPreparing = cancelSession.isPreparingBasketReview
        let cancelStart = Date()
        cancelSession.cancelReviewPreparation()
        let cancelOutcome = await cancelTask.value
        let cancelElapsed = Date().timeIntervalSince(cancelStart)
        print(String(format: "DROP_FILES_SCALE_CANCEL machine=%@ files=500 sawPreparing=%@ outcome=%@ cancel_ms=%.2f",
                     machineModel(), sawPreparing ? "YES" : "NO", "\(cancelOutcome)", cancelElapsed * 1000))
        if cancelOutcome != .cancelled || !sawPreparing {
            print("DROP_FILES_CANCEL_DEBUG preparing=\(cancelSession.isPreparingBasketReview) staged=\(cancelSession.stagedBatch != nil) draftOccupied=\(cancelSession.draftState != .absent)")
        }
        XCTAssertTrue(sawPreparing, "preparation of 500 files must be observable long enough to cancel")
        XCTAssertEqual(cancelOutcome, .cancelled)
        XCTAssertNil(cancelSession.stagedBatch)
        XCTAssertEqual(cancelSession.startedJobCount, 0)

        // Recent/Basket boundary at the same durable cap: reports are archival
        // records over real tiny outputs; no transformations are faked as run.
        let export = root.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        let reports = try (0..<DropRecipeHistoryStore.maxReportsPerBatch).map { index -> DropRecipeItemReport in
            let output = export.appendingPathComponent(String(format: "scale-%03d-web.jpg", index))
            try png.write(to: output, options: .atomic)
            let sourceURL = source.appendingPathComponent(String(format: "scale-%03d.png", index))
            return DropRecipeItemReport(id: UUID(), sourceURL: sourceURL, sourceName: sourceURL.lastPathComponent,
                                        sourceIdentity: FileIdentity.current(for: sourceURL),
                                        outputIdentity: FileIdentity.current(for: output),
                                        status: .succeeded(outputURL: output, width: 1, height: 1))
        }
        let record = DropRecipeBatchRecord(recipe: recipe, reports: reports, wasCancelled: false, destinationIdentity: FileIdentity.current(for: export),
                                           inputCount: reports.count)
        let recentHistory = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("recent-history.json"))
        recentHistory.apply(.init(revision: 1, batches: [record], warningKey: nil))
        let basketDefaults = TestDefaults.make().defaults
        let basketStores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: basketDefaults,
                           copiesFolder: root.appendingPathComponent("Copies\($0)", isDirectory: true),
                           key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: "Copies\($0)")
        }
        let selections = reports.map {
            DropRecipeRecentOutputSelection(batch: record, report: $0, archiveRevision: recentHistory.archiveRevision)
                .withCapturedSignet()
        }
        XCTAssertTrue(selections.allSatisfy { $0.signet != nil })
        beats.removeAll()
        stop = false
        let basketHeartbeat = Task { @MainActor in
            while !stop {
                beats.append(Date())
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        let basketStart = Date()
        let basketResult = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: recentHistory,
            destination: .slot(0, topology: BasketSlotTopology.current(defaults: basketDefaults)),
            defaults: basketDefaults, stores: basketStores
        )
        let basketElapsed = Date().timeIntervalSince(basketStart)
        stop = true
        _ = await basketHeartbeat.value
        XCTAssertEqual(basketResult.addedCount, DropRecipeHistoryStore.maxReportsPerBatch)
        XCTAssertEqual(basketStores[0].items.count, DropRecipeHistoryStore.maxReportsPerBatch)
        let basketGap = longestGap(beats)
        print(String(format: "DROP_FILES_SCALE_BASKET machine=%@ files=500 basket500_ms=%.2f basket_gap_ms=%.2f",
                     machineModel(), basketElapsed * 1000, basketGap * 1000))
    }

    @MainActor
    func testFileTrayRowInitialRenderMetricsAcrossSizes() async throws {
        for count in [3, 50, 500] {
            let root = try makeFolder()
            let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
            let files = try (0..<count).map { index -> URL in
                let url = root.appendingPathComponent(String(format: "row-%03d.png", index))
                try png.write(to: url, options: .atomic)
                return url
            }
            let defaults = TestDefaults.make().defaults
            defaults.set(true, forKey: SettingsKey.noEntryLimit)
            let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
            clipboard.addFiles(files)
            let recipeStore = DropRecipeStore(defaults: defaults)
            let recipe = recipeStore.create(name: "Render scale", destinationPath: root.path)
            let start = Date()
            let view = IslandFilesView(clipboard: clipboard, island: IslandState(), recipeStore: recipeStore,
                                       initialSelectionOrder: clipboard.items.map(\.id), initialChosenRecipe: recipe,
                                       onReviewInRecipes: { _, _, _ in Task { .cancelled } })
            let (window, host) = hostOffscreen(view, size: CGSize(width: 432, height: IslandPageMetrics.totalHeight + 28))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            print(String(format: "DROP_FILES_RENDER machine=%@ rows=%d initial_ms=%.2f",
                         machineModel(), count, Date().timeIntervalSince(start) * 1000))
            window.close()
        }
    }

    @MainActor
    func testFileTrayFiveHundredRowInitialRenderMetrics() async throws {
        let root = try makeFolder()
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        let files = try (0..<DropRecipeHistoryStore.maxReportsPerBatch).map { index -> URL in
            let url = root.appendingPathComponent(String(format: "row-%03d.png", index))
            try png.write(to: url, options: .atomic)
            return url
        }
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.addFiles(files)
        let recipeStore = DropRecipeStore(defaults: defaults)
        let recipe = recipeStore.create(name: "Render scale", destinationPath: root.path)
        var beats: [Date] = []
        var stop = false
        let heartbeat = Task { @MainActor in
            while !stop {
                beats.append(Date())
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        await Task.yield()
        let start = Date()
        let view = IslandFilesView(clipboard: clipboard, island: IslandState(), recipeStore: recipeStore,
                                   initialSelectionOrder: clipboard.items.map(\.id), initialChosenRecipe: recipe,
                                   onReviewInRecipes: { _, _, _ in Task { .cancelled } })
        let (window, host) = hostOffscreen(view, size: CGSize(width: 432, height: IslandPageMetrics.totalHeight + 28))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let elapsed = Date().timeIntervalSince(start)
        stop = true
        _ = await heartbeat.value
        XCTAssertEqual(IslandFilesView.todaysFiles(from: clipboard.items).count, DropRecipeHistoryStore.maxReportsPerBatch)
        print(String(format: "DROP_FILES_RENDER machine=%@ rows=500 initial_ms=%.2f heartbeat_max_gap_ms=%.2f beats=%d",
                     machineModel(), elapsed * 1000, longestGap(beats) * 1000, beats.count))
        window.close()
    }

    private func longestGap(_ beats: [Date]) -> TimeInterval {
        zip(beats, beats.dropFirst()).reduce(0) { max($0, $1.1.timeIntervalSince($1.0)) }
    }

    private func machineModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &bytes, &size, nil, 0)
        return String(cString: bytes)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeFileTrayScale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func hostOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }
}
