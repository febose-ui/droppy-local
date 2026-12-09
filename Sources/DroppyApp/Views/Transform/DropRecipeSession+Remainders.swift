import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeSession {
    /// A durable saved remainder proven to belong to one multipart job. The
    /// record is resolved only through persisted jobID linkage — never inferred
    /// from names, timing, or archive order, and never across jobs.
    enum JobRemainderRecord: Equatable, Sendable {
        case draft(DropRecipeDraft)
        case transfer(DropRecipePartTransfer, overlapsDraft: Bool)

        /// Files the handoff would stage, in saved order.
        var pendingCount: Int {
            switch self {
            case .draft(let draft): return draft.sources.count
            case .transfer(let transfer, _): return transfer.sources.count
            }
        }

        var recipe: DropRecipe? {
            switch self {
            case .draft(let draft): return draft.recipe
            case .transfer(let transfer, _): return transfer.recipe
            }
        }
    }

    struct JobRemainderHandoff: Equatable, Sendable {
        enum Unavailable: Equatable, Sendable {
            /// Durable draft/transfer state has not finished loading.
            case checking
            /// No saved remainder exists at all.
            case none
            /// A remainder exists but cannot be proven for this job: unreadable,
            /// unverifiable, or saved before job linkage existed.
            case unproven
            /// A remainder exists and persisted jobID proves it belongs to a
            /// different job.
            case otherJob
        }

        /// Proven records for the queried job root, saved draft first.
        var records: [JobRemainderRecord]
        /// Why no handoff is offered; nil while proven records exist.
        var unavailable: Unavailable?
    }

    /// Resolves the saved remainder proven to belong to the multipart job
    /// rooted at `rootID`. Only a durable draft or an explicitly recoverable
    /// transfer whose recorded root matches qualifies. Unreadable,
    /// unverifiable, unlinked, already-recorded, or other-job records are
    /// reported honestly — never substituted and never reconstructed.
    func jobRemainderHandoff(rootID: UUID) -> JobRemainderHandoff {
        guard let draftState, let transferInspection else {
            return JobRemainderHandoff(records: [], unavailable: .checking)
        }
        var records: [JobRemainderRecord] = []
        var sawUnproven = false
        var sawOtherJob = false
        switch draftState {
        case .saved(let draft):
            if draft.purpose == .stagedSelection {
                break
            } else if draft.jobID == rootID {
                records.append(.draft(draft))
            } else if draft.jobID == nil {
                sawUnproven = true
            } else {
                sawOtherJob = true
            }
        case .unreadable:
            sawUnproven = true
        case .absent:
            break
        }
        switch transferInspection {
        case .reviewable(let transfer, let overlapsDraft):
            if transfer.jobID == rootID {
                records.append(.transfer(transfer, overlapsDraft: overlapsDraft))
            } else if transfer.jobID == nil {
                sawUnproven = true
            } else {
                sawOtherJob = true
            }
        case .owned(let transfer, _):
            // The part already reached the journal or archive — there is no
            // remainder left to hand off, but its provenance still explains
            // why nothing is offered.
            if transfer.jobID == rootID {
                break
            } else if transfer.jobID == nil {
                sawUnproven = true
            } else {
                sawOtherJob = true
            }
        case .unreadable, .unverifiable:
            sawUnproven = true
        case .absent:
            break
        }
        guard records.isEmpty else {
            return JobRemainderHandoff(records: records, unavailable: nil)
        }
        if sawUnproven {
            return JobRemainderHandoff(records: [], unavailable: .unproven)
        }
        if sawOtherJob {
            return JobRemainderHandoff(records: [], unavailable: .otherJob)
        }
        return JobRemainderHandoff(records: [], unavailable: JobRemainderHandoff.Unavailable.none)
    }

    /// The saved-remainder handoff offered straight from a Recent batch card.
    /// Fires only for the gap case: the batch has no proven job members — a
    /// lone root awaiting its first continuation — and a durable draft or
    /// recoverable transfer proves membership through persisted jobID alone.
    /// Returns nil whenever a job-results scope already covers the batch or
    /// no proven remainder exists, so arbitrary lone roots never become jobs.
    func recentRemainderHandoff(for batch: DropRecipeBatchRecord,
                                in batches: [DropRecipeBatchRecord]) -> JobRemainderHandoff? {
        guard DropRecipeJobReceipt.members(for: batch, in: batches) == nil else { return nil }
        let handoff = jobRemainderHandoff(rootID: batch.jobID ?? batch.id)
        return handoff.records.isEmpty ? nil : handoff
    }

    @discardableResult
    func previewPart(limit: Int, reviewing id: UUID) -> Task<Void, Never>? {
        guard !phase.isRunning, let batch = stagedBatch, batch.id == id, hasPartPreview,
              (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(limit) else { return nil }
        return replacePartPreview(recipe: batch.approvedRecipe, inputs: batch.inputs, expected: batch.plan.destinationIdentity,
                                  limit: limit, origin: batch.origin, jobID: batch.jobID,
                                  jobPartIndex: batch.jobPartIndex)
    }

    @discardableResult
    func previewNextPart(after id: UUID) -> Task<Void, Never>? {
        guard activeTask == nil, !isChangingDraft, phase.finishedSummary?.id == id, let pendingPart else { return nil }
        return replacePartPreview(recipe: pendingPart.recipe, inputs: pendingPart.inputs, expected: pendingPart.destinationIdentity,
                                  limit: pendingPart.limit,
                                  origin: pendingPart.draft.map(StagedOrigin.savedDraft) ?? .fresh,
                                  jobID: pendingPart.jobID, jobPartIndex: pendingPart.jobPartIndex)
    }

    @discardableResult
    func choosePartDestination(reviewing id: UUID) -> Task<Void, Never>? {
        guard !phase.isRunning, !isPicking, !isReviewingPart, !isChangingDraft, let batch = stagedBatch, batch.id == id,
              let part = batch.plan.part else { return nil }
        let generation = nextStagingGeneration()
        isPicking = true
        defer { isPicking = false }
        guard let destination = pickDestination(batch.approvedRecipe.destinationURL),
              generation == stagingGeneration, stagedBatch?.id == id else { return nil }
        var recipe = batch.approvedRecipe
        recipe.destinationPath = destination.standardizedFileURL.path
        return replacePartPreview(recipe: recipe, inputs: batch.inputs, expected: nil, limit: part.limit,
                                  origin: batch.origin, jobID: batch.jobID, jobPartIndex: batch.jobPartIndex)
    }

    func replacePartPreview(recipe: DropRecipe, inputs: [DropRecipeInput], expected: String?,
                                    limit: Int, origin: StagedOrigin, jobID: UUID? = nil,
                                    jobPartIndex: Int? = nil, classifyInputStates: Bool = false) -> Task<Void, Never>? {
        planPart(recipe: recipe, inputs: inputs, expected: expected, limit: limit, classifyInputStates: classifyInputStates) { [weak self] plan in
            self?.showPreview(StagedBatch(approvedRecipe: recipe, inputs: inputs, plan: plan, origin: origin,
                                          jobID: jobID, jobPartIndex: jobPartIndex))
            return nil
        }
    }

    func planPart(recipe: DropRecipe, inputs: [DropRecipeInput], expected: String?, limit: Int,
                          classifyInputStates: Bool = false,
                          apply: @escaping @MainActor (DropRecipePlan) -> Task<Void, Never>?) -> Task<Void, Never>? {
        guard !isReviewingPart else { return nil }
        let generation = nextStagingGeneration()
        isReviewingPart = true
        let task = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                DropRecipePlanner.plan(recipe: recipe, inputs: inputs, expectedDestinationIdentity: expected, partLimit: limit, classifyInputStates: classifyInputStates)
            }
            let plan = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self, generation == self.stagingGeneration else { return }
            self.partReviewTask = nil
            self.isReviewingPart = false
            guard !Task.isCancelled else { return }
            if let execution = apply(plan) { await execution.value }
        }
        partReviewTask = task
        return task
    }

    func scopedBatch(_ batch: DropRecipeBatchRecord, reportID: UUID?) -> DropRecipeBatchRecord {
        guard let reportID else { return batch }
        return DropRecipeBatchRecord(
            id: batch.id,
            finishedAt: batch.finishedAt,
            recipe: batch.recipe,
            reports: batch.reports.filter { $0.id == reportID },
            wasCancelled: batch.wasCancelled,
            completionState: batch.completionState,
            destinationIdentity: batch.destinationIdentity,
            inputCount: batch.inputCount,
            summarizedSkips: batch.summarizedSkips,
            unapprovedReadyCount: batch.unapprovedReadyCount,
            jobID: batch.jobID,
            jobPartIndex: batch.jobPartIndex
        )
    }

    func canStageHistory() -> Bool {
        guard !phase.isRunning, activeTask == nil, !isChangingDraft, !isReviewingPart else { return false }
        guard draftState != nil, transferInspection != nil else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Interrupted-part recovery is still being checked. Try again in a moment."))
            return false
        }
        guard !hasUnresolvedTransfer, draftState != .unreadable else {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Resolve the interrupted saved part before previewing a batch from Recent."))
            return false
        }
        if hasPartPreview || pendingPart != nil {
            actionNotice = ActionNotice(kind: .warning, message: L10n.s("Finish or clear the staged parts before previewing a batch from Recent."))
            return false
        }
        return true
    }

}
