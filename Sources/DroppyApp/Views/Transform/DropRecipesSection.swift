import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Drop Recipes editor and runner embedded in Settings → Converter. Reuses
/// `SSection`, `SCard`, and the single app-owned `DropRecipeSession`.
struct DropRecipesSection: View {
    @ObservedObject var store: DropRecipeStore
    @ObservedObject var session: DropRecipeSession
    @State private var isDropTargeted = false
    @State private var isRenaming = false
    @State private var renameDraft = ""
    @State private var receiptRequest: DropRecipeReceiptRequest?
    @FocusState private var renameFieldFocused: Bool

    private static let edgePresets = [800, 1280, 1600, 2048]

    init(store: DropRecipeStore? = nil, session: DropRecipeSession? = nil, initialRenameDraft: String? = nil) {
        let resolvedSession = session ?? .shared
        self.store = store ?? .shared
        self.session = resolvedSession
        _isRenaming = State(initialValue: initialRenameDraft != nil)
        _renameDraft = State(initialValue: initialRenameDraft ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            savedRecipesSection
            if let recipe = session.selectedRecipe {
                editorSection(recipe)
            }
            if session.selectedRecipe != nil || session.stagedBatch != nil || session.phase != .idle {
                runSection
            }
        }
        .sheet(item: $receiptRequest) { request in
            DropRecipeReceiptPreviewView(historyStore: session.historyStore, request: request)
        }
    }

    // MARK: - Saved recipes selector & CRUD

