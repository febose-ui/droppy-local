import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeSession {
    @discardableResult
    func startRun(
        reviewing id: UUID? = nil,
        beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)? = nil,
        afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)? = nil,
        afterArchiveCommit: (@Sendable () -> Void)? = nil,
        beforeTransferWrite: (@Sendable () -> Void)? = nil,
        afterTransferWrite: (@Sendable () -> Void)? = nil,
        afterDraftAdvance: (@Sendable () -> Void)? = nil,
        afterJournalBegin: (@Sendable () -> Void)? = nil
    ) -> Task<Void, Never>? {
        guard !phase.isRunning, activeTask == nil, !isPicking, !isReviewingPart, !isChangingDraft else { return nil }
        guard let batch = stagedBatch, batch.plan.canRun else { return nil }
        guard id == nil || batch.id == id else { return nil }
        if batch.origin.transfer != nil, batch.plan.part?.remainingReadyCount != 0 { return nil }
        if let part = batch.plan.part {
            guard id == batch.id else { return nil }
            return planPart(recipe: batch.approvedRecipe, inputs: batch.inputs, expected: batch.plan.destinationIdentity,
                            limit: part.limit) { [weak self] checked in
                guard let self, self.stagedBatch?.id == batch.id else { return nil }
                if checked != batch.plan {
                    self.showPreview(StagedBatch(approvedRecipe: batch.approvedRecipe, inputs: batch.inputs, plan: checked,
                                                 origin: batch.origin, jobID: batch.jobID,
                                                 jobPartIndex: batch.jobPartIndex))
                    self.actionNotice = ActionNotice(kind: .warning, message: L10n.s("Files, destination, or output names changed. Review the updated preview before running."))
                    return nil
                }
                return self.runApproved(batch, beforeEachItem: beforeEachItem, afterPublishBeforeReceipt: afterPublishBeforeReceipt,
                                        afterArchiveCommit: afterArchiveCommit, beforeTransferWrite: beforeTransferWrite,
                                        afterTransferWrite: afterTransferWrite, afterDraftAdvance: afterDraftAdvance,
                                        afterJournalBegin: afterJournalBegin)
            }
        }
        return runApproved(batch, beforeEachItem: beforeEachItem, afterPublishBeforeReceipt: afterPublishBeforeReceipt,
                           afterArchiveCommit: afterArchiveCommit, beforeTransferWrite: beforeTransferWrite,
                           afterTransferWrite: afterTransferWrite, afterDraftAdvance: afterDraftAdvance,
                           afterJournalBegin: afterJournalBegin)
    }

    func runApproved(
        _ batch: StagedBatch,
        beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)?,
        afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)?,
        afterArchiveCommit: (@Sendable () -> Void)?,
        beforeTransferWrite: (@Sendable () -> Void)?,
        afterTransferWrite: (@Sendable () -> Void)?,
        afterDraftAdvance: (@Sendable () -> Void)?,
        afterJournalBegin: (@Sendable () -> Void)?
    ) -> Task<Void, Never>? {
        // Lock execution strictly to the approved snapshot plan so subsequent
        // Settings edits or selection changes cannot alter or duplicate the job.
        let approvedPlan = batch.plan
        // A recovered transfer is the durable identity of its approved part.
        // Reuse it on explicit reapproval so the journal/archive ownership
        // reconciliation remains tied to the same batch instead of minting an
        // unrelated identity. Fresh approvals still receive a fresh identity.
        let jobID = batch.origin.transfer?.batchID ?? UUID()
        let historyStorage = historyStore.storage
        let approvedTransfer: DropRecipePartTransfer?
        if batch.origin.usesDurableHandoff {
            do {
                approvedTransfer = try DropRecipePartTransfer.make(batchID: jobID, recipe: approvedPlan.recipe,
                    destinationIdentity: approvedPlan.destinationIdentity, inputs: approvedPlan.items.map(\.input),
                    limit: approvedPlan.part?.limit ?? approvedPlan.readyCount, jobID: batch.jobID,
                    jobPartIndex: batch.jobPartIndex)
            } catch {
                actionNotice = ActionNotice(kind: .warning,
                                            message: L10n.s((error as? DropRecipeDraftError ?? .write).messageKey))
                return nil
            }
        } else {
            approvedTransfer = nil
        }
        nextStagingGeneration()
        historyStore.setRunError(nil)
        startedJobCount += 1
        stagedBatch = nil
        actionNotice = nil
        phase = .running(ActiveJob(
            id: jobID,
            recipe: approvedPlan.recipe,
            progress: DropRecipeRunProgress(completed: 0, total: approvedPlan.items.count, currentFilename: nil)
        ))

        let task = Task { [weak self] in
            let journal = DropRecipeRunner.JournalHooks(
                batchID: jobID,
                storage: historyStorage,
                onHistoryChange: { [weak self] outcome, stopped in
                    guard let self else { return }
                    self.historyStore.apply(outcome.snapshot)
                    if let key = outcome.errorKey {
                        let message = L10n.s(key)
                        self.historyStore.setRunError(stopped
                            ? L10n.f("Batch stopped before the remaining files could run. %@", message)
                            : message)
                    }
                },
                afterPublishBeforeReceipt: afterPublishBeforeReceipt,
                afterArchiveCommit: afterArchiveCommit,
                draft: batch.origin.draft,
                transfer: approvedTransfer,
                replacingTransfer: batch.origin.transfer,
                jobID: batch.jobID,
                jobPartIndex: batch.jobPartIndex,
                beforeTransferWrite: beforeTransferWrite,
                afterTransferWrite: afterTransferWrite,
                afterDraftAdvance: afterDraftAdvance,
                afterJournalBegin: afterJournalBegin
            )
            let summary = await DropRecipeRunner.execute(
                plan: approvedPlan,
                journal: journal,
                progress: { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, case .running(let current) = self.phase, current.id == jobID else { return }
                        self.phase = .running(ActiveJob(id: jobID, recipe: current.recipe, progress: update))
                    }
                },
                beforeEachItem: beforeEachItem
            )
            guard let self, self.phase.activeJob?.id == jobID else { return }
            if batch.origin.usesDurableHandoff {
                self.transferInspection = await historyStorage.inspectTransfer()
            }
            var continuingDraft: DropRecipeDraft?
            if batch.origin.usesDurableHandoff {
                let current = await historyStorage.loadDraft()
                self.draftState = current
                if let previous = batch.origin.draft,
                   case .saved(let saved) = current, saved.recipe == previous.recipe,
                   Set(saved.sources.map(\.id)).isSubset(of: Set(previous.sources.map(\.id))) {
                    continuingDraft = saved
                }
            }
            if let part = approvedPlan.part, !batch.origin.usesDurableHandoff || self.historyStore.runError == nil {
                let included = Set(approvedPlan.items.map(\.id))
                // Only a durably finished cancellation can be resumed from the
                // live list. Otherwise the approved part belongs to Recent.
                let cancelled = self.historyStore.runError == nil
                    ? Set(summary.reports.filter { $0.status == .cancelled }.map(\.id)) : []
                let remaining = batch.inputs.filter { !included.contains($0.id) || cancelled.contains($0.id) }
                if !remaining.isEmpty {
                    // The next approved part's position continues the durable
                    // chain: the finished part's own index + 1, with the root
                    // implicitly 1. A pre-index continuation leaves it nil so
                    // the job stays honestly unordered rather than guessed.
                    let finishedIndex = summary.jobPartIndex ?? (summary.jobID == nil ? 1 : nil)
                    self.pendingPart = PendingPart(recipe: approvedPlan.recipe, destinationIdentity: approvedPlan.destinationIdentity,
                                                   inputs: remaining, limit: part.limit, draft: continuingDraft,
                                                   jobID: summary.jobID ?? summary.id,
                                                   jobPartIndex: finishedIndex.map { $0 + 1 })
                }
            }
            if approvedPlan.part != nil, self.historyStore.runError != nil {
                self.actionNotice = ActionNotice(kind: .warning, message: L10n.s("Check Recent and the destination for the approved part. Its files were not put back in the staged list."))
            }
            self.nextStagingGeneration()
            self.activeTask = nil
            self.phase = .finished(summary)
        }
        activeTask = task
        return task
    }

    func cancelRun(id: UUID? = nil) {
        guard id == nil || phase.activeJob?.id == id else { return }
        activeTask?.cancel()
    }


}
