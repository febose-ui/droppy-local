import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeSession {
    /// Explicitly previews ONLY eligible `.failed` files from a past batch
    /// using that batch's immutable recipe snapshot and destination. Never
    /// auto-runs, never retries succeeded/skipped/cancelled items, and never
    /// silently rebinds missing or replaced same-path impostors.
    @discardableResult
    func prepareRetryFailed(for batch: DropRecipeBatchRecord, reportID: UUID? = nil) -> RetryPreparationOutcome {
        guard canStageHistory() else { return .busy }
        let batch = scopedBatch(batch, reportID: reportID)
        let inspection = DropRecipeHistoryVerification.inspectFailedRetry(for: batch)
        guard inspection.totalFailedCount > 0 else {
            return .noFailedItems
        }
        guard !inspection.eligibleInputs.isEmpty else {
            let message: String
            if inspection.replacedCount > 0 && inspection.missingCount == 0 {
                message = L10n.s("Failed files were replaced at their paths and won’t be retried automatically. Restage the files you want to run.")
            } else if inspection.missingCount > 0 && inspection.replacedCount == 0 {
                message = L10n.s("Failed files are no longer at their original paths. Restage them manually to run again.")
            } else {
                message = L10n.s("Original failed files couldn’t be confirmed (missing or replaced). Restage them manually to run again.")
            }
            actionNotice = ActionNotice(kind: .warning, message: message)
            return .noneEligible(inspection)
        }

        let planned = DropRecipePlanner.plan(recipe: batch.recipe, inputs: inspection.eligibleInputs,
                                             expectedDestinationIdentity: batch.destinationIdentity)
        let context = RetryContext(
            sourceBatchID: batch.id,
            sourceRecipeName: batch.recipe.name,
            excludedMissingCount: inspection.missingCount,
            excludedReplacedCount: inspection.replacedCount,
            excludedUnverifiableCount: inspection.unverifiableCount,
            excludedNames: inspection.excluded.map(\.sourceName)
        )
        showPreview(StagedBatch(
            approvedRecipe: batch.recipe,
            inputs: inspection.eligibleInputs,
            plan: planned,
            origin: .retryFailed(context)
        ))
        return .staged(planned, inspection)
    }

    /// Explicitly previews ONLY verified `.notAttempted` files from an
    /// `.interrupted` batch using that batch's immutable recipe snapshot and
    /// explicit destination. `.unconfirmed` files (stopped mid-file / after
    /// publish before receipt) are always excluded, missing/replaced sources
    /// are never silently rebound, and moved/missing destinations are refused
    /// rather than silently relinked.
    @discardableResult
    func prepareRunRemaining(for batch: DropRecipeBatchRecord, reportID: UUID? = nil) -> RemainderPreparationOutcome {
        guard canStageHistory() else { return .busy }
        let batch = scopedBatch(batch, reportID: reportID)
        guard batch.isInterrupted else { return .notInterrupted }

        let inspection = DropRecipeHistoryVerification.inspectRemainder(for: batch)
        guard inspection.totalNotAttemptedCount > 0 else {
            if inspection.unconfirmedCount > 0 {
                actionNotice = ActionNotice(
                    kind: .warning,
                    message: L10n.s("No unattempted files remain. Check the destination folder for any unconfirmed files and restage manually if needed.")
                )
            }
            return .noRemainingItems(inspection)
        }
        guard inspection.destinationIssues.isEmpty else {
            let reason = inspection.destinationIssues.first?.message
                ?? L10n.s("The destination folder no longer exists or is not a folder.")
            actionNotice = ActionNotice(kind: .warning, message: reason)
            return .invalidDestination(inspection)
        }
        guard !inspection.eligibleInputs.isEmpty else {
            let message: String
            if inspection.replacedCount > 0 && inspection.missingCount == 0 {
                message = L10n.s("Remaining files were replaced at their paths and won’t be run automatically. Restage the files you want to run.")
            } else if inspection.missingCount > 0 && inspection.replacedCount == 0 {
                message = L10n.s("Remaining files are no longer at their original paths. Restage them manually to run again.")
            } else {
                message = L10n.s("Remaining files couldn’t be confirmed as the originals (missing or replaced). Restage them manually to run again.")
            }
            actionNotice = ActionNotice(kind: .warning, message: message)
            return .noneEligible(inspection)
        }

        let planned = DropRecipePlanner.plan(recipe: batch.recipe, inputs: inspection.eligibleInputs,
                                             expectedDestinationIdentity: batch.destinationIdentity)
        let context = RemainderContext(
            sourceBatchID: batch.id,
            sourceRecipeName: batch.recipe.name,
            excludedMissingCount: inspection.missingCount,
            excludedReplacedCount: inspection.replacedCount,
            excludedUnverifiableCount: inspection.unverifiableCount,
            excludedNames: inspection.excludedNotAttempted.map(\.sourceName),
            unconfirmedNames: inspection.unconfirmedNames
        )
        // A later run cannot edit the interrupted receipt, so the explicitly
        // approved remainder is a continuation of that exact job. Roots are
        // implicitly part 1; pre-index continuations stay honestly unordered.
        let finishedIndex = batch.jobPartIndex ?? (batch.jobID == nil ? 1 : nil)
        showPreview(StagedBatch(
            approvedRecipe: batch.recipe,
            inputs: inspection.eligibleInputs,
            plan: planned,
            origin: .runRemaining(context),
            jobID: batch.jobID ?? batch.id,
            jobPartIndex: finishedIndex.map { $0 + 1 }
        ))
        return .staged(planned, inspection)
    }

    /// Explicit opt-in action to re-plan the staged inputs against the currently
    /// selected/updated recipe after Settings edits or recipe selection changes.
    func applySelectedRecipeToStagedBatch(reviewing id: UUID? = nil) {
        guard !phase.isRunning, let batch = stagedBatch, id == nil || id == batch.id, let target = selectedRecipe else { return }
        let expected = target.destinationPath == batch.approvedRecipe.destinationPath ? batch.plan.destinationIdentity : nil
        if let part = batch.plan.part {
            _ = replacePartPreview(recipe: target, inputs: batch.inputs, expected: expected, limit: part.limit,
                                   origin: batch.origin, jobID: batch.jobID, jobPartIndex: batch.jobPartIndex)
            return
        }
        let planned = DropRecipePlanner.plan(recipe: target, inputs: batch.inputs, expectedDestinationIdentity: expected)
        showPreview(StagedBatch(
            approvedRecipe: target,
            inputs: batch.inputs,
            plan: planned,
            origin: batch.origin,
            jobID: batch.jobID,
            jobPartIndex: batch.jobPartIndex
        ))
    }

    func clearBatch(reviewing id: UUID? = nil) {
        guard !phase.isRunning, activeTask == nil, !isChangingDraft,
              id == nil || id == stagedBatch?.id || id == phase.finishedSummary?.id else { return }
        nextStagingGeneration()
        pendingPart = nil
        stagedBatch = nil
        actionNotice = nil
        phase = .idle
    }


}
