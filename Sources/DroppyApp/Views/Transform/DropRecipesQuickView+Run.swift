import AppKit
import CryptoKit
import SwiftUI

extension DropRecipesQuickView {
    @ViewBuilder
    var runContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !session.phase.isRunning {
                DropRecipeTransferCard(session: session)
                DropRecipeSavedDraftCard(session: session)
            }
            sectionHeader(L10n.s("Run recipe"), tag: runTag.text, tint: runTag.tint)
            switch session.phase {
            case .running(let job):
                DropRecipeRunningCard(
                    job: job,
                    differsFromSelection: session.activeJobDiffersFromSelection,
                    persistenceError: historyStore.runError,
                    onCancel: { session.cancelRun(id: job.id) }
                )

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

    var runTag: (text: String, tint: Color) {
        switch session.phase {
        case .running:
            return (L10n.s("Active job"), DroppyUI.mint)
        case .finished(let summary):
            if summary.failedCount > 0 { return (L10n.s("Needs review"), DroppyUI.amber) }
            if summary.wasCancelled { return (L10n.s("Cancelled"), DroppyUI.amber) }
            return (L10n.s("Done"), DroppyUI.mint)
        case .idle:
            if session.stagedBatch != nil { return (L10n.s("Ready to save"), DropRecipeWorkflowUI.accent) }
            if session.selectedRecipe == nil { return (L10n.s("Choose recipe"), Color.secondary) }
            return (L10n.s("Idle"), Color.secondary)
        }
    }

    func sectionHeader(_ title: String, tag: String? = nil, tint: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(Color.primary)
            Spacer(minLength: 6)
            if let tag {
                TagPill(text: tag, tint: tint)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Recent Batches Tab


}
