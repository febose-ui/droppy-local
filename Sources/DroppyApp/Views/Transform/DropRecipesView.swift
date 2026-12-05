import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Single app-owned workflow controller for Drop Recipes shared across Settings
/// and the everyday menu-bar runner. Closing any view never cancels or
/// duplicates an active job, and Settings edits or recipe selection changes
/// never silently replace an already staged or in-flight batch.
@MainActor
final class DropRecipeSession: ObservableObject {
    static let shared = DropRecipeSession(store: .shared)

    struct StagedBatch: Equatable {
        /// Exact recipe snapshot the user staged and previewed files against.
        let approvedRecipe: DropRecipe
        let inputs: [DropRecipeInput]
        let plan: DropRecipePlan
    }

    enum StagedDrift: Equatable {
        case settingsEdited(updated: DropRecipe)
        case selectionChanged(selected: DropRecipe)
        case recipeDeleted(replacement: DropRecipe?)
    }

    struct ActiveJob: Equatable, Sendable {
        let id: UUID
        let recipe: DropRecipe
        let progress: DropRecipeRunProgress
    }

    enum Phase: Equatable {
        case idle
        case running(ActiveJob)
        case finished(DropRecipeSummary)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }

        var activeJob: ActiveJob? {
            if case .running(let job) = self { return job }
            return nil
        }

