import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DropRecipePreviewCard: View {
    let plan: DropRecipePlan
    let drift: DropRecipeSession.StagedDrift?
    var origin: DropRecipeSession.StagedOrigin = .fresh
    var compact: Bool = false
    var onOpenEditor: (() -> Void)? = nil
    let onApplySelected: () -> Void
    let onClear: () -> Void
    let onRun: () -> Void
    let onPreviewPart: (Int) -> Void
    let onChoosePartDestination: () -> Void
    let isReviewingPart: Bool
    let onSaveDraft: () -> Void
    let saveDraftBlocker: DropRecipeSession.StagedDraftSaveBlocker?
    let isChangingDraft: Bool
    @State var partSizeText: String

    init(
        batch: DropRecipeSession.StagedBatch, session: DropRecipeSession, compact: Bool,
        onOpenEditor: (() -> Void)? = nil
    ) {
        self.plan = batch.plan
        self.drift = session.stagedDrift
        self.origin = batch.origin
        self.isReviewingPart = session.isReviewingPart
        self.compact = compact
        self.onOpenEditor = onOpenEditor
        self.onApplySelected = { session.applySelectedRecipeToStagedBatch(reviewing: batch.id) }
        self.onClear = { session.clearBatch(reviewing: batch.id) }
        self.onRun = { session.startRun(reviewing: batch.id) }
        self.onPreviewPart = { session.previewPart(limit: $0, reviewing: batch.id) }
        self.onChoosePartDestination = { session.choosePartDestination(reviewing: batch.id) }
        self.onSaveDraft = { Task { await session.saveStagedBatchAsDraft(reviewing: batch.id) } }
        self.saveDraftBlocker = session.stagedDraftSaveBlocker(for: batch)
        self.isChangingDraft = session.isChangingDraft
        self._partSizeText = State(initialValue: String(batch.plan.part?.limit ?? DropRecipeHistoryStore.maxReportsPerBatch))
    }

    var isPartPreview: Bool { plan.part != nil || plan.readyOverflowCount > 0 }
    var requestedPartSize: Int? {
        guard let count = Int(partSizeText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(count) else { return nil }
        return count
    }

    var previewTitle: String {
        if origin.transfer != nil { return L10n.s("Interrupted part preview") }
        if origin.draft != nil { return L10n.s("Saved draft preview") }
        if plan.part != nil { return L10n.s("Part preview") }
        return switch origin {
        case .fresh: L10n.s("Dry-run preview")
        case .retryFailed: L10n.s("Retry failed preview")
        case .runRemaining: L10n.s("Remaining files preview")
        case .savedDraft: L10n.s("Saved draft preview")
        case .interruptedTransfer: L10n.s("Interrupted part preview")
        }
    }

    var primaryActionTitle: String {
        if plan.part != nil { return L10n.s("Run Reviewed Part") }
        return switch origin {
        case .fresh: L10n.s("Run Recipe")
        case .retryFailed: L10n.s("Run Retry")
        case .runRemaining: L10n.s("Run Remaining")
        case .savedDraft, .interruptedTransfer: L10n.s("Run Reviewed Part")
        }
    }

    var readyItems: [DropRecipePlanItem] { plan.items.filter(\.isReady) }
    var directlyReadyItems: [DropRecipePlanItem] { readyItems.filter { !$0.isCollisionRenamed } }
    var renamedItems: [DropRecipePlanItem] { readyItems.filter(\.isCollisionRenamed) }
    var skippedItems: [DropRecipePlanItem] { plan.items.filter { !$0.isReady } }

    var eligibilityPill: some View {
        Text(L10n.f("%lld ready to save", plan.readyCount))
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(plan.canRun ? DropRecipeWorkflowUI.accent : DropRecipeWorkflowUI.warning)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 9)
            .padding(.vertical, DroppyUI.Space.xs)
            .background((plan.canRun ? DropRecipeWorkflowUI.accent : DropRecipeWorkflowUI.warning).opacity(0.13), in: Capsule())
            .accessibilityLabel(L10n.f("%lld files are ready to save", plan.readyCount))
    }

    var recipeDestinationOverview: some View {
        VStack(alignment: .leading, spacing: 8) {
            overviewRow(systemImage: "slider.horizontal.3",
                        label: L10n.s("Recipe"),
                        value: plan.recipe.name,
                        detail: plan.recipe.shortSummary,
                        missing: false)
            overviewRow(systemImage: "folder",
                        label: L10n.s("Destination"),
                        value: plan.recipe.destinationURL?.path ?? L10n.s("No destination selected"),
                        detail: plan.recipe.destinationURL == nil ? L10n.s("Choose a destination before running this recipe.") : nil,
                        missing: plan.recipe.destinationURL == nil)
        }
        .padding(DroppyUI.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DropRecipeWorkflowUI.quietFill, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }

    func overviewRow(systemImage: String, label: String, value: String, detail: String?, missing: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(missing ? DropRecipeWorkflowUI.warning : Color.secondary)
                .frame(width: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(Color.secondary)
                Text(value)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(missing ? DropRecipeWorkflowUI.warning : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(value)
                if let detail {
                    Text(detail)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(previewTitle)
                            .font(DroppyUI.titleFont(.semibold))
                            .foregroundStyle(Color.primary)
                        Text(L10n.s("Review the exact output names before anything is written."))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 4) {
                        eligibilityPill
                        if plan.collisionCount > 0 || plan.unsupportedCount > 0 {
                            Text(L10n.f("%lld renamed · %lld skipped", plan.collisionCount, plan.unsupportedCount))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }
                }

                recipeDestinationOverview

                if isPartPreview {
                    partControls
                }
                if plan.items.count > DropRecipeHistoryStore.maxReportsPerBatch, plan.canRun {
                    Text(L10n.f("Recent keeps a report for each ready file (%lld) and summarizes skipped files (%lld) by reason.",
                                plan.readyCount, plan.unsupportedCount))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if case .retryFailed(let retryContext) = origin, retryContext.totalExcluded > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.amber)
                            Text(L10n.f("%lld failed files couldn’t be confirmed as originals (missing or replaced) and were excluded. Restage them manually to run again.",
                                        retryContext.totalExcluded))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !retryContext.excludedNames.isEmpty {
                            Text(retryContext.excludedNames.joined(separator: ", "))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(DroppyUI.Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                }

                if case .runRemaining(let remainderContext) = origin {
                    if remainderContext.unconfirmedCount > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "questionmark.circle.fill")
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                Text(L10n.f("%lld interrupted files stopped mid-file and were excluded because their outcome can’t be proven. Check the destination folder and restage manually if needed.",
                                            remainderContext.unconfirmedCount))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(remainderContext.unconfirmedNames.joined(separator: ", "))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                                .lineLimit(2)
                        }
                        .padding(DroppyUI.Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                    }
                    if remainderContext.totalExcludedSources > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.shield.fill")
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                Text(L10n.f("%lld remaining files couldn’t be confirmed as originals (missing or replaced) and were excluded. Restage them manually to run again.",
                                            remainderContext.totalExcludedSources))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(remainderContext.excludedNames.joined(separator: ", "))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                                .lineLimit(2)
                        }
                        .padding(DroppyUI.Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                    }
                }

                if !origin.usesDurableHandoff, let drift {
                    driftBanner(drift)
                }

                Divider().opacity(0.25)

                Group {
                    if (compact || isPartPreview) && plan.items.count > 5 {
                        ScrollView(.vertical) {
                            itemList
                        }
                        .frame(maxHeight: 150)
                    } else {
                        itemList
                    }
                }

                Divider().opacity(0.25)

                if !plan.validationIssues.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.validationIssues, id: \.self) { issue in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                Text(issue == .destinationIdentityUnverified && plan.part != nil
                                     ? L10n.s("The original destination could not be verified. Use Change Destination to choose a folder and review again.")
                                     : issue.message)
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                            }
                        }
                        if plan.part == nil, let onOpenEditor {
                            Button(L10n.s("Edit in Settings…"), action: onOpenEditor)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    .padding(DroppyUI.Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                }

                if let saveDraftBlocker {
                    Text(DropRecipeSession.stagedDraftSaveBlockerMessage(saveDraftBlocker))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if !origin.usesDurableHandoff, plan.part == nil, plan.readyOverflowCount == 0 {
                        Button(L10n.s("Save Draft"), action: onSaveDraft)
                            .disabled(saveDraftBlocker != nil || isChangingDraft)
                            .help(saveDraftBlocker.map(DropRecipeSession.stagedDraftSaveBlockerMessage) ?? L10n.s("Save this reviewed selection without running it"))
                    }
                    if isPartPreview {
                        if origin.transfer != nil {
                            Button(L10n.s("Close Part Preview"), action: onClear)
                        } else if origin.draft != nil {
                            Button(L10n.s("Close Draft Preview"), action: onClear)
                        } else {
                            DropRecipeClearPartsButton(onClear: onClear)
                        }
                    } else {
                        Button(L10n.s("Clear"), action: onClear)
                    }
                    Spacer()
                    if plan.part != nil {
                        Button(action: onRun) {
                            Label(primaryActionTitle, systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DroppyUI.mint)
                        .controlSize(.large)
                        .disabled(!plan.canRun || isReviewingPart || requestedPartSize != plan.part?.limit
                                  || (origin.transfer != nil && plan.part?.remainingReadyCount != 0))
                        .keyboardShortcut(.return, modifiers: .command)
                        .accessibilityHint(L10n.s("Starts only the files shown as ready in this preview."))
                    } else if !isPartPreview {
                        Button(action: onRun) {
                            Label(primaryActionTitle, systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DroppyUI.mint)
                        .controlSize(.large)
                        .disabled(!plan.canRun)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityHint(L10n.s("Starts only the files shown as ready in this preview."))
                    }
                }
            }
            .padding(DroppyUI.Space.l)
        }
    }
}
