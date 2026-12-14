import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeRecentSearchView {
    var basketSelectionPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 24, height: 24)
                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectionSummary)
                        .font(DroppyUI.bodyFont(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Only completed rows can be selected. Files are checked again at the moment they enter Basket."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            if !selectedOutputs.isEmpty {
                Text(L10n.f("Selected outputs: %@", selectionSummaryNames))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(selectionSummaryNames)
                    .padding(.leading, 32)
            }
            Divider().opacity(0.25)
            HStack(alignment: .center, spacing: 8) {
                Text(L10n.s("Choose Basket destination"))
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Picker(L10n.s("Choose Basket destination"), selection: destinationBinding) {
                    Text(defaultDestinationTitle).tag(-1)
                    ForEach(destinationContext?.topology.availableSlots ?? [0], id: \.self) { slot in
                        Text(BasketSlots.label(forSlot: slot)).tag(slot)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityLabel(L10n.s("Choose Basket destination"))
            }
            .onAppear {
                refreshDestinationContext()
                captureOutputSignets()
            }
            HStack(spacing: 8) {
                Button(L10n.s("Add verified outputs to Basket")) { addSelectedOutputsToBasket() }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .controlSize(.small)
                    .disabled(selectedOutputs.isEmpty || basketAdditionInProgress)
                    .accessibilityLabel(L10n.s("Add verified outputs to Basket"))
                if basketAdditionInProgress {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(L10n.s("Adding verified outputs to Basket"))
                }
                Spacer(minLength: 0)
            }
            if let basketFeedback {
                VStack(alignment: .leading, spacing: 4) {
                    if basketFeedback.destinationRequiresReselection {
                        Text(L10n.s("Destination unavailable. Choose a Basket again."))
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(warningColor)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if basketFeedback.slot >= 0 {
                        Text(L10n.f("Destination: %@", BasketSlots.label(forSlot: basketFeedback.slot)))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(Color.secondary)
                    }
                    Text(basketFeedbackSummary(basketFeedback))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(basketFeedback.missingCount == 0 && basketFeedback.changedCount == 0
                                         && !basketFeedback.destinationRequiresReselection
                                         ? accentColor : warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(basketFeedbackSummary(basketFeedback))
                    if basketFeedback.changedCount > 0 {
                        Text(L10n.s("Changed files were not copied. Review them again to park their current contents."))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(basketFeedback.duplicateLocations) { location in
                        Text(L10n.f("%@ already in %@", duplicateName(for: location.reportID), BasketSlots.label(forSlot: location.slot)))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accentColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(accentColor.opacity(0.22), lineWidth: 1)
        )
    }

    var selectionSummary: String {
        let count = selectedOutputs.count
        if count == 1 { return L10n.s("1 output selected") }
        return L10n.f("%lld outputs selected", count)
    }

    func basketFeedbackSummary(_ report: BasketVerifiedOutputAdditionReport) -> String {
        [
            L10n.f("%lld added", report.addedCount),
            L10n.f("%lld already present", report.alreadyPresentCount),
            L10n.f("%lld missing", report.missingCount),
            L10n.f("%lld changed", report.changedCount)
        ].joined(separator: " · ")
    }

    var selectionSummaryNames: String {
        let urls = selectedOutputs.map { selection -> URL? in
            guard case .succeeded(let url, _, _) = selection.report.status else { return nil }
            return url
        }
        let baseCounts = Dictionary(grouping: urls.compactMap { $0?.lastPathComponent }, by: { $0 })
            .mapValues(\.count)
        return selectedOutputs.map { selection in
            guard case .succeeded(let url, _, _) = selection.report.status else { return selection.report.sourceName }
            let base = url.lastPathComponent
            guard (baseCounts[base] ?? 0) > 1 else { return base }
            let parent = url.deletingLastPathComponent().lastPathComponent
            return parent.isEmpty ? base : "\(parent)/\(base)"
        }.joined(separator: " · ")
    }

    var destinationBinding: Binding<Int> {
        Binding(
            get: { selectedDestinationSlot },
            set: { newValue in
                selectedDestinationSlot = newValue
                explicitDestinationTopology = newValue >= 0
                    ? BasketSlotTopology.current(defaults: session.store.defaultsDomain)
                    : nil
                basketFeedback = nil
            }
        )
    }

    var defaultDestinationTitle: String {
        guard let destinationContext, destinationContext.automaticSlot >= 0 else {
            return L10n.s("Default")
        }
        return L10n.f("Default · %@", BasketSlots.label(forSlot: destinationContext.automaticSlot))
    }

    func refreshDestinationContext() {
        destinationContext = BasketDelivery.destinationContext(defaults: session.store.defaultsDomain)
    }

    func duplicateName(for reportID: UUID) -> String {
        guard let selection = selectedOutputs.first(where: { $0.reportID == reportID }),
              case .succeeded(let url, _, _) = selection.report.status else {
            return L10n.s("Selected output")
        }
        return url.lastPathComponent
    }

    func basketOutputDisplayName(_ report: DropRecipeItemReport) -> String {
        guard case .succeeded(let url, _, _) = report.status else { return report.sourceName }
        return url.lastPathComponent
    }

    func selectionContains(batchID: UUID, reportID: UUID) -> Bool {
        selectedOutputs.contains { $0.batchID == batchID && $0.reportID == reportID }
    }

    /// Off-main capture of bounded content evidence for every reviewed row
    /// that lacks it. Fired from the review surface whenever the deliberate
    /// selection changes — never from idle, menu or search traffic. The
    /// approval action awaits the in-flight capture so even the fastest click
    /// publishes only evidence gathered while the review was on screen.
    func captureOutputSignets() {
        guard selectedOutputs.contains(where: { $0.signet == nil }) else { return }
        signetCaptureTask?.cancel()
        // Marking is synchronous and free of I/O: every row visible in this
        // review requires evidence from this moment, even if the bounded
        // capture is cancelled, loses the race with a rapid re-review, or the
        // file is unreadable exactly while it runs.
        selectedOutputs = selectedOutputs.map { $0.requiringEvidence() }
        let pending = selectedOutputs
        signetCaptureTask = Task {
            let captured = await StructuredOffMain.immediate(priority: .userInitiated) {
                pending.map { $0.withCapturedSignet() }
            }
            guard !Task.isCancelled else { return }
            let byID = Dictionary(uniqueKeysWithValues: captured.map { ($0.reportID, $0) })
            selectedOutputs = selectedOutputs.map { byID[$0.reportID] ?? $0 }
        }
    }

    func toggleOutputSelection(batch: DropRecipeBatchRecord, report: DropRecipeItemReport) {
        if let index = selectedOutputs.firstIndex(where: { $0.batchID == batch.id && $0.reportID == report.id }) {
            selectedOutputs.remove(at: index)
        } else {
            selectedOutputs.append(DropRecipeRecentOutputSelection(
                batch: batch, report: report, archiveRevision: historyStore.archiveRevision
            ))
        }
        basketFeedback = nil
        refreshDestinationContext()
        captureOutputSignets()
    }

    func addSelectedOutputsToBasket() {
        guard !basketAdditionInProgress, !selectedOutputs.isEmpty else { return }
        basketAdditionInProgress = true
        basketFeedback = nil
        let defaults = session.store.defaultsDomain
        let history = historyStore
        let destination: BasketVerifiedOutputDestination
        if selectedDestinationSlot >= 0, let explicitDestinationTopology {
            destination = .slot(selectedDestinationSlot, topology: explicitDestinationTopology)
        } else {
            destination = .automatic
        }
        Task {
            // A click that outran the off-main capture still waits for the
            // evidence gathered from this review instead of publishing
            // unexamined content.
            await signetCaptureTask?.value
            let report = await BasketDelivery.addVerifiedOutputs(
                selections: selectedOutputs,
                historyStore: history,
                destination: destination,
                defaults: defaults
            )
            basketFeedback = report
            basketAdditionInProgress = false
        }
    }


}
