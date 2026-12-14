import AppKit
import Foundation

extension DropRecipeRelaunchProbe {
    @MainActor
    static func runBasketRoundtripFirst(
        root: URL,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController
    ) async -> Int32 {
        let defaults = recipeStore.defaultsDomain
        let roundDest = root.appendingPathComponent("RoundExport", isDirectory: true)
        let basketController = BasketController(defaults: defaults, recipeSession: session, recipesController: controller)
        let store0 = basketController.store(forSlot: 0)
        let topology = BasketSlotTopology.current(defaults: defaults)
        let globalID = recipeStore.selectedRecipe?.id
        guard let chosen = recipeStore.recipes.first(where: { $0.name == "Two" }) else { return 93 }

        let members = store0.items(inFolder: "round")
        let outcome = await basketController.invokeReviewInRecipesFromBasketAction(
            slot: 0, items: members, topology: topology,
            scope: .folder(id: "round", name: "Round"), recipe: chosen
        ).value
        guard case .staged(let initialPlan) = outcome else { return 94 }
        guard let full = session.stagedBatch else { return 95 }
        await session.previewPart(limit: DropRecipeHistoryStore.maxReportsPerBatch, reviewing: full.id)?.value
        guard let preview = session.stagedBatch, let run = session.startRun(reviewing: preview.id) else { return 96 }
        await run.value
        guard let summary = session.phase.finishedSummary else { return 97 }
        let outputsAfterFirst = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
        await session.saveRemainingDraft(after: summary.id)
        guard case .saved(let draft) = session.draftState else { return 98 }
        // Job-receipt provenance: part 1 archives as the job root
        // (jobID nil), the saved remainder draft carries that root id,
        // and no combined receipt exists until a continuation lands.
        await historyStore.ensureLoaded()
        let archivedPart1 = historyStore.batches.first { $0.id == summary.id }
        let firstReceipt = archivedPart1.map {
            DropRecipeBatchReceipt(batch: $0, recordSource: "archive")
        }
        let firstJobMembers = archivedPart1.flatMap {
            DropRecipeJobReceipt.members(for: $0, in: historyStore.batches)
        }
        return writeBasketRoundtripReport(root: root, phase: "basket-roundtrip-first", fields: [
            "initialReady": initialPlan.readyCount, "initialSkipped": initialPlan.unsupportedCount,
            "firstReady": preview.plan.readyCount, "firstSkipped": preview.plan.unsupportedCount,
            "completed": summary.succeededCount, "pendingAfterFirst": session.pendingPartCount,
            "draftSaved": draft.sources.count, "outputsAfterFirstCount": outputsAfterFirst.count,
            "firstOutput": outputsAfterFirst.first as Any, "lastFirstPartOutput": outputsAfterFirst.last as Any,
            "startedJobs": session.startedJobCount, "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == globalID,
            "slot1Count": basketController.store(forSlot: 1).items.count,
            "slot2Count": basketController.store(forSlot: 2).items.count,
            "noSecondPartAutoStart": session.startedJobCount == 1 && outputsAfterFirst.count == DropRecipeHistoryStore.maxReportsPerBatch,
            "part1Archived": archivedPart1 != nil,
            "part1JobIDNil": archivedPart1?.jobID == nil,
            "draftJobIDIsPart1": draft.jobID == summary.id,
            "firstJobMemberCount": firstJobMembers?.count ?? 0,
            "firstReceiptUnapprovedReady": firstReceipt?.counts.unapprovedReady ?? -1,
            "firstReceiptCompleted": firstReceipt?.counts.completed ?? -1,
            "firstReceiptInputs": firstReceipt.map { $0.counts.inputCount ?? -1 } ?? -1,
            "firstReceiptShowsUnapproved": firstReceipt?.content(format: .text).contains("unapproved_ready=1") == true
        ])
    }
}
