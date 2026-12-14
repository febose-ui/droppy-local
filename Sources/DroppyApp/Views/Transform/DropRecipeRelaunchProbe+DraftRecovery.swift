import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func executeDraftRecovery(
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

        func writeReport(_ fields: [String: Any]) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("\(phase).json"), options: .atomic)) != nil else { return 79 }
            return 0
        }
        if phase == "draft-save" || phase == "draft-kill-on-approval" || phase == "draft-kill-before-transfer"
            || phase == "draft-kill-after-transfer" || phase == "draft-kill-after-journal" || phase == "draft-kill-after-handoff" {
            let files = (try? FileManager.default.contentsOfDirectory(at: srcA, includingPropertiesForKeys: nil))?
                .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
            session.updateSelected { $0.destinationPath = dest.path }
            session.stageFiles(files)
            guard let full = session.stagedBatch else { return 71 }
            let limit = phase == "draft-save" ? DropRecipeHistoryStore.maxReportsPerBatch : 1
            await session.previewPart(limit: limit, reviewing: full.id)?.value
            guard let preview = session.stagedBatch, let run = session.startRun(reviewing: preview.id) else { return 72 }
            await run.value
            guard let completed = session.phase.finishedSummary, completed.succeededCount == limit,
                  session.pendingPartCount > 0, session.draftState == nil,
                  !FileManager.default.fileExists(atPath: historyStore.storage.draftURL.path) else { return 73 }
            let t0 = ProcessInfo.processInfo.systemUptime
            await session.saveRemainingDraft(after: completed.id)
            let saveMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000
            guard case .saved(let saved) = session.draftState, session.isPendingPartSaved else { return 74 }
            if phase != "draft-save" {
                await session.previewNextPart(after: completed.id)?.value
                guard let next = session.stagedBatch else { return 75 }
                let stop: @Sendable () -> Void = { Darwin._exit(0) }
                let task = session.startRun(
                    reviewing: next.id,
                    afterArchiveCommit: phase == "draft-kill-after-handoff" ? stop : nil,
                    beforeTransferWrite: phase == "draft-kill-before-transfer" ? stop : nil,
                    afterTransferWrite: phase == "draft-kill-after-transfer" ? stop : nil,
                    afterDraftAdvance: phase == "draft-kill-on-approval" ? stop : nil,
                    afterJournalBegin: phase == "draft-kill-after-journal" ? stop : nil
                )
                guard let task else { return 75 }
                await task.value
                return 76
            }
            return writeReport(["saved": saved.sources.count, "completed": completed.succeededCount, "saveMs": saveMs])
        }
        let fsChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        guard session.draftState == nil, !historyStore.isLoaded, session.startedJobCount == 0 else { return 77 }
        let t0 = ProcessInfo.processInfo.systemUptime
        await session.ensureDraftLoaded()
        var openedTransfer = false
        var transferPending = 0
        var transferOverlapsDraft = false
        var transferState = "absent"
        var transferBatchID: String?
        var draftPending = 0
        if case .saved(let draft) = session.draftState { draftPending = draft.sources.count }
        if case .some(.reviewable(let transfer, let overlaps)) = session.transferInspection {
            transferPending = transfer.sources.count
            if let id = transfer.batchID { transferBatchID = id.uuidString }
            transferOverlapsDraft = overlaps
            transferState = "reviewable"
            await session.openTransfer(transfer)
            openedTransfer = true
        } else if case .saved(let draft) = session.draftState {
            switch session.transferInspection {
            case .some(.owned(_, _)): transferState = "owned"
            case .some(.unverifiable(_, _)): transferState = "unverifiable"
            case .some(.unreadable): transferState = "unreadable"
            default: transferState = "absent"
            }
            await session.openDraft(draft)
        } else {
            switch session.transferInspection {
            case .some(.owned(_, _)): transferState = "owned"
            case .some(.unverifiable(_, _)): transferState = "unverifiable"
            case .some(.unreadable): transferState = "unreadable"
            default: transferState = "absent"
            }
        }
        let openMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000
        guard let preview = session.stagedBatch else { return 79 }
        if phase == "draft-kill-after-publish" {
            guard let task = session.startRun(reviewing: preview.id, afterPublishBeforeReceipt: { _, _ in
                Darwin._exit(0)
            }) else { return 80 }
            await task.value
            return 81
        }
        let outputs = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
        var result: [String: Any] = [
            "pending": draftPending, "transferPending": transferPending,
            "transferOverlapsDraft": transferOverlapsDraft, "transferState": transferState,
            "transferBatchID": transferBatchID as Any,
            "openedTransfer": openedTransfer,
            "staged": preview.inputs.map(\.url.lastPathComponent),
            "outputsBeforeApproval": outputs, "startedBeforeApproval": session.startedJobCount,
            "menuFSChecks": fsChecks, "openMs": openMs
        ]
        if phase == "draft-resume" || phase == "draft-approve-transfer" {
            guard let task = session.startRun(reviewing: preview.id) else { return 80 }
            await task.value
            result["completed"] = session.phase.finishedSummary?.succeededCount ?? -1
            if let finishedID = session.phase.finishedSummary?.id { result["completedBatchID"] = finishedID.uuidString }
            result["draftConsumed"] = session.draftState == .absent
            if case .saved(let draft) = session.draftState { result["draftRemainingAfterApproval"] = draft.sources.count }
            result["transferAfterApproval"] = session.transferInspection == .absent ? "absent" : "present"
        } else {
            await historyStore.ensureLoaded()
            result["recentCount"] = historyStore.batches.count
            result["interruptedNotAttempted"] = historyStore.batches.filter(\.isInterrupted).flatMap(\.reports)
                .filter { $0.status == .notAttempted }.map(\.sourceName)
            result["completedSucceeded"] = historyStore.batches.filter { !$0.isInterrupted }.flatMap(\.reports)
                .filter { if case .succeeded = $0.status { return true }; return false }.map(\.sourceName)
            result["unconfirmed"] = historyStore.batches.flatMap(\.reports)
                .filter { $0.status == .unconfirmed }.map(\.sourceName)
            result["revealed"] = historyStore.batches.flatMap { session.revealBatchOutputs($0).verifiedURLs.map(\.lastPathComponent) }
        }
        return writeReport(result)
    }

}
