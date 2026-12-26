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
            VStack(alignment: .leading, spacing: 0) {
                DropRecipeRecordHeader(title: title, tint: DroppyUI.amber,
                                       status: canReview ? L10n.s("Needs review") : nil,
                                       checkLabel: session.recordCheckLabel)

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 6) {
                    if let transfer, let recipe = transfer.recipe {
                        Text(L10n.f("Pending files: %lld · %@", transfer.sources.count, recipe.name))
                            .font(DroppyUI.bodyFont(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        if let path = recipe.destinationPath { DropRecipeFolderRow(path: path) }
                    }
                    Text(message)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if overlapsDraft {
                        Text(L10n.s("The same files are also still in the saved draft."))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider().opacity(0.25)

                HStack(spacing: 8) {
                    if canReview, let transfer {
                        Button(L10n.s("Review Interrupted Part")) { Task { await session.openTransfer(transfer) } }
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                            .controlSize(.small)
                            .disabled(!session.canOpenTransfer)
                    }
                    Button(L10n.s("Discard Part…")) { discard = inspection }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!session.canDiscardTransfer)
                    Spacer(minLength: 0)
                }
                .padding(12)
            }
        }
    }
}

/// The top row of the saved-draft and interrupted-part cards. While their
/// files are being checked, a spinner takes the status pill's place.
private struct DropRecipeRecordHeader: View {
    let title: String
    let tint: Color
    var status: String?
    var checkLabel: String?

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(DroppyUI.emphasisFont(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if let checkLabel {
                ProgressView()
                    .controlSize(.small)
                    .help(checkLabel)
                    .accessibilityLabel(checkLabel)
            } else if let status {
                TagPill(text: status, tint: tint)
            }
        }
        .padding(12)
    }
}

private struct DropRecipeFolderRow: View {
    let path: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(DroppyUI.captionFont(.semibold))
                .accessibilityHidden(true)
            Text(path)
                .font(DroppyUI.bodyFont())
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(Color.secondary)
        .help(path)
    }
}

struct DropRecipeSavedDraftCard: View {
    @ObservedObject var session: DropRecipeSession
    @State private var discard: DropRecipeHistoryStorage.DraftState?

    var body: some View {
        if session.stagedBatch?.origin.draft == nil, let state = session.draftState, state != .absent {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 0) {
                    // No pill on a readable draft: nothing about it has been
                    // checked until it is opened.
                    DropRecipeRecordHeader(title: L10n.s("Saved draft"),
                                           tint: state == .unreadable ? DroppyUI.amber : DroppyUI.mint,
                                           status: state == .unreadable ? L10n.s("Needs review") : nil,
                                           checkLabel: session.hasUnresolvedTransfer ? nil : session.recordCheckLabel)

                    Divider().opacity(0.25)

                    VStack(alignment: .leading, spacing: 6) {
                        if case .saved(let draft) = state, let recipe = draft.recipe {
                            Text(L10n.f("Pending files: %lld · %@", draft.sources.count, recipe.name))
                                .font(DroppyUI.bodyFont(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                            if let path = recipe.destinationPath { DropRecipeFolderRow(path: path) }
                            Text(L10n.s("Opening a draft checks the originals and destination. It does not run anything."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                    .accessibilityHidden(true)
                                Text(L10n.s(DropRecipeDraftError.unreadable.messageKey))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                    Divider().opacity(0.25)

                    HStack(spacing: 8) {
                        if case .saved(let draft) = state {
                            Button(L10n.s("Open Draft Preview")) { Task { await session.openDraft(draft) } }
                                .buttonStyle(.borderedProminent)
                                .tint(DroppyUI.mint)
                                .controlSize(.small)
                                .disabled(!session.canOpenDraft)
                        }
                        Button(L10n.s("Discard Draft…")) { discard = state }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!session.canDiscardDraft)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                }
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

    private var fraction: Double? {
        guard let raw = job.progress.transformProgress.fraction, raw.isFinite else { return nil }
        return min(max(raw, 0), 1)
    }

    var body: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .frame(width: 30, height: 30)
                        .background(DroppyUI.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.f("Running %@", job.recipe.name))
                            .font(DroppyUI.emphasisFont(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(job.recipe.name)
                        Text(L10n.f("Processing %lld of %lld", job.progress.completed, job.progress.total))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 6)
                    TagPill(text: L10n.s("Active job"), tint: DroppyUI.mint)
                    Button(L10n.s("Cancel"), action: onCancel)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(14)

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .accessibilityLabel(L10n.f("Processing %lld of %lld", job.progress.completed, job.progress.total))
                            .accessibilityValue(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "")
                        if let fraction {
                            Text("\(Int((fraction * 100).rounded()))%")
                                .font(DroppyUI.bodyFont(.semibold))
                                .foregroundStyle(Color.secondary)
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                    }

                    if let current = job.progress.currentFilename {
                        HStack(spacing: 6) {
                            Image(systemName: "doc")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.secondary)
                                .accessibilityHidden(true)
                            Text(current)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(current)
                        }
                    }

                    if let persistenceError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                                .accessibilityHidden(true)
                            Text(persistenceError)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityElement(children: .combine)
                    } else {
                        Text(L10n.s("Closing this window keeps the job running while Droppy stays open."))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if differsFromSelection {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                                .accessibilityHidden(true)
                            Text(L10n.s("Active job keeps its approved settings. Changes in Settings apply to future runs."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(14)
            }
        }
    }
}
