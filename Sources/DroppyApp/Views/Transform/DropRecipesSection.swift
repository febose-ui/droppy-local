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
                VStack(alignment: .leading, spacing: 0) {
                    if let warning = store.loadWarning {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DroppyUI.amber)
                            Text(warning)
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                    }

                    if store.recipes.isEmpty {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DroppyUI.mint)
                                .frame(width: 30, height: 30)
                                .background(DroppyUI.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.s("No saved recipes yet"))
                                    .font(DroppyUI.emphasisFont(.semibold))
                                Text(L10n.s("Save your resize limit, output format, suffix, and destination folder in Settings → Converter, then run batches here anytime."))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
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
                                    .help(recipe.shortSummary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                    }

                    Divider().opacity(0.25)

                    HStack(spacing: 8) {
                        Button(L10n.s("New")) {
                            isRenaming = false
                            _ = session.createRecipe()
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .help(L10n.s("New Recipe"))

                        if let recipe = session.selectedRecipe {
                            Button(L10n.s("Rename")) {
                                renameDraft = recipe.name
                                isRenaming = true
                                renameFieldFocused = true
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .help(L10n.s("Rename"))
                        }

                        Spacer(minLength: 20)

                        if session.selectedRecipe != nil {
                            Button(L10n.s("Delete"), role: .destructive) {
                                isRenaming = false
                                session.deleteSelected()
                            }
                            .buttonStyle(.borderless)
                            .fixedSize()
                            .help(L10n.s("Delete"))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if isRenaming {
                        Divider().opacity(0.25)
                        HStack(spacing: 8) {
                            TextField(L10n.s("Recipe name"), text: $renameDraft)
                                .textFieldStyle(.roundedBorder)
                                .frame(height: 24)
                                .focused($renameFieldFocused)
                                .frame(minWidth: 140, maxWidth: .infinity)
                                .onSubmit { commitRename() }
                                .onExitCommand { isRenaming = false }
                                .onAppear { renameFieldFocused = true }
                                .accessibilityLabel(L10n.s("Recipe name"))
                            Button(L10n.s("Save")) { commitRename() }
                                .buttonStyle(.borderedProminent)
                                .fixedSize()
                                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button(L10n.s("Cancel")) { isRenaming = false }
                                .buttonStyle(.bordered)
                                .keyboardShortcut(.cancelAction)
                                .fixedSize()
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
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
                    editorHeader(recipe: recipe, issues: issues)
                    Divider().opacity(0.25)
                    stepBlock(1, title: L10n.s("Size"),
                              subtitle: L10n.s("Scales larger images down without upscaling smaller ones.")) {
                        maxEdgeControls(recipe)
                    }
                    Divider().opacity(0.25)
                    stepBlock(2, title: L10n.s("Output format"), subtitle: nil) {
                        formatControls(recipe)
                    }
                    Divider().opacity(0.25)
                    stepBlock(3, title: L10n.s("Filename suffix"),
                              subtitle: L10n.s("Appended before the extension; never overwrites existing files.")) {
                        suffixControls(recipe)
                    }
                    Divider().opacity(0.25)
                    stepBlock(4, title: L10n.s("Destination folder"), subtitle: nil) {
                        destinationControls(recipe)
                    }
                    if !issues.isEmpty {
                        Divider().opacity(0.25)
                        issuesList(issues)
                    }
                }
            }
        }
    }

    private func editorHeader(recipe: DropRecipe, issues: [DropRecipe.ValidationIssue]) -> some View {
        HStack(alignment: .center, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(recipe.name)
                Text(recipe.shortSummary)
                    .font(DroppyUI.bodyFont())
                    .monospacedDigit()
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(recipe.shortSummary)
            }
            Spacer(minLength: 6)
            if session.phase.isRunning {
                TagPill(text: L10n.s("Active job"), tint: DroppyUI.mint)
            } else if issues.isEmpty {
                TagPill(text: L10n.s("Ready to save"), tint: DropRecipeWorkflowUI.accent)
            } else {
                TagPill(text: L10n.s("Needs a look"), tint: DroppyUI.amber)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func stepBlock<Content: View>(_ number: Int, title: String, subtitle: String?,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(number))
                .font(DroppyUI.bodyFont(.bold))
                .foregroundStyle(DropRecipeWorkflowUI.accent)
                .frame(width: 20, height: 20)
                .background(DropRecipeWorkflowUI.accent.opacity(0.13), in: Circle())
                .accessibilityLabel(L10n.f("Step %lld", number))
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DroppyUI.emphasisFont(.medium))
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func maxEdgeControls(_ recipe: DropRecipe) -> some View {
        HStack(spacing: 6) {
            ForEach(Self.edgePresets, id: \.self) { px in
                Button(String(px)) {
                    session.updateSelected { $0.maxEdge = px }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(recipe.maxEdge == px ? DroppyUI.mint : nil)
                .accessibilityLabel(L10n.f("%lld px", px))
            }
            Spacer(minLength: 6)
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

    private func formatControls(_ recipe: DropRecipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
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
                Spacer(minLength: 6)
            }
            if recipe.outputFormat == .jpeg || recipe.outputFormat == .heic {
                HStack(spacing: 8) {
                    Text(L10n.s("Quality"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                    Slider(value: Binding(
                        get: { recipe.quality },
                        set: { q in session.updateSelected { $0.quality = (q * 20).rounded() / 20 } }
                    ), in: DropRecipe.qualityRange) {
                        Text(L10n.s("Quality"))
                    }
                    .labelsHidden()
                    .accessibilityValue(L10n.f("%lld percent", Int((recipe.quality * 100).rounded())))
                    .frame(maxWidth: 180)
                    Text("\(Int((recipe.quality * 100).rounded()))%")
                        .font(DroppyUI.bodyFont())
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
    }

    private func suffixControls(_ recipe: DropRecipe) -> some View {
        HStack(spacing: 8) {
            TextField(L10n.s("Suffix, e.g. -web"), text: Binding(
                get: { recipe.suffix },
                set: { val in session.updateSelected { $0.suffix = val } }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 220, height: 24)
            Spacer(minLength: 6)
        }
    }

    private func destinationControls(_ recipe: DropRecipe) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(recipe.destinationURL?.lastPathComponent ?? L10n.s("Not selected"))
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let path = recipe.destinationURL?.deletingLastPathComponent().path, !path.isEmpty {
                    Text(path)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .help(recipe.destinationURL?.path ?? L10n.s("Choose a destination folder before running."))
            Spacer(minLength: 8)
            Button(L10n.s("Choose…")) { session.chooseDestination() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private func issuesList(_ issues: [DropRecipe.ValidationIssue]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)
                Text(L10n.s("Recipe configuration is not valid."))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.amber)
                Spacer(minLength: 4)
                TagPill(text: String(issues.count), tint: DroppyUI.amber)
            }
            ForEach(issues, id: \.self) { issue in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 4))
                        .foregroundStyle(DroppyUI.amber)
                        .padding(.top, 5)
                        .accessibilityHidden(true)
                    Text(issue.message)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.s("Recipe configuration is not valid."))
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
