import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func executeOriginalPhaseOne(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let srcB = root.appendingPathComponent("SourceB", isDirectory: true)

        let photoA = srcA.appendingPathComponent("photo.png")
        let photoB = srcB.appendingPathComponent("photo.png")
        let impostorSrc = srcA.appendingPathComponent("impostor.png")
        let note = srcA.appendingPathComponent("note.txt")

        session.updateSelected {
            $0.name = "Workstation Web"
            $0.maxEdge = 1200
            $0.outputFormat = .jpeg
            $0.quality = 0.85
            $0.suffix = "-web"
            $0.destinationPath = dest.path
        }

        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        session.stageFiles([photoA, photoB, impostorSrc, note])

        // Park the disposable destination before item 2, then restore
        // the same directory for the next process's explicit retry.
        let parkedDestination = root.appendingPathComponent("ParkedExport")
        guard let task = session.startRun(beforeEachItem: { item in
            if item.input.url.path == photoB.standardizedFileURL.path {
                try? FileManager.default.moveItem(at: dest, to: parkedDestination)
            }
        }) else { return 10 }
        await task.value
        do {
            try FileManager.default.moveItem(at: parkedDestination, to: dest)
        } catch {
            return 13
        }

        guard case .finished(let summary) = session.phase else { return 11 }
        let report: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "appIsActive": NSApp.isActive,
            "menuFSChecks": menuFSChecks,
            "succeeded": summary.succeededCount,
            "failed": summary.failedCount,
            "skipped": summary.skippedCount,
            "cancelled": summary.cancelledCount,
            "historyCount": historyStore.batches.count,
            "succeededNames": summary.succeededURLs.map(\.lastPathComponent),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 12 }
        try? data.write(to: root.appendingPathComponent("phase1.json"), options: .atomic)
        return 0
    }

    @MainActor
    static func executeOriginalPhaseTwo(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        // Fresh process! Measure ordinary MenuBarPopupView open BEFORE touching history.
        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        let autoStartedJobs = session.startedJobCount
        let initialPhaseIsIdle = (session.phase == .idle)

        // Mount everyday runner on Recent tab (loads persisted history lazily).
        let host = NSHostingView(rootView: controller.makeRootView(initialTab: .recent))
        host.frame = NSRect(origin: .zero, size: CGSize(width: 420, height: 520))
        let win = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: 420, height: 520),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.contentView = host
        win.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        win.displayIfNeeded()

        async let draftLoad: Void = session.ensureDraftLoaded()
        async let historyLoad: Void = historyStore.ensureLoaded()
        _ = await (draftLoad, historyLoad)
        guard let loadedBatch = historyStore.batches.first else { return 20 }

        // Explicit preview retry failed -> must stage ONLY the 1 verified failed source (SourceB/photo.png).
        let retryOutcome = session.prepareRetryFailed(for: loadedBatch)
        let stagedCount: Int
        let excludedReplaced: Int
        let proposedNames: [String]
        if case .staged(let retryPlan, let inspection) = retryOutcome {
            stagedCount = retryPlan.items.count
            excludedReplaced = inspection.replacedCount
            proposedNames = retryPlan.items.compactMap {
                if case .ready(let name, _, _) = $0.outcome { return name }
                return nil
            }
        } else {
            return 21
        }

        // Explicit Run Retry through the same DropRecipeSession / DropRecipeRunner.
        guard let retryTask = session.startRun() else { return 22 }
        await retryTask.value
        guard case .finished(let retrySummary) = session.phase else { return 23 }

        // Safe reveal on retry summary (verified output) without touching real Finder.
        let revealCheck = session.revealSucceededOutputs()

        win.contentView = NSView()
        win.close()

        let report: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "appIsActive": NSApp.isActive,
            "menuFSChecks": menuFSChecks,
            "autoStartedJobsOnLaunch": autoStartedJobs,
            "initialPhaseIsIdle": initialPhaseIsIdle,
            "loadedHistoryCountBeforeRetry": 1,
            "finalHistoryCount": historyStore.batches.count,
            "stagedRetryCount": stagedCount,
            "excludedReplacedCount": excludedReplaced,
            "proposedRetryNames": proposedNames,
            "retrySucceeded": retrySummary.succeededCount,
            "retryFailed": retrySummary.failedCount,
            "retrySucceededNames": retrySummary.succeededURLs.map(\.lastPathComponent),
            "revealedBatches": revealed(),
            "revealVerifiedCount": revealCheck?.verifiedURLs.count ?? 0,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 24 }
        try? data.write(to: root.appendingPathComponent("phase2.json"), options: .atomic)
        return 0
    }

}
