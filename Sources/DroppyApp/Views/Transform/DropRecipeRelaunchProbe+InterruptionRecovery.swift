import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func executeInterruptBetween(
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

        let alpha = srcA.appendingPathComponent("alpha.png")
        let beta = srcA.appendingPathComponent("beta.png")
        let gamma = srcA.appendingPathComponent("gamma.png")
        session.updateSelected {
            $0.name = "Interrupt Batch"
            $0.maxEdge = 1000
            $0.outputFormat = .jpeg
            $0.quality = 0.85
            $0.suffix = "-web"
            $0.destinationPath = dest.path
        }
        session.stageFiles([alpha, beta, gamma])
        let reportURL = root.appendingPathComponent("interrupt-between.json")
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let task = session.startRun(beforeEachItem: { item in
            if item.sourceName == "beta.png" {
                let info: [String: Any] = ["pid": pid, "stoppedBefore": item.sourceName]
                if let d = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) {
                    try? d.write(to: reportURL, options: .atomic)
                }
                // Simulate sudden process stop/crash AFTER alpha's durable receipt,
                // BEFORE beta starts.
                Darwin._exit(0)
            }
        }) else { return 30 }
        await task.value
        return 31
    }

    @MainActor
    static func executeRecoverBetween(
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

        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        let historyLoadedOnMenuOpen = historyStore.isLoaded
        let autoStarted = session.startedJobCount
        let outputsBeforeUserAction = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []

        async let draftLoad: Void = session.ensureDraftLoaded()
        async let historyLoad: Void = historyStore.ensureLoaded()
        _ = await (draftLoad, historyLoad)
        guard let batch = historyStore.batches.first else { return 32 }

        let revealCheck = session.revealBatchOutputs(batch)
        let remOutcome = session.prepareRunRemaining(for: batch)
        let stagedNames: [String]
        let excludedCount: Int
        let unconfirmedCount: Int
        if case .staged(let remPlan, let insp) = remOutcome {
            stagedNames = remPlan.items.map(\.sourceName)
            excludedCount = insp.excludedNotAttempted.count
            unconfirmedCount = insp.unconfirmedCount
        } else {
            return 33
        }

        guard let task = session.startRun() else { return 34 }
        await task.value
        guard case .finished(let remSummary) = session.phase else { return 35 }

        let report: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "appIsActive": NSApp.isActive,
            "menuFSChecks": menuFSChecks,
            "historyLoadedOnMenuOpen": historyLoadedOnMenuOpen,
            "autoStartedJobsOnLaunch": autoStarted,
            "outputsBeforeUserAction": outputsBeforeUserAction,
            "loadedInterrupted": batch.isInterrupted,
            "loadedSucceededCount": batch.succeededCount,
            "loadedNotAttemptedCount": batch.notAttemptedCount,
            "loadedUnconfirmedCount": batch.unconfirmedCount,
            "revealVerifiedBeforeRemainder": revealCheck.verifiedURLs.map(\.lastPathComponent),
            "stagedRemainderSources": stagedNames,
            "excludedNotAttemptedCount": excludedCount,
            "unconfirmedCount": unconfirmedCount,
            "remainderSucceededNames": remSummary.succeededURLs.map(\.lastPathComponent),
            "remainderFailedCount": remSummary.failedCount,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 36 }
        try? data.write(to: root.appendingPathComponent("recover-between.json"), options: .atomic)
        return 0
    }

    @MainActor
    static func executeInterruptPublish(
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

        let alpha = srcA.appendingPathComponent("alpha.png")
        let beta = srcA.appendingPathComponent("beta.png")
        let gamma = srcA.appendingPathComponent("gamma.png")
        let skipped = (try? FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Skipped"), includingPropertiesForKeys: nil
        ))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        let deferred = (try? FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Deferred"), includingPropertiesForKeys: nil
        ))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        let badImage = srcA.appendingPathComponent("failed.png")
        let failed = FileManager.default.fileExists(atPath: badImage.path) ? [badImage] : []
        session.updateSelected {
            $0.name = "Publish Boundary"
            $0.maxEdge = 1000
            $0.outputFormat = .jpeg
            $0.quality = 0.85
            $0.suffix = "-web"
            $0.destinationPath = dest.path
        }
        session.stageFiles(skipped + [alpha] + failed + [beta, gamma] + deferred)
        if !deferred.isEmpty, let batch = session.stagedBatch {
            await session.previewPart(limit: 3 + failed.count, reviewing: batch.id)?.value
        }
        let reportURL = root.appendingPathComponent("interrupt-publish.json")
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let task = session.startRun(reviewing: session.stagedBatch?.id, afterPublishBeforeReceipt: { item, publishedURL in
            if item.sourceName == "beta.png" {
                let info: [String: Any] = [
                    "pid": pid,
                    "publishedBeforeStop": publishedURL.lastPathComponent,
                ]
                if let d = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) {
                    try? d.write(to: reportURL, options: .atomic)
                }
                // Simulate crash AFTER atomic link(2) published beta-web.jpg,
                // BEFORE writing beta's durable receipt!
                Darwin._exit(0)
            }
        }) else { return 40 }
        await task.value
        return 41
    }

    @MainActor
    static func executeRecoverPublish(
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

        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        let historyLoadedOnMenuOpen = historyStore.isLoaded
        let autoStarted = session.startedJobCount
        let stagedFilesOnLaunch = session.stagedInputs.count + session.pendingPartCount
        let outputsBeforeUserAction = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []

        async let draftLoad: Void = session.ensureDraftLoaded()
        async let historyLoad: Void = historyStore.ensureLoaded()
        _ = await (draftLoad, historyLoad)
        guard let batch = historyStore.batches.first else { return 42 }

        // Reveal MUST return ONLY durably verified alpha-web.jpg, NEVER adopting beta-web.jpg!
        let revealCheck = session.revealBatchOutputs(batch)
        let retryNames: [String]
        if case .staged(let retry, _) = session.prepareRetryFailed(for: batch) {
            retryNames = retry.items.map(\.sourceName)
        } else {
            retryNames = []
        }
        // Preview Remaining MUST stage ONLY gamma.png (NOT beta.png which is unconfirmed)!
        let remOutcome = session.prepareRunRemaining(for: batch)
        let stagedNames: [String]
        let unconfirmedNames: [String]
        if case .staged(let remPlan, let insp) = remOutcome {
            stagedNames = remPlan.items.map(\.sourceName)
            unconfirmedNames = insp.unconfirmedNames
        } else {
            return 43
        }

        let jobsBeforeApproval = session.startedJobCount
        guard let task = session.startRun() else { return 44 }
        await task.value
        guard case .finished(let remSummary) = session.phase else { return 45 }
        let archived = historyStore.batches.first { $0.id == batch.id }

        let report: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "appIsActive": NSApp.isActive,
            "menuFSChecks": menuFSChecks,
            "historyLoadedOnMenuOpen": historyLoadedOnMenuOpen,
            "autoStartedJobsOnLaunch": autoStarted,
            "outputsBeforeUserAction": outputsBeforeUserAction,
            "loadedInterrupted": batch.isInterrupted,
            "loadedSucceededCount": batch.succeededCount,
            "loadedNotAttemptedCount": batch.notAttemptedCount,
            "loadedUnconfirmedCount": batch.unconfirmedCount,
            "loadedReports": batch.reports.map(\.sourceName),
            "loadedFailedCount": batch.failedCount,
            "loadedTotalCount": batch.totalCount,
            "summarizedSkipCount": batch.summarizedSkipCount,
            "unapprovedReadyCount": batch.unapprovedReadyCount ?? 0,
            "stagedFilesOnLaunch": stagedFilesOnLaunch,
            "revealVerifiedBeforeRemainder": revealCheck.verifiedURLs.map(\.lastPathComponent),
            "stagedRetrySources": retryNames,
            "stagedRemainderSources": stagedNames,
            "unconfirmedNames": unconfirmedNames,
            "jobsBeforeApproval": jobsBeforeApproval,
            "archivedUnconfirmedNames": archived?.unconfirmedReports.map(\.sourceName) ?? [],
            "archivedSummarizedSkipCount": archived?.summarizedSkipCount ?? -1,
            "archivedUnapprovedReadyCount": archived?.unapprovedReadyCount ?? 0,
            "remainderSucceededNames": remSummary.succeededURLs.map(\.lastPathComponent),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 46 }
        try? data.write(to: root.appendingPathComponent("recover-publish.json"), options: .atomic)
        return 0
    }

    @MainActor
    static func executeInterruptAfterHandoff(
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

        session.updateSelected { $0.destinationPath = dest.path }
        session.stageFiles([srcA.appendingPathComponent("alpha.png")])
        let marker = root.appendingPathComponent("handoff.pid")
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let task = session.startRun(afterArchiveCommit: {
            try? Data(String(pid).utf8).write(to: marker, options: .atomic)
            Darwin._exit(0)
        }) else { return 50 }
        await task.value
        return 51
    }

    @MainActor
    static func executeRecoverAfterHandoff(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        await historyStore.ensureLoaded()
        guard historyStore.batches.count == 1, let batch = historyStore.batches.first,
              batch.completionState == .completed, batch.succeededCount == 1,
              session.startedJobCount == 0, session.revealBatchOutputs(batch).verifiedURLs.count == 1 else { return 52 }
        await session.clearAllHistory()
        guard historyStore.batches.isEmpty, historyStore.persistenceError == nil else { return 53 }
        let reopened = DropRecipeHistoryStore(fileURL: historyStore.fileURL)
        await reopened.ensureLoaded()
        guard reopened.batches.isEmpty, reopened.loadWarning == nil else { return 54 }
        let pid = ProcessInfo.processInfo.processIdentifier
        do {
            try Data(String(pid).utf8).write(to: root.appendingPathComponent("handoff-recovered.pid"), options: .atomic)
        } catch { return 55 }
        return 0
    }

}
