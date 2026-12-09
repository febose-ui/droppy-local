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
    @State private var partSizeText: String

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

    private var isPartPreview: Bool { plan.part != nil || plan.readyOverflowCount > 0 }
    private var requestedPartSize: Int? {
        guard let count = Int(partSizeText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(count) else { return nil }
        return count
    }

    private var previewTitle: String {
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

    private var primaryActionTitle: String {
        if plan.part != nil { return L10n.s("Run Reviewed Part") }
        return switch origin {
        case .fresh: L10n.s("Run Recipe")
        case .retryFailed: L10n.s("Run Retry")
        case .runRemaining: L10n.s("Run Remaining")
        case .savedDraft, .interruptedTransfer: L10n.s("Run Reviewed Part")
        }
    }

    private var readyItems: [DropRecipePlanItem] { plan.items.filter(\.isReady) }
    private var directlyReadyItems: [DropRecipePlanItem] { readyItems.filter { !$0.isCollisionRenamed } }
    private var renamedItems: [DropRecipePlanItem] { readyItems.filter(\.isCollisionRenamed) }
    private var skippedItems: [DropRecipePlanItem] { plan.items.filter { !$0.isReady } }

    private var eligibilityPill: some View {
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

    private var recipeDestinationOverview: some View {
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

    private func overviewRow(systemImage: String, label: String, value: String, detail: String?, missing: Bool) -> some View {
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

    private var partControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let part = plan.part {
                Text(L10n.f("%lld selected · %lld remaining · %lld skipped",
                            plan.readyCount, part.remainingReadyCount, plan.unsupportedCount))
                    .monospacedDigit()
                if part.remainingReadyCount > 0 {
                    Text(L10n.s("Each part needs its own approval."))
                }
            } else {
                Text(L10n.f("%lld ready files, %lld over the limit of %lld. Review part of the list; the rest stays staged.",
                            plan.readyCount, plan.readyOverflowCount, DropRecipeHistoryStore.maxReportsPerBatch))
                    .foregroundStyle(DroppyUI.amber)
            }
            if origin.transfer != nil {
                Text(L10n.s("Review all recovered files together. Closing this preview keeps the interrupted part saved; it never starts automatically."))
                    .foregroundStyle(Color.secondary)
            } else {
                Text(origin.draft == nil
                     ? L10n.s("Unapproved files stay staged only while Droppy is open unless you save them. Recent only recovers the journaled part.")
                     : L10n.s("Approval saves the reviewed part in a durable handoff before its journal. If Droppy stops there, you can review it again; nothing starts automatically."))
                    .foregroundStyle(Color.secondary)
            }
            Text(L10n.s("Ready files to select, in staging order:"))
            HStack(spacing: 8) {
                TextField(L10n.s("Ready files in this part"), text: $partSizeText)
                    .labelsHidden()
                    .frame(width: 62)
                    .accessibilityLabel(L10n.s("Ready files in this part"))
                    .accessibilityHint(L10n.f("Enter a number from 1 to %lld.", DropRecipeHistoryStore.maxReportsPerBatch))
                    .onSubmit(reviewRequestedPart)
                    .disabled(isReviewingPart || origin.transfer != nil)
                Button(L10n.s("Review Part"), action: reviewRequestedPart)
                    .disabled(requestedPartSize == nil || isReviewingPart || origin.transfer != nil)
                if plan.part != nil {
                    Button(L10n.s("Change Destination…"), action: onChoosePartDestination)
                        .disabled(isReviewingPart)
                }
            }
            if isReviewingPart {
                ProgressView(L10n.s("Checking files and output names…"))
                    .controlSize(.small)
            } else if requestedPartSize == nil {
                Text(L10n.f("Enter a number from 1 to %lld.", DropRecipeHistoryStore.maxReportsPerBatch))
                    .foregroundStyle(DroppyUI.amber)
            }
        }
        .font(DroppyUI.bodyFont())
        .fixedSize(horizontal: false, vertical: true)
    }

    private func reviewRequestedPart() {
        if !isReviewingPart, let requestedPartSize { onPreviewPart(requestedPartSize) }
    }

    @ViewBuilder
    private func driftBanner(_ drift: DropRecipeSession.StagedDrift) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.amber)
                Text(driftMessage(drift))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let buttonTitle = driftActionTitle(drift) {
                Button(buttonTitle, action: onApplySelected)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isReviewingPart)
            }
        }
        .padding(DroppyUI.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }

    private func driftMessage(_ drift: DropRecipeSession.StagedDrift) -> String {
        switch drift {
        case .settingsEdited:
            if plan.part != nil { return L10n.s("This part uses the settings shown here, which differ from the saved recipe.") }
            return L10n.f("Settings for %@ changed after staging. This preview stays locked to the earlier settings.", plan.recipe.name)
        case .selectionChanged(let selected):
            return L10n.f("This preview is staged for %@. Selected recipe is now %@.", plan.recipe.name, selected.name)
        case .recipeDeleted:
            return L10n.f("%@ was removed from saved recipes. You can still run this preview or clear it.", plan.recipe.name)
        }
    }

    private func driftActionTitle(_ drift: DropRecipeSession.StagedDrift) -> String? {
        switch drift {
        case .settingsEdited:
            return L10n.s("Update Preview")
        case .selectionChanged(let selected):
            return L10n.f("Switch Preview to %@", selected.name)
        case .recipeDeleted(let replacement):
            return replacement.map { L10n.f("Switch Preview to %@", $0.name) }
        }
    }

    private func displayName(for item: DropRecipePlanItem) -> String {
        let duplicates = Dictionary(grouping: plan.items, by: { $0.sourceName })
        guard (duplicates[item.sourceName]?.count ?? 0) > 1 else { return item.sourceName }
        let parent = item.input.url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty ? item.sourceName : "\(parent)/\(item.sourceName)"
    }

    private var itemList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !directlyReadyItems.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Ready to save"), count: directlyReadyItems.count,
                                             systemImage: "checkmark.circle.fill", tint: DropRecipeWorkflowUI.accent,
                                             initiallyExpanded: true) {
                    ForEach(directlyReadyItems) { item in
                        readyPreviewRow(item)
                    }
                }
            }
            if !renamedItems.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Will be renamed"), count: renamedItems.count,
                                             systemImage: "textformat.abc", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    ForEach(renamedItems) { item in
                        readyPreviewRow(item)
                    }
                }
            }
            if !skippedItems.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Skipped files"), count: skippedItems.count,
                                             systemImage: "minus.circle.fill", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    ForEach(skippedItems) { item in
                        skippedPreviewRow(item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func readyPreviewRow(_ item: DropRecipePlanItem) -> some View {
        if case .ready(let proposed, _, let renamed) = item.outcome {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DropRecipeWorkflowUI.accent)
                Text(displayName(for: item))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "arrow.right")
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(Color.secondary)
                Text(proposed)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if renamed {
                    TagPill(text: L10n.s("Renamed"), tint: DropRecipeWorkflowUI.warning)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func skippedPreviewRow(_ item: DropRecipePlanItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "minus.circle.fill")
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DropRecipeWorkflowUI.warning)
            Text(displayName(for: item))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if case .unsupported(let reason) = item.outcome {
                Text(reason.message)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DropRecipeWorkflowUI.warning)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }

}