        var finishedSummary: DropRecipeSummary? {
            if case .finished(let summary) = self { return summary }
            return nil
        }
    }

    /// Pure in-memory summary read by `MenuBarPopupView` on open (zero disk I/O).
    enum MenuStatus: Equatable {
        case running(recipeName: String, completed: Int, total: Int)
        case finished(recipeName: String, succeeded: Int, failed: Int, cancelled: Bool)
        case staged(recipeName: String, count: Int)
        case idle(recipeCount: Int, selectedName: String?, needsDestination: Bool)
    }

    let store: DropRecipeStore
    @Published private(set) var stagedBatch: StagedBatch?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var startedJobCount: Int = 0

    var pickDestination: @MainActor (URL?) -> URL?
    var pickInputFiles: @MainActor () -> [URL]
    var revealOutputs: @MainActor ([URL]) -> Void

    private var activeTask: Task<Void, Never>?

    init(
        store: DropRecipeStore? = nil,
        pickDestination: @escaping @MainActor (URL?) -> URL? = DropRecipeSession.defaultPickDestination,
        pickInputFiles: @escaping @MainActor () -> [URL] = DropRecipeSession.defaultPickInputFiles,
        revealOutputs: @escaping @MainActor ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    ) {
        self.store = store ?? .shared
        self.pickDestination = pickDestination
        self.pickInputFiles = pickInputFiles
        self.revealOutputs = revealOutputs
    }

    deinit {
        activeTask?.cancel()
    }

    var selectedRecipe: DropRecipe? { store.selectedRecipe }
    var stagedInputs: [DropRecipeInput] { stagedBatch?.inputs ?? [] }
    var plan: DropRecipePlan? { stagedBatch?.plan }

    /// Detects whether the user edited settings, switched recipes, or deleted
    /// the recipe after staging a batch, without silently mutating the preview.
    var stagedDrift: StagedDrift? {
        guard let batch = stagedBatch else { return nil }
        let approved = batch.approvedRecipe
        guard let latest = store.recipes.first(where: { $0.id == approved.id }) else {
            return .recipeDeleted(replacement: store.selectedRecipe)
        }
        if let selected = store.selectedRecipe, selected.id != approved.id {
            return .selectionChanged(selected: selected)
        }
        if latest != approved {
            return .settingsEdited(updated: latest)
        }
        return nil
    }

    /// True when a running job's approved snapshot differs from the current
    /// editor selection or edited recipe settings.
    var activeJobDiffersFromSelection: Bool {
        guard case .running(let job) = phase else { return false }
        return store.selectedRecipe != job.recipe
    }

    /// Pure in-memory status for the menu-bar popup row (never touches disk).
    var menuStatus: MenuStatus {
        switch phase {
        case .running(let job):
            return .running(
                recipeName: job.recipe.name,
                completed: job.progress.completed,
                total: job.progress.total
            )
        case .finished(let summary):
            return .finished(
                recipeName: summary.recipeName,
                succeeded: summary.succeededCount,
                failed: summary.failedCount,
                cancelled: summary.wasCancelled
            )
        case .idle:
            if let batch = stagedBatch {
                return .staged(recipeName: batch.approvedRecipe.name, count: batch.inputs.count)
            }
            let selected = store.selectedRecipe
            return .idle(
                recipeCount: store.recipes.count,
                selectedName: selected?.name,
                needsDestination: selected.map { !$0.hasDestinationPath } ?? true
            )
        }
    }

    // MARK: - Recipe selection & Settings edits (never silently alter staged/running jobs)

    func selectRecipe(_ id: UUID?) {
        store.select(id)
    }

    @discardableResult
    func createRecipe() -> DropRecipe {
        let count = store.recipes.count + 1
        let name = count == 1 ? L10n.s("Web Screenshots") : L10n.f("Recipe %lld", count)
        return store.create(name: name)
    }

    func updateSelected(_ mutate: (inout DropRecipe) -> Void) {
        guard var recipe = selectedRecipe else { return }
        mutate(&recipe)
        store.update(recipe)
    }

    func renameSelected(to newName: String) {
        guard let recipe = selectedRecipe else { return }
        store.rename(id: recipe.id, to: newName)
    }

    func deleteSelected() {
        guard let recipe = selectedRecipe else { return }
        store.delete(id: recipe.id)
    }

    func chooseDestination() {
        guard let recipe = selectedRecipe else { return }
        guard let chosen = pickDestination(recipe.destinationURL) else { return }
        updateSelected { $0.destinationPath = chosen.standardizedFileURL.path }
    }

    // MARK: - Staging & execution

    func chooseInputFiles() {
        guard !phase.isRunning else { return }
        let urls = pickInputFiles()
        guard !urls.isEmpty else { return }
        stageFiles(urls)
    }

    func stageFiles(_ urls: [URL], for explicitRecipe: DropRecipe? = nil) {
        guard !phase.isRunning else { return }
        guard let recipe = explicitRecipe ?? selectedRecipe else { return }
        let inputs = DropRecipeInput.stage(urls)
        guard !inputs.isEmpty else { return }
        let planned = DropRecipePlanner.plan(recipe: recipe, inputs: inputs)
        phase = .idle
        stagedBatch = StagedBatch(approvedRecipe: recipe, inputs: inputs, plan: planned)
    }

    /// Explicit opt-in action to re-plan the staged inputs against the currently
    /// selected/updated recipe after Settings edits or recipe selection changes.
    func applySelectedRecipeToStagedBatch() {
        guard !phase.isRunning, let batch = stagedBatch, let target = selectedRecipe else { return }
        let planned = DropRecipePlanner.plan(recipe: target, inputs: batch.inputs)
        stagedBatch = StagedBatch(approvedRecipe: target, inputs: batch.inputs, plan: planned)
    }

    /// Re-checks disk collisions and destination state for the already approved
    /// staged recipe without switching recipes or applying unapproved edits.
    func refreshStagedPlan() {
        guard !phase.isRunning, let batch = stagedBatch else { return }
        let planned = DropRecipePlanner.plan(recipe: batch.approvedRecipe, inputs: batch.inputs)
        stagedBatch = StagedBatch(approvedRecipe: batch.approvedRecipe, inputs: batch.inputs, plan: planned)
    }

    func clearBatch() {
        guard !phase.isRunning else { return }
        stagedBatch = nil
        phase = .idle
    }

    @discardableResult
    func startRun(beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)? = nil) -> Task<Void, Never>? {
        guard !phase.isRunning, activeTask == nil else { return nil }
        guard let batch = stagedBatch, batch.plan.canRun else { return nil }

        // Lock execution strictly to the approved snapshot plan so subsequent
        // Settings edits or selection changes cannot alter or duplicate the job.
        let approvedPlan = batch.plan
        let jobID = UUID()
        startedJobCount += 1
        stagedBatch = nil
        phase = .running(ActiveJob(
            id: jobID,
            recipe: approvedPlan.recipe,
            progress: DropRecipeRunProgress(completed: 0, total: approvedPlan.items.count, currentFilename: nil)
        ))

        let task = Task { [weak self] in
            let summary = await DropRecipeRunner.execute(
                plan: approvedPlan,
                progress: { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, case .running(let current) = self.phase, current.id == jobID else { return }
                        self.phase = .running(ActiveJob(id: jobID, recipe: current.recipe, progress: update))
                    }
                },
                beforeEachItem: beforeEachItem
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeTask = nil
                self.phase = .finished(summary)
            }
        }
        activeTask = task
        return task
    }

    func cancelRun() {
        activeTask?.cancel()
    }

    func revealSucceededOutputs() {
        guard case .finished(let summary) = phase, !summary.succeededURLs.isEmpty else { return }
        revealOutputs(summary.succeededURLs)
    }

    // MARK: - Default native pickers

    static func defaultPickDestination(current: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.title = L10n.s("Choose Destination Folder")
        panel.prompt = L10n.s("Choose")
        if let current, FileManager.default.fileExists(atPath: current.path) {
            panel.directoryURL = current
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    static func defaultPickInputFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg]
        panel.title = L10n.s("Choose Screenshots")
        panel.prompt = L10n.s("Add to Recipe")
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }
}