    private var savedRecipesSection: some View {
        SSection(title: L10n.s("Drop Recipes")) {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 10) {
                    if let warning = store.loadWarning {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DroppyUI.amber)
                            Text(warning)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, DroppyUI.Space.l)
                        .padding(.top, DroppyUI.Space.m)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        if !store.recipes.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Picker(L10n.s("Recipe"), selection: Binding(
                                    get: { store.selectedID ?? store.recipes.first?.id },
                                    set: {
                                        isRenaming = false
                                        session.selectRecipe($0)
                                    }
                                )) {
                                    ForEach(store.recipes) { recipe in
                                        Text(recipe.name)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .tag(Optional(recipe.id))
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityLabel(L10n.s("Selected recipe"))
                                .help(session.selectedRecipe?.name ?? "")

                                if let recipe = session.selectedRecipe {
                                    Text(recipe.shortSummary)
                                        .font(DroppyUI.bodyFont())
                                        .monospacedDigit()
                                        .foregroundStyle(SettingsMetrics.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                        } else {
                            Text(L10n.s("No saved recipes yet"))
                                .font(DroppyUI.emphasisFont())
                                .foregroundStyle(SettingsMetrics.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 8) {
                            Button(L10n.s("New")) {
                                isRenaming = false
                                _ = session.createRecipe()
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()

                            if let recipe = session.selectedRecipe {
                                Button(L10n.s("Rename")) {
                                    renameDraft = recipe.name
                                    isRenaming = true
                                    renameFieldFocused = true
                                }
                                .buttonStyle(.bordered)
                                .fixedSize()
                            }

                            Spacer(minLength: 20)

                            if session.selectedRecipe != nil {
                                Button(L10n.s("Delete"), role: .destructive) {
                                    isRenaming = false
                                    session.deleteSelected()
                                }
                                .buttonStyle(.borderless)
                                .fixedSize()
                            }
                        }
                    }
                    .padding(.horizontal, DroppyUI.Space.l)
                    .padding(.vertical, DroppyUI.Space.m)

                    if isRenaming {
                        Divider().opacity(0.25)
                        HStack(spacing: 8) {
                            TextField(L10n.s("Recipe name"), text: $renameDraft)
                                .textFieldStyle(.roundedBorder)
                                .focused($renameFieldFocused)
                                .frame(minWidth: 140, maxWidth: .infinity)
                                .onSubmit { commitRename() }
                                .onAppear { renameFieldFocused = true }
                            Button(L10n.s("Save")) { commitRename() }
                                .buttonStyle(.borderedProminent)
                                .fixedSize()
                                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button(L10n.s("Cancel")) { isRenaming = false }
                                .buttonStyle(.bordered)
                                .keyboardShortcut(.cancelAction)
                                .fixedSize()
                        }
                        .padding(.horizontal, DroppyUI.Space.l)
                        .padding(.bottom, DroppyUI.Space.m)
                    }
                }
            }
        }
    }

    private func commitRename() {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        session.renameSelected(to: trimmed)
        isRenaming = false
    }

    // MARK: - Recipe editor

    private func editorSection(_ recipe: DropRecipe) -> some View {
        let issues = recipe.validationIssues()
        return SSection(title: L10n.s("Recipe settings")) {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 0) {
                    maxEdgeRow(recipe)
                    Divider().opacity(0.25)
                    formatRow(recipe)
                    if recipe.outputFormat == .jpeg || recipe.outputFormat == .heic {
                        Divider().opacity(0.25)
                        qualityRow(recipe)
                    }
                    Divider().opacity(0.25)
                    suffixRow(recipe)
                    Divider().opacity(0.25)
                    destinationRow(recipe)
                    if !issues.isEmpty {
                        Divider().opacity(0.25)
                        issuesList(issues)
                    }
                }
            }
        }
    }

    private func maxEdgeRow(_ recipe: DropRecipe) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Max edge"))
                    .font(DroppyUI.emphasisFont())
                Text(L10n.s("Scales larger images down without upscaling smaller ones."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(Self.edgePresets, id: \.self) { px in
                    Button(String(px)) {
                        session.updateSelected { $0.maxEdge = px }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(recipe.maxEdge == px ? DroppyUI.mint : nil)
                }
                Stepper(value: Binding(
                    get: { recipe.maxEdge },
                    set: { val in session.updateSelected { $0.maxEdge = val } }
                ), in: DropRecipe.maxEdgeRange, step: 64) {
                    Text(L10n.f("%lld px", recipe.maxEdge))
                        .monospacedDigit()
                        .frame(minWidth: 58, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.m)
    }

    private func formatRow(_ recipe: DropRecipe) -> some View {
        HStack {
            Text(L10n.s("Output format"))
                .font(DroppyUI.emphasisFont())
            Spacer()
            Picker(L10n.s("Output format"), selection: Binding(
                get: { recipe.outputFormat },
                set: { fmt in session.updateSelected { $0.outputFormat = fmt } }
            )) {
                ForEach(FileConverter.ImageFormat.allCases, id: \.self) { fmt in
                    Text(fmt.rawValue).tag(fmt)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 240)
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.m)
    }

    private func qualityRow(_ recipe: DropRecipe) -> some View {
        HStack {
            Text(L10n.s("Quality"))
                .font(DroppyUI.emphasisFont())
            Spacer()
            Slider(value: Binding(
                get: { recipe.quality },
                set: { q in session.updateSelected { $0.quality = (q * 20).rounded() / 20 } }
            ), in: DropRecipe.qualityRange)
            .frame(width: 150)
            .accessibilityLabel(L10n.s("Quality"))
            .accessibilityValue("\(Int((recipe.quality * 100).rounded()))%")
            Text("\(Int((recipe.quality * 100).rounded()))%")
                .font(DroppyUI.emphasisFont())
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.m)
    }

    private func suffixRow(_ recipe: DropRecipe) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Filename suffix"))
                    .font(DroppyUI.emphasisFont())
                Text(L10n.s("Appended before the extension; never overwrites existing files."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            TextField(L10n.s("Suffix, e.g. -web"), text: Binding(
                get: { recipe.suffix },
                set: { val in session.updateSelected { $0.suffix = val } }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 140)
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.m)
    }

    private func destinationRow(_ recipe: DropRecipe) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Destination folder"))
                    .font(DroppyUI.emphasisFont())
                Text(recipe.destinationURL?.path ?? L10n.s("Not selected"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button(L10n.s("Choose…")) { session.chooseDestination() }
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.m)
    }

    private func issuesList(_ issues: [DropRecipe.ValidationIssue]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(issues, id: \.self) { issue in
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.amber)
                    Text(issue.message)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.amber)
                }
            }
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.m)
    }

    // MARK: - Drop target, dry-run preview, progress, and summary

    private var runSection: some View {
        SSection(title: L10n.s("Run recipe")) {
            VStack(alignment: .leading, spacing: 12) {
                if let notice = session.actionNotice {
                    DropRecipeNoticeBanner(notice: notice) { session.dismissNotice() }
                }
                if !session.phase.isRunning { DropRecipeTransferCard(session: session) }
        if !session.phase.isRunning { DropRecipeSavedDraftCard(session: session) }
                switch session.phase {
                case .idle:
                    if let recipe = session.selectedRecipe, !session.hasPartPreview {
                        DropRecipeDropZone(
                            recipeName: recipe.name,
                            compact: false,
                            isTargeted: $isDropTargeted,
                            onDrop: { session.stageDrop($0) },
                            onChooseFiles: { session.chooseInputFiles() }
                        )
                    }
                    if let batch = session.stagedBatch {
                        DropRecipePreviewCard(batch: batch, session: session, compact: false)
                            .id(batch.id)
                    }
                case .running(let job):
                    DropRecipeRunningCard(
                        job: job,
                        differsFromSelection: session.activeJobDiffersFromSelection,
                        persistenceError: session.historyStore.runError,
                        onCancel: { session.cancelRun(id: job.id) }
                    )
                case .finished(let summary):
                    DropRecipeSummaryCard(
                        summary: summary,
                        compact: false,
                        persistenceError: session.historyStore.runError,
                        onRetryFailed: session.retryFinishedAction(for: summary),
                        pendingPartCount: session.pendingPartCount,
                        isReviewingPart: session.isReviewingPart,
                        onPreviewNextPart: session.pendingPartCount > 0 ? { session.previewNextPart(after: summary.id) } : nil,
                        remainingIsSaved: session.isPendingPartSaved,
                        onSaveRemaining: session.canSaveRemainingDraft ? { Task { await session.saveRemainingDraft(after: summary.id) } } : nil,
                        isSavingRemaining: session.isChangingDraft,
                        onReceipt: { receiptRequest = DropRecipeReceiptRequest.summary(summary) },
                        onOpenRecent: { _ = DropRecipesWindowController.shared.showRecentBatch(summary.id, activate: false) },
                        onReveal: { _ = session.revealSucceededOutputs(reviewing: summary.id) },
                        onDone: { session.clearBatch(reviewing: summary.id) }
                    )
                }
            }
        }
        .task { await session.ensureDraftLoaded() }
    }
}
