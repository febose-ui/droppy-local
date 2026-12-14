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
        LazyVStack(alignment: .leading, spacing: 5) {
            ForEach(reports) { report in
                row(report)
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func row(_ report: DropRecipeItemReport) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            switch report.status {
            case .succeeded(let url, let w, let h):
                let outputStatus = liveSnapshot?.outputStatuses[report.id]
                statusIcon(outputStatus == .missing || outputStatus == .replaced
                           ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                           tint: outputStatus == .missing || outputStatus == .replaced ? DroppyUI.amber : DroppyUI.mint)
                VStack(alignment: .leading, spacing: 2) {
                    nameText(url.lastPathComponent, tint: Color.primary)
                    Text(url.deletingLastPathComponent().lastPathComponent)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(url.deletingLastPathComponent().path)
                }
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
                statusIcon("xmark.circle.fill", tint: .red)
                VStack(alignment: .leading, spacing: 2) {
                    nameText(report.sourceName, tint: Color.primary)
                    Text(reason)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if sourceStatus == .missing {
                    TagPill(text: L10n.s("Source missing"), tint: DroppyUI.amber)
                } else if sourceStatus == .replaced {
                    TagPill(text: L10n.s("Source replaced"), tint: .red)
                }
            case .skipped(let reason):
                statusIcon("minus.circle.fill", tint: DroppyUI.amber)
                VStack(alignment: .leading, spacing: 2) {
                    nameText(report.sourceName, tint: Color.primary)
                    Text(reason)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.amber)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            case .cancelled:
                statusIcon("stop.circle", tint: Color.secondary)
                nameText(report.sourceName, tint: Color.secondary)
                Spacer(minLength: 4)
                Text(L10n.s("Cancelled"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
            case .notAttempted:
                let sourceStatus = liveSnapshot?.notAttemptedSourceStatuses[report.id]
                statusIcon("clock", tint: Color.secondary)
                nameText(report.sourceName, tint: Color.primary)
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
                statusIcon("questionmark.circle.fill", tint: DroppyUI.amber)
                nameText(report.sourceName, tint: Color.primary)
                Spacer(minLength: 4)
                TagPill(text: L10n.s("Unconfirmed"), tint: DroppyUI.amber)
            }
        }
    }

    private func statusIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11))
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    private func nameText(_ name: String, tint: Color) -> some View {
        Text(name)
            .font(DroppyUI.bodyFont(.medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(name)
    }
}
