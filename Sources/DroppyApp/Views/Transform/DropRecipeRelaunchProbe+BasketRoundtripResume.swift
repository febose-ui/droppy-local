import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func runBasketRoundtripResume(
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        let defaults = recipeStore.defaultsDomain
        let roundSrc = root.appendingPathComponent("RoundSources", isDirectory: true)
        let roundDest = root.appendingPathComponent("RoundExport", isDirectory: true)
        let basketController = BasketController(defaults: defaults, recipeSession: session, recipesController: controller)
        let globalID = recipeStore.selectedRecipe?.id

        // Process C: relaunch, inspect/open the durable remainder, and require
        // the explicit preview ID before the final one-file part can run.
        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        await session.ensureDraftLoaded()
        guard case .saved(let draft) = session.draftState else { return 99 }

        // Lone-root remainder handoff: part 1 sits in Recent with zero
        // continuation records — members(for:) proves no job yet — and the
        // saved draft's persisted jobID == root id is the only evidence.
        // The card path must stage the same explicit preview: one file,
        // no output, no start until the separate approval below.
        await historyStore.ensureLoaded()
        var loneRootFound = false
        var loneNoJobMembers = false
        var loneHandoffRecords = -1
        var loneIsDraft = false
        var loneCanOpen = false
        var loneStagedDraft = false
        var loneStagedCount = -1
        var loneStartedJobs = -1
        var loneArchiveUnchanged = false
        var loneOutputsUnchanged = false
        var loneDraftStillSaved = false
        var loneForeignEmpty = false
        var loneForeignReason = "skipped"
        if let loneRootID = draft.jobID,
           let loneRootBatch = historyStore.batches.first(where: { $0.id == loneRootID }) {
            loneRootFound = true
            loneNoJobMembers = DropRecipeJobReceipt.members(for: loneRootBatch, in: historyStore.batches) == nil
            if let loneHandoff = session.recentRemainderHandoff(for: loneRootBatch, in: historyStore.batches) {
                loneHandoffRecords = loneHandoff.records.count
                if case .draft(let proven) = loneHandoff.records.first {
                    loneIsDraft = true
                    loneCanOpen = session.canOpenDraft
                    let archiveBefore = historyStore.batches.count
                    let outputsBefore = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted())?.count ?? -1
                    await session.openDraft(proven)
                    loneStagedDraft = session.stagedBatch?.origin.draft == draft
                    loneStagedCount = session.stagedBatch?.inputs.count ?? -1
                    loneStartedJobs = session.startedJobCount
                    loneArchiveUnchanged = historyStore.batches.count == archiveBefore
                    loneDraftStillSaved = session.draftState == .saved(draft)
                    let outputsAfter = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted())?.count ?? -1
                    loneOutputsUnchanged = outputsBefore >= 0 && outputsAfter == outputsBefore
                }
                let foreignHandoff = session.jobRemainderHandoff(rootID: UUID())
                loneForeignEmpty = foreignHandoff.records.isEmpty
                switch foreignHandoff.unavailable {
                case .checking?: loneForeignReason = "checking"
                case .none?: loneForeignReason = "none"
                case .unproven?: loneForeignReason = "unproven"
                case .otherJob?: loneForeignReason = "otherJob"
                case nil: loneForeignReason = "nil"
                }
            }
        }
        await session.openDraft(draft)
        guard let finalPreview = session.stagedBatch else { return 100 }
        let outputsBeforeConfirm = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
        let startedBeforeConfirm = session.startedJobCount
        let unapprovedStart = session.startRun() == nil
        guard let confirm = session.startRun(reviewing: finalPreview.id) else { return 101 }
        await confirm.value
        guard let finalSummary = session.phase.finishedSummary else { return 102 }
        let finalOutputs = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []

        // Find the final verified export in Recent and add only that output
        // to explicit Basket 3 through the existing verified-output path.
        await historyStore.ensureLoaded()
        var selection: DropRecipeRecentOutputSelection?
        for batch in historyStore.batches {
            if let report = batch.reports.first(where: { $0.sourceName == "round-500.png" }),
               case .succeeded = report.status {
                selection = DropRecipeRecentOutputSelection(batch: batch, report: report, archiveRevision: historyStore.archiveRevision)
            }
        }
        guard let selection else { return 103 }
        let addTopology = BasketSlotTopology.current(defaults: defaults)
        let addResult = await BasketDelivery.addVerifiedOutputs(
            selections: [selection], historyStore: historyStore,
            destination: .slot(2, topology: addTopology), defaults: defaults
        )
        let slot2Rows = BasketDelivery.persistedItems(slot: 2, in: defaults)

        let jobEvidence = await verifyBasketRoundtripJobEvidence(
            root: root,
            roundSrc: roundSrc,
            roundDest: roundDest,
            defaults: defaults,
            basketController: basketController,
            session: session,
            historyStore: historyStore,
            finalSummary: finalSummary,
            finalOutputs: finalOutputs
        )
        let jobFields = jobEvidence.fields
        let slot1CountBeforeScopeAdds = jobEvidence.slot1CountBeforeScopeAdds

        var report: [String: Any] = [
            "draftPending": draft.sources.count, "finalReady": finalPreview.plan.readyCount,
            "outputsBeforeConfirm": outputsBeforeConfirm.count, "startedBeforeConfirm": startedBeforeConfirm,
            "unapprovedStartRefused": unapprovedStart,
            "loneRootFound": loneRootFound, "loneNoJobMembers": loneNoJobMembers,
            "loneHandoffRecords": loneHandoffRecords, "loneIsDraft": loneIsDraft,
            "loneCanOpen": loneCanOpen, "loneStagedDraft": loneStagedDraft,
            "loneStagedCount": loneStagedCount, "loneStartedJobs": loneStartedJobs,
            "loneArchiveUnchanged": loneArchiveUnchanged, "loneOutputsUnchanged": loneOutputsUnchanged,
            "loneDraftStillSaved": loneDraftStillSaved,
            "loneForeignEmpty": loneForeignEmpty, "loneForeignReason": loneForeignReason,
            "finalCompleted": finalSummary.succeededCount, "finalOutputCount": finalOutputs.count,
            "menuFSChecks": menuFSChecks, "startedJobs": session.startedJobCount,
            "addAdded": addResult.addedCount, "addAlreadyPresent": addResult.alreadyPresentCount,
            "addChanged": addResult.changedCount, "addSlot": addResult.slot,
            "slot2Count": slot2Rows.count, "slot2PinnedCount": slot2Rows.filter(\.pinned).count,
            "slot2Paths": slot2Rows.map(\.path), "slot1Count": slot1CountBeforeScopeAdds,
            "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == globalID
        ]
        report.merge(jobFields) { _, new in new }
        return writeBasketRoundtripReport(root: root, phase: "basket-roundtrip-resume", fields: report)
    }
}
