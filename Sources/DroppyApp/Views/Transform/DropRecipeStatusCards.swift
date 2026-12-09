import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DropRecipeClearPartsButton: View {
    let onClear: () -> Void
    @State private var confirmsClear = false

    var body: some View {
        Button(L10n.s("Clear Staged Files…")) { confirmsClear = true }
            .alert(L10n.s("Clear the staged file list?"), isPresented: $confirmsClear) {
                Button(L10n.s("Clear"), role: .destructive, action: onClear)
                Button(L10n.s("Cancel"), role: .cancel) {}
            } message: {
                Text(L10n.s("Only the staged list is removed. Recent and exported files are unchanged."))
            }
    }
}

struct DropRecipeTransferCard: View {
    @ObservedObject var session: DropRecipeSession
    @State private var discard: DropRecipeHistoryStorage.TransferInspection?

    var body: some View {
        Group {
            if session.stagedBatch?.origin.transfer == nil, let inspection = session.transferInspection {
                switch inspection {
                case .absent, .owned:
                    EmptyView()
                case .reviewable(let transfer, let overlapsDraft):
                    card(inspection: inspection, transfer: transfer,
                         title: L10n.s("Interrupted part"),
                         message: L10n.s("Droppy stopped after saving this part’s handoff but before writing its recovery journal. No files were exported. Review the part again or discard the record."),
                         overlapsDraft: overlapsDraft, canReview: true)
                case .unreadable:
                    card(inspection: inspection, transfer: nil,
                         title: L10n.s("Interrupted part needs review"),
                         message: L10n.s("The interrupted part record couldn’t be read. It won’t be restaged automatically. Check Recent and the destination before discarding it."),
                         overlapsDraft: false, canReview: false)
                case .unverifiable(let transfer, _):
                    card(inspection: inspection, transfer: transfer,
                         title: L10n.s("Interrupted part needs review"),
                         message: L10n.s("Droppy can’t prove whether this part started. It won’t be restaged automatically. Check Recent and the destination before discarding it or running another batch."),
                         overlapsDraft: false, canReview: false)
                }
            }
        }
        .alert(L10n.s("Discard the interrupted part record?"), isPresented: Binding(
            get: { discard != nil },
            set: { if !$0 { discard = nil } }
        ), presenting: discard) { expected in
            Button(L10n.s("Discard"), role: .destructive) {
                discard = nil
                Task { await session.discardTransfer(expected: expected) }
            }
            Button(L10n.s("Cancel"), role: .cancel) { discard = nil }
        } message: { expected in
            if case .reviewable(_, true) = expected {
                Text(L10n.s("Only the interrupted-part record is removed. The same files remain in the saved draft; files, exports, and Recent are unchanged."))
            } else {
                Text(L10n.s("Only the interrupted-part record is removed. Files, exports, the saved draft, and Recent are unchanged."))
            }
        }
    }