// MARK: - Shared presentation components (reused by Settings and everyday runner)

struct DropRecipeDropZone: View {
    let recipeName: String
    var compact: Bool = false
    @Binding var isTargeted: Bool
    let onDropURLs: ([URL]) -> Void
    let onChooseFiles: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isTargeted ? DroppyUI.mint : .white.opacity(0.22),
                    style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])
                )
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isTargeted ? DroppyUI.mint.opacity(0.08) : Color.white.opacity(0.02))
                )
                .frame(height: compact ? 96 : 110)
                .overlay {
                    VStack(spacing: 5) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: compact ? 18 : 20))
                            .foregroundStyle(isTargeted ? DroppyUI.mint : .white)
                        Text(L10n.f("Drop PNG or JPEG files for %@", recipeName))
                            .font(.system(size: compact ? 12.5 : 13, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(L10n.s("Preview filenames first. Originals are never modified."))
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 12)
                }
                .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                    providers.loadFileURLs(onDropURLs)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L10n.f("Drop PNG or JPEG files for %@", recipeName))

            HStack {
                if compact {
                    Button(action: onChooseFiles) {
                        Label(L10n.s("Choose screenshots…"), systemImage: "photo.on.rectangle.angled")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                } else {
                    SLooseButton(title: L10n.s("Choose screenshots…"), action: onChooseFiles)
                }
                Spacer()
            }
        }
    }
}

struct DropRecipePreviewCard: View {
    let plan: DropRecipePlan
    let drift: DropRecipeSession.StagedDrift?
    var compact: Bool = false
    var onOpenEditor: (() -> Void)? = nil
    let onApplySelected: () -> Void
    let onClear: () -> Void
    let onRun: () -> Void

