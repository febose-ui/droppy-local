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