    private func card(inspection: DropRecipeHistoryStorage.TransferInspection,
                      transfer: DropRecipePartTransfer?, title: String, message: String,
                      overlapsDraft: Bool, canReview: Bool) -> some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(DroppyUI.emphasisFont(.semibold))
                if let transfer, let recipe = transfer.recipe {
                    Text(L10n.f("Pending files: %lld · %@", transfer.sources.count, recipe.name))
                        .font(DroppyUI.bodyFont(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if let path = recipe.destinationPath {
                        Label(path, systemImage: "folder")
                            .font(DroppyUI.bodyFont())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                    }
                }
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                if overlapsDraft {
                    Text(L10n.s("The same files are also still in the saved draft."))
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if canReview, let transfer {
                        Button(L10n.s("Review Interrupted Part")) { Task { await session.openTransfer(transfer) } }
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                            .disabled(!session.canOpenTransfer)
                    }
                    Button(L10n.s("Discard Part…")) { discard = inspection }
                        .disabled(!session.canDiscardTransfer)
                }
            }
            .font(DroppyUI.bodyFont())
            .padding(DroppyUI.Space.ml)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct DropRecipeSavedDraftCard: View {
    @ObservedObject var session: DropRecipeSession
    @State private var discard: DropRecipeHistoryStorage.DraftState?

    var body: some View {
        if session.stagedBatch?.origin.draft == nil, let state = session.draftState, state != .absent {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.s("Saved draft")).font(DroppyUI.emphasisFont(.semibold))
                    if case .saved(let draft) = state, let recipe = draft.recipe {
                        Text(L10n.f("Pending files: %lld · %@", draft.sources.count, recipe.name))
                            .font(DroppyUI.bodyFont(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        if let path = recipe.destinationPath {
                            Label(path, systemImage: "folder")
                                .font(DroppyUI.bodyFont())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(path)
                        }
                        Text(L10n.s("Opening a draft checks the originals and destination. It does not run anything."))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(L10n.s(DropRecipeDraftError.unreadable.messageKey))
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        if case .saved(let draft) = state {
                            Button(L10n.s("Open Draft Preview")) { Task { await session.openDraft(draft) } }
                                .buttonStyle(.borderedProminent)
                                .tint(DroppyUI.mint)
                                .disabled(!session.canOpenDraft)
                        }
                        Button(L10n.s("Discard Draft…")) { discard = state }
                            .disabled(!session.canDiscardDraft)
                    }
                }
                .font(DroppyUI.bodyFont())
                .padding(DroppyUI.Space.ml)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .alert(L10n.s("Discard the saved draft?"), isPresented: Binding(
                get: { discard != nil },
                set: { if !$0 { discard = nil } }
            ), presenting: discard) { expected in
                Button(L10n.s("Discard"), role: .destructive) {
                    discard = nil
                    Task { await session.discardDraft(expected: expected) }
                }
                Button(L10n.s("Cancel"), role: .cancel) { discard = nil }
            } message: { _ in
                Text(L10n.s("Only the saved draft is removed. Staged files, exports, and Recent are unchanged."))
            }
        }
    }
}

struct DropRecipeRunningCard: View {
    let job: DropRecipeSession.ActiveJob
    let differsFromSelection: Bool
    var persistenceError: String? = nil
    let onCancel: () -> Void

    var body: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.f("Running %@", job.recipe.name))
                            .font(DroppyUI.emphasisFont(.semibold))
                        Text(L10n.f("Processing %lld of %lld", job.progress.completed, job.progress.total))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button(L10n.s("Cancel"), action: onCancel)
                        .keyboardShortcut(.cancelAction)
                }

                if let fraction = job.progress.transformProgress.fraction {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }

