import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Shared per-file outcome list reused by `DropRecipeSummaryCard` and expanded
/// Recent Batches cards. Optional `liveSnapshot` adds live Missing / Replaced
/// badges without ever silently rebinding impostors.
struct DropRecipeReportList: View {
    let reports: [DropRecipeItemReport]
    var liveSnapshot: DropRecipeHistoryVerification.BatchLiveSnapshot? = nil

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(reports) { report in
                HStack(spacing: 8) {
                    switch report.status {
                    case .succeeded(let url, let w, let h):
                        let outputStatus = liveSnapshot?.outputStatuses[report.id]
                        Image(systemName: outputStatus == .missing || outputStatus == .replaced ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(outputStatus == .missing || outputStatus == .replaced ? DroppyUI.amber : DroppyUI.mint)
                        Text(url.lastPathComponent)
                            .font(DroppyUI.bodyFont(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if outputStatus == .missing {
                            TagPill(text: L10n.s("Missing"), tint: DroppyUI.amber)
                        } else if outputStatus == .replaced {
                            TagPill(text: L10n.s("Replaced"), tint: .red)
                        } else {
                            Text(L10n.f("%lld \u{00D7} %lld", w, h))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                                .monospacedDigit()
                        }
                    case .failed(let reason):
                        let sourceStatus = liveSnapshot?.failedSourceStatuses[report.id]
                        Image(systemName: "xmark.circle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(.red)
                        Text(report.sourceName)
                            .font(DroppyUI.bodyFont())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if sourceStatus == .missing {
                            TagPill(text: L10n.s("Source missing"), tint: DroppyUI.amber)
                        } else if sourceStatus == .replaced {
                            TagPill(text: L10n.s("Source replaced"), tint: .red)
                        } else {
                            Text(reason)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                    case .skipped(let reason):
                        Image(systemName: "minus.circle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.amber)
                        Text(report.sourceName)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(reason)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.amber)
                            .lineLimit(1)
                    case .cancelled:
                        Image(systemName: "stop.circle")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                        Text(report.sourceName)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(L10n.s("Cancelled"))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                    case .notAttempted:
                        let sourceStatus = liveSnapshot?.notAttemptedSourceStatuses[report.id]
                        Image(systemName: "clock")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                        Text(report.sourceName)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if sourceStatus == .missing {
                            TagPill(text: L10n.s("Source missing"), tint: DroppyUI.amber)
                        } else if sourceStatus == .replaced {
                            TagPill(text: L10n.s("Source replaced"), tint: .red)
                        } else {
                            Text(L10n.s("Not run"))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                        }
                    case .unconfirmed, .inProgress:
                        Image(systemName: "questionmark.circle.fill")
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.amber)
                        Text(report.sourceName)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        TagPill(text: L10n.s("Unconfirmed"), tint: DroppyUI.amber)
                    }
                }
            }
        }
    }
}
