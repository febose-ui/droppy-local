import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// DropRecipePreviewCard — the body's section builders: part controls, drift
/// banner and the item list rows. Split from the card; same struct.
extension DropRecipePreviewCard {
    var partControls: some View {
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

    func reviewRequestedPart() {
        if !isReviewingPart, let requestedPartSize { onPreviewPart(requestedPartSize) }
    }

    @ViewBuilder
    func driftBanner(_ drift: DropRecipeSession.StagedDrift) -> some View {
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

    func driftMessage(_ drift: DropRecipeSession.StagedDrift) -> String {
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

    func driftActionTitle(_ drift: DropRecipeSession.StagedDrift) -> String? {
        switch drift {
        case .settingsEdited:
            return L10n.s("Update Preview")
        case .selectionChanged(let selected):
            return L10n.f("Switch Preview to %@", selected.name)
        case .recipeDeleted(let replacement):
            return replacement.map { L10n.f("Switch Preview to %@", $0.name) }
        }
    }

    func displayName(for item: DropRecipePlanItem) -> String {
        let duplicates = Dictionary(grouping: plan.items, by: { $0.sourceName })
        guard (duplicates[item.sourceName]?.count ?? 0) > 1 else { return item.sourceName }
        let parent = item.input.url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty ? item.sourceName : "\(parent)/\(item.sourceName)"
    }

    var itemList: some View {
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
    func readyPreviewRow(_ item: DropRecipePlanItem) -> some View {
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

    func skippedPreviewRow(_ item: DropRecipePlanItem) -> some View {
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