    var body: some View {
        SCard {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(L10n.s("Dry-run preview"))
                            .font(.system(size: 13, weight: .semibold))
                        Spacer(minLength: 4)
                        Text(L10n.f("%lld ready · %lld renamed · %lld skipped",
                                    plan.readyCount, plan.collisionCount, plan.unsupportedCount))
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    Text(L10n.f("%@ · %@", plan.recipe.name, plan.recipe.shortSummary))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if let dest = plan.recipe.destinationURL {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                            .foregroundStyle(SettingsMetrics.secondary)
                        Text(dest.path)
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if !plan.validationIssues.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.validationIssues, id: \.self) { issue in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DroppyUI.amber)
                                Text(issue.message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(DroppyUI.amber)
                            }
                        }
                        if let onOpenEditor {
                            Button(L10n.s("Edit in Settings…"), action: onOpenEditor)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let drift {
                    driftBanner(drift)
                }

                Divider().opacity(0.25)

                Group {
                    if compact && plan.items.count > 5 {
                        ScrollView(.vertical) {
                            itemList
                        }
                        .frame(maxHeight: 150)
                    } else {
                        itemList
                    }
                }

                Divider().opacity(0.25)

                HStack {
                    Button(L10n.s("Clear"), action: onClear)
                    Spacer()
                    Button(L10n.s("Run Recipe"), action: onRun)
                        .buttonStyle(.borderedProminent)
                        .tint(DroppyUI.mint)
                        .disabled(!plan.canRun)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func driftBanner(_ drift: DropRecipeSession.StagedDrift) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                Text(driftMessage(drift))
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let buttonTitle = driftActionTitle(drift) {
                Button(buttonTitle, action: onApplySelected)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func driftMessage(_ drift: DropRecipeSession.StagedDrift) -> String {
        switch drift {
        case .settingsEdited:
            return L10n.f("Settings for %@ changed after staging. This preview stays locked to the earlier settings.", plan.recipe.name)
        case .selectionChanged(let selected):
            return L10n.f("This preview is staged for %@. Selected recipe is now %@.", plan.recipe.name, selected.name)
        case .recipeDeleted:
            return L10n.f("%@ was removed from saved recipes. You can still run this preview or clear it.", plan.recipe.name)
        }
    }

    private func driftActionTitle(_ drift: DropRecipeSession.StagedDrift) -> String? {
        switch drift {
        case .settingsEdited:
            return L10n.s("Update Preview")
        case .selectionChanged(let selected):
            return L10n.f("Switch Preview to %@", selected.name)
        case .recipeDeleted(let replacement):
            return replacement.map { L10n.f("Switch Preview to %@", $0.name) }
        }
    }

    private var itemList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(plan.items) { item in
                HStack(spacing: 8) {
                    switch item.outcome {
                    case .ready(let proposed, _, let renamed):
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.mint)
                        Text(item.sourceName)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9))
                            .foregroundStyle(SettingsMetrics.secondary)
                        Text(proposed)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if renamed {
                            TagPill(text: L10n.s("Renamed"), tint: DroppyUI.amber)
                        }
                    case .unsupported(let reason):
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                        Text(item.sourceName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(reason)
                            .font(.system(size: 10.5))
                            .foregroundStyle(DroppyUI.amber)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

struct DropRecipeRunningCard: View {
    let job: DropRecipeSession.ActiveJob
    let differsFromSelection: Bool
    let onCancel: () -> Void

    var body: some View {
        SCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.f("Running %@", job.recipe.name))
                            .font(.system(size: 13, weight: .semibold))
                        Text(L10n.f("Processing %lld of %lld", job.progress.completed, job.progress.total))
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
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
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Text(L10n.s("Closing this window keeps the job running while Droppy stays open."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(SettingsMetrics.secondary)

                if differsFromSelection {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                        Text(L10n.s("Active job keeps its approved settings. Changes in Settings apply to future runs."))
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DroppyUI.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(14)
        }
    }
}

struct DropRecipeSummaryCard: View {
    let summary: DropRecipeSummary
    var compact: Bool = false
    let onReveal: () -> Void
    let onDone: () -> Void

    var body: some View {
        SCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: summary.wasCancelled ? "stop.circle.fill" : (summary.failedCount > 0 && summary.succeededCount == 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                        .foregroundStyle(summary.wasCancelled ? DroppyUI.amber : (summary.failedCount > 0 && summary.succeededCount == 0 ? .red : DroppyUI.mint))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.wasCancelled ? L10n.s("Recipe cancelled") : L10n.s("Recipe complete"))
                            .font(.system(size: 13, weight: .semibold))
                        Text(summary.recipeName)
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(L10n.f("%lld saved · %lld failed · %lld skipped",
                                summary.succeededCount, summary.failedCount, summary.skippedCount))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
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

                HStack {
                    if summary.succeededCount > 0 {
                        Button(L10n.s("Reveal in Finder"), action: onReveal)
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                    }
                    Spacer()
                    Button(L10n.s("Done"), action: onDone)
                }
            }
            .padding(14)
        }
    }

    private var reportList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(summary.reports) { report in
                HStack(spacing: 8) {
                    switch report.status {
                    case .succeeded(let url, let w, let h):
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.mint)
                        Text(url.lastPathComponent)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(L10n.f("%lld \u{00D7} %lld", w, h))
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .monospacedDigit()
                    case .failed(let reason):
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                        Text(report.sourceName)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(reason)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    case .skipped(let reason):
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                        Text(report.sourceName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(reason)
                            .font(.system(size: 10.5))
                            .foregroundStyle(DroppyUI.amber)
                            .lineLimit(1)
                    case .cancelled:
                        Image(systemName: "stop.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                        Text(report.sourceName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(L10n.s("Cancelled"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                }
            }
        }
    }
}

/// Drop Recipes editor and runner embedded in Settings → Converter. Reuses
/// `SSection`, `SCard`, and the single app-owned `DropRecipeSession`.
struct DropRecipesSection: View {
    @ObservedObject var store: DropRecipeStore
    @ObservedObject var session: DropRecipeSession
    @State private var isDropTargeted = false
    @State private var isRenaming = false
    @State private var renameDraft = ""
    @FocusState private var renameFieldFocused: Bool

    private static let edgePresets = [800, 1280, 1600, 2048]

    init(store: DropRecipeStore? = nil, session: DropRecipeSession? = nil) {
        self.store = store ?? .shared
        self.session = session ?? .shared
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
    }

    // MARK: - Saved recipes selector & CRUD

    private var savedRecipesSection: some View {
        SSection(title: L10n.s("Drop Recipes")) {
            SCard {
                VStack(alignment: .leading, spacing: 10) {
                    if let warning = store.loadWarning {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DroppyUI.amber)
                            Text(warning)
                                .font(.system(size: 11))
                                .foregroundStyle(DroppyUI.amber)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                    }

                    HStack(spacing: 8) {
                        if !store.recipes.isEmpty {
                            Picker(L10n.s("Recipe"), selection: Binding(
                                get: { store.selectedID ?? store.recipes.first?.id },
                                set: { session.selectRecipe($0) }
                            )) {
                                ForEach(store.recipes) { recipe in
                                    Text(recipe.name).tag(Optional(recipe.id))
                                }
                            }
                            .labelsHidden()
                            .accessibilityLabel(L10n.s("Selected recipe"))
                        } else {
                            Text(L10n.s("No saved recipes yet"))
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsMetrics.secondary)
                        }

                        Spacer(minLength: 4)

                        Button(L10n.s("New")) {
                            isRenaming = false
                            _ = session.createRecipe()
                        }

                        if let recipe = session.selectedRecipe {
                            Button(L10n.s("Rename")) {
                                renameDraft = recipe.name
                                isRenaming = true
                                renameFieldFocused = true
                            }

                            Button(L10n.s("Delete"), role: .destructive) {
                                isRenaming = false
                                session.deleteSelected()
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if isRenaming {
                        Divider().opacity(0.25)
                        HStack(spacing: 8) {
                            TextField(L10n.s("Recipe name"), text: $renameDraft)
                                .textFieldStyle(.roundedBorder)
                                .focused($renameFieldFocused)
                                .onSubmit { commitRename() }
                            Button(L10n.s("Save")) { commitRename() }
                                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button(L10n.s("Cancel")) { isRenaming = false }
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
            SCard {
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
                    .font(.system(size: 13))
                Text(L10n.s("Scales larger images down without upscaling smaller ones."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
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
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func formatRow(_ recipe: DropRecipe) -> some View {
        HStack {
            Text(L10n.s("Output format"))
                .font(.system(size: 13))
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
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func qualityRow(_ recipe: DropRecipe) -> some View {
        HStack {
            Text(L10n.s("Quality"))
                .font(.system(size: 13))
            Spacer()
            Slider(value: Binding(
                get: { recipe.quality },
                set: { q in session.updateSelected { $0.quality = (q * 20).rounded() / 20 } }
            ), in: DropRecipe.qualityRange)
            .frame(width: 150)
            Text("\(Int((recipe.quality * 100).rounded()))%")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(SettingsMetrics.secondary)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func suffixRow(_ recipe: DropRecipe) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Filename suffix"))
                    .font(.system(size: 13))
                Text(L10n.s("Appended before the extension; never overwrites existing files."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
            }
            Spacer()
            TextField(L10n.s("Suffix, e.g. -web"), text: Binding(
                get: { recipe.suffix },
                set: { val in session.updateSelected { $0.suffix = val } }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 140)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func destinationRow(_ recipe: DropRecipe) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Destination folder"))
                    .font(.system(size: 13))
                Text(recipe.destinationURL?.path ?? L10n.s("Not selected"))
                    .font(.system(size: 11))
                    .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : SettingsMetrics.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button(L10n.s("Choose…")) { session.chooseDestination() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func issuesList(_ issues: [DropRecipe.ValidationIssue]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(issues, id: \.self) { issue in
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DroppyUI.amber)
                    Text(issue.message)
                        .font(.system(size: 11))
                        .foregroundStyle(DroppyUI.amber)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Drop target, dry-run preview, progress, and summary

    private var runSection: some View {
        SSection(title: L10n.s("Run recipe")) {
            VStack(alignment: .leading, spacing: 12) {
                switch session.phase {
                case .idle:
                    if let recipe = session.selectedRecipe {
                        DropRecipeDropZone(
                            recipeName: recipe.name,
                            compact: false,
                            isTargeted: $isDropTargeted,
                            onDropURLs: { session.stageFiles($0) },
                            onChooseFiles: { session.chooseInputFiles() }
                        )
                    }
                    if let plan = session.plan {
                        DropRecipePreviewCard(
                            plan: plan,
                            drift: session.stagedDrift,
                            compact: false,
                            onApplySelected: { session.applySelectedRecipeToStagedBatch() },
                            onClear: { session.clearBatch() },
                            onRun: { session.startRun() }
                        )
                    }
                case .running(let job):
                    DropRecipeRunningCard(
                        job: job,
                        differsFromSelection: session.activeJobDiffersFromSelection,
                        onCancel: { session.cancelRun() }
                    )
                case .finished(let summary):
                    DropRecipeSummaryCard(
                        summary: summary,
                        compact: false,
                        onReveal: { session.revealSucceededOutputs() },
                        onDone: { session.clearBatch() }
                    )
                }
            }
        }
    }
}
