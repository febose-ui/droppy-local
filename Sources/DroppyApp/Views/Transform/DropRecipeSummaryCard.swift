import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