                if let current = job.progress.currentFilename {
                    Text(current)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let persistenceError {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(.red)
                        Text(persistenceError)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(DroppyUI.Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Text(L10n.s("Closing this window keeps the job running while Droppy stays open."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                }

                if differsFromSelection {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.amber)
                        Text(L10n.s("Active job keeps its approved settings. Changes in Settings apply to future runs."))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(DroppyUI.Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(DroppyUI.Space.l)
        }
    }
}

struct DropRecipeSummaryCard: View {
    let summary: DropRecipeSummary
    var compact: Bool = false
    var persistenceError: String? = nil
    var onRetryFailed: (() -> Void)? = nil
    var pendingPartCount = 0
    var isReviewingPart = false
    var onPreviewNextPart: (() -> Void)? = nil
    var remainingIsSaved = false
    var onSaveRemaining: (() -> Void)? = nil
    var isSavingRemaining = false
    var onReceipt: (() -> Void)? = nil
    var onOpenRecent: (() -> Void)? = nil
    let onReveal: () -> Void
    let onDone: () -> Void

    private var wasStopped: Bool { summary.notAttemptedCount > 0 || summary.unconfirmedCount > 0 }
    private var resultKind: DropRecipeResultKind { DropRecipeResultKind(summary: summary) }

    private var countsText: String {
        if wasStopped {
            return L10n.f("%lld saved · %lld failed · %lld skipped · %lld not run",
                          summary.succeededCount, summary.failedCount, summary.skippedCount, summary.notAttemptedCount)
        }
        if summary.cancelledCount > 0 {
            return L10n.f("%lld saved · %lld failed · %lld skipped · %lld cancelled",
                          summary.succeededCount, summary.failedCount, summary.skippedCount, summary.cancelledCount)
        }
        return L10n.f("%lld saved · %lld failed · %lld skipped",
                      summary.succeededCount, summary.failedCount, summary.skippedCount)
    }

    private var savedReports: [DropRecipeItemReport] {
        summary.reports.filter { if case .succeeded = $0.status { return true }; return false }
    }
    private var failedReports: [DropRecipeItemReport] {
        summary.reports.filter { if case .failed = $0.status { return true }; return false }
    }
    private var skippedReports: [DropRecipeItemReport] {
        summary.reports.filter { if case .skipped = $0.status { return true }; return false }
    }
    private var attentionReports: [DropRecipeItemReport] {
        summary.reports.filter {
            switch $0.status {
            case .cancelled, .inProgress, .notAttempted, .unconfirmed: return true
            case .succeeded, .skipped, .failed: return false
            }
        }
    }

    private var outcomeMetrics: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 92 : 108), spacing: 8)], spacing: 8) {
            if summary.succeededCount > 0 {
                outcomeMetric(title: L10n.s("Saved files"), count: summary.succeededCount,
                              systemImage: "checkmark.circle.fill", tint: DropRecipeWorkflowUI.accent)
            }
            if summary.failedCount > 0 {
                outcomeMetric(title: L10n.s("Failed files"), count: summary.failedCount,
                              systemImage: "xmark.circle.fill", tint: DropRecipeWorkflowUI.danger)
            }
            if summary.skippedCount > 0 {
                outcomeMetric(title: L10n.s("Skipped files"), count: summary.skippedCount,
                              systemImage: "minus.circle.fill", tint: DropRecipeWorkflowUI.warning)
            }
            if summary.notAttemptedCount > 0 {
                outcomeMetric(title: L10n.s("Not run"), count: summary.notAttemptedCount,
                              systemImage: "clock", tint: Color.secondary)
            }
            if summary.cancelledCount > 0 {
                outcomeMetric(title: L10n.s("Cancelled"), count: summary.cancelledCount,
                              systemImage: "stop.circle", tint: Color.secondary)
            }
            if summary.unconfirmedCount > 0 {
                outcomeMetric(title: L10n.s("Unconfirmed"), count: summary.unconfirmedCount,
                              systemImage: "questionmark.circle.fill", tint: DropRecipeWorkflowUI.warning)
            }
        }
    }

    private func outcomeMetric(title: String, count: Int, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(DroppyUI.captionFont(.semibold))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            Text(String(count))
                .font(DroppyUI.font(16, .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, DroppyUI.Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var nextActionExplanation: String? {
        if onPreviewNextPart != nil { return nil }
        if summary.failedCount > 0, onRetryFailed != nil {
            return L10n.s("Previewing retry includes only the failed files; nothing starts automatically.")
        }
        if summary.succeededCount > 0 {
            return L10n.s("Reveal opens only the saved output files in Finder.")
        }
        return nil
    }

    @ViewBuilder
    private var receiptButton: some View {
        if let onReceipt, DropRecipeReceiptRequest.summary(summary) != nil {
            Button(L10n.s("Receipt…"), action: onReceipt)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint(L10n.s("Opens the receipt for this batch."))
        }
    }

    @ViewBuilder
    private var retryFailedButton: some View {
        if summary.failedCount > 0, let onRetryFailed {
            Button(action: onRetryFailed) {
                Label(L10n.s("Preview Retry Failed"), systemImage: "arrow.clockwise.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(DropRecipeWorkflowUI.warning)
            .accessibilityHint(L10n.s("Stages only failed files for a new explicit preview."))
        }
    }

    @ViewBuilder
    private var revealButton: some View {
        if summary.succeededCount > 0 {
            if summary.failedCount > 0 {
                Button(action: onReveal) {
                    Label(L10n.s("Reveal in Finder"), systemImage: "folder.fill")
                }
                .buttonStyle(.bordered)
                .accessibilityHint(L10n.s("Opens only successfully saved output files in Finder."))
            } else {
                Button(action: onReveal) {
                    Label(L10n.s("Reveal in Finder"), systemImage: "folder.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(DropRecipeWorkflowUI.accent)
                .accessibilityHint(L10n.s("Opens only successfully saved output files in Finder."))
            }
        }
    }

    @ViewBuilder
    private var doneButton: some View {
        if onPreviewNextPart != nil {
            DropRecipeClearPartsButton(onClear: onDone)
                .disabled(isSavingRemaining)
        } else {
            Button(L10n.s("Done"), action: onDone)
        }
    }

    var body: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: resultKind == .success ? "checkmark.circle.fill" : (resultKind == .blocked ? "exclamationmark.triangle.fill" : "stop.circle.fill"))
                        .foregroundStyle(resultKind == .success ? DroppyUI.mint : (resultKind == .blocked ? .red : DroppyUI.amber))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pendingPartCount > 0 && resultKind == .success ? L10n.s("Part complete") : resultKind.title)
                            .font(DroppyUI.emphasisFont(.semibold))
                        Text(summary.recipeName)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                outcomeMetrics

                if summary.unconfirmedCount > 0 {
                    Text(L10n.f("%lld unconfirmed", summary.unconfirmedCount))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.amber)
                }

                if let persistenceError {
                    Text(persistenceError)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let onPreviewNextPart {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.f("Still staged this session: %lld. Nothing else runs without approval.", pendingPartCount))
                            .fixedSize(horizontal: false, vertical: true)
                        Button(L10n.s("Preview Next Part"), action: onPreviewNextPart)
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                            .disabled(isReviewingPart || isSavingRemaining)
                        if isReviewingPart {
                            ProgressView(L10n.s("Checking files and output names…"))
                                .controlSize(.small)
                        }
                        if remainingIsSaved {
                            Text(L10n.s("The remaining files are saved as a local draft."))
                                .foregroundStyle(Color.secondary)
                        } else if isSavingRemaining {
                            ProgressView(L10n.s("Updating saved draft…"))
                                .controlSize(.small)
                        } else if let onSaveRemaining {
                            Button(L10n.s("Save Remaining for Later"), action: onSaveRemaining)
                                .buttonStyle(.bordered)
                        }
                    }
                    .font(DroppyUI.bodyFont())
                }

                Divider().opacity(0.25)

                Group {
                    if compact && summary.reports.count > 5 {
                        ScrollView(.vertical) {
                            reportList
                        }
                        .frame(maxHeight: 160)
                    } else {
                        reportList
                    }
                }

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 7) {
                    if let nextActionExplanation {
                        Text(nextActionExplanation)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if compact {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                if let onOpenRecent {
                                    Button(L10n.s("Open in Recent"), action: onOpenRecent)
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .accessibilityHint(L10n.s("Open the finished batch in Recent"))
                                }
                                receiptButton
                                retryFailedButton
                            }
                            HStack(spacing: 8) {
                                revealButton
                                Spacer()
                                doneButton
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            if let onOpenRecent {
                                Button(L10n.s("Open in Recent"), action: onOpenRecent)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .accessibilityHint(L10n.s("Open the finished batch in Recent"))
                            }
                            receiptButton
                            retryFailedButton
                            revealButton
                            Spacer()
                            doneButton
                        }
                    }
                }
            }
            .padding(DroppyUI.Space.l)
        }
    }

    private var reportList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !failedReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Failed files"), count: failedReports.count,
                                             systemImage: "xmark.circle.fill", tint: DropRecipeWorkflowUI.danger,
                                             initiallyExpanded: true) {
                    DropRecipeReportList(reports: failedReports)
                }
            }
            if !savedReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Saved files"), count: savedReports.count,
                                             systemImage: "checkmark.circle.fill", tint: DropRecipeWorkflowUI.accent,
                                             initiallyExpanded: true) {
                    DropRecipeReportList(reports: savedReports)
                }
            }
            if !skippedReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Skipped files"), count: skippedReports.count,
                                             systemImage: "minus.circle.fill", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    DropRecipeReportList(reports: skippedReports)
                }
            }
            if !attentionReports.isEmpty {
                DropRecipeProgressiveSection(title: L10n.s("Needs review"), count: attentionReports.count,
                                             systemImage: "questionmark.circle.fill", tint: DropRecipeWorkflowUI.warning,
                                             initiallyExpanded: !compact) {
                    DropRecipeReportList(reports: attentionReports)
                }
            }
        }
    }
}

/// Focused, snapshot-only Find in Recent surface shared by the narrow runner
/// and Settings. Opening it explicitly may load the existing history cache once;
/// editing the query or outcome only filters the in-memory snapshot.
