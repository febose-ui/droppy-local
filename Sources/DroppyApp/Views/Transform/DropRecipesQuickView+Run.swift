import AppKit
import CryptoKit
import SwiftUI

extension DropRecipesQuickView {
    @ViewBuilder
    var runContent: some View {
        if !session.phase.isRunning { DropRecipeTransferCard(session: session) }
        if !session.phase.isRunning { DropRecipeSavedDraftCard(session: session) }
        switch session.phase {
        case .running(let job):
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.s("Active job"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(Color.secondary)
                    .textCase(.uppercase)
                DropRecipeRunningCard(
                    job: job,
                    differsFromSelection: session.activeJobDiffersFromSelection,
                    persistenceError: historyStore.runError,
                    onCancel: { session.cancelRun(id: job.id) }
                )
            }

        case .finished(let summary):
            DropRecipeSummaryCard(
                summary: summary,
                compact: true,
                onRetryFailed: session.retryFinishedAction(for: summary),
                pendingPartCount: session.pendingPartCount,
                isReviewingPart: session.isReviewingPart,
                onPreviewNextPart: session.pendingPartCount > 0 ? { session.previewNextPart(after: summary.id) } : nil,
                remainingIsSaved: session.isPendingPartSaved,
                onSaveRemaining: session.canSaveRemainingDraft ? { Task { await session.saveRemainingDraft(after: summary.id) } } : nil,
                isSavingRemaining: session.isChangingDraft,
                onReceipt: { receiptRequest = DropRecipeReceiptRequest.summary(summary) },
                onOpenRecent: { _ = DropRecipesWindowController.shared.showRecentBatch(summary.id, activate: false) },
                onReveal: { _ = session.revealSucceededOutputs(reviewing: summary.id) },
                onDone: { session.clearBatch(reviewing: summary.id) }
            )

        case .idle:
            if let warning = store.loadWarning {
                warningBanner(warning)
            }
            if !session.hasPartPreview {
                if let recipe = session.selectedRecipe {
                    recipeSelectorCard(recipe)
                } else {
                    emptyGuidanceCard
                }
            }
            if let batch = session.stagedBatch {
                DropRecipePreviewCard(batch: batch, session: session, compact: true, onOpenEditor: onOpenSettings)
                    .id(batch.id)
            } else if let recipe = session.selectedRecipe, !recipe.hasDestinationPath || !selectedValidationIssues.isEmpty {
                setupGuidanceCard(recipe: recipe, issues: selectedValidationIssues)
            }
            if let recipe = session.selectedRecipe, !session.hasPartPreview {
                DropRecipeDropZone(
                    recipeName: recipe.name,
                    compact: true,
                    isTargeted: $isDropTargeted,
                    onDrop: { session.stageDrop($0) },
                    onChooseFiles: { session.chooseInputFiles() }
                )
            }
        }
    }
}
