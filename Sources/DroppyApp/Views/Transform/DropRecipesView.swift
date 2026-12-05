import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Observable workflow controller for Drop Recipes: owns the selected recipe's
/// staged files, live dry-run preview, single bounded run task, per-file
/// progress, cancellation, and final summary.
@MainActor
final class DropRecipeSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case running(DropRecipeRunProgress)
        case finished(DropRecipeSummary)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    let store: DropRecipeStore
    @Published private(set) var stagedInputs: [DropRecipeInput] = []
    @Published private(set) var plan: DropRecipePlan?
    @Published private(set) var phase: Phase = .idle

    var pickDestination: @MainActor (URL?) -> URL?
    var pickInputFiles: @MainActor () -> [URL]
    var revealOutputs: @MainActor ([URL]) -> Void

    private var activeTask: Task<Void, Never>?

    init(
        store: DropRecipeStore = .shared,
        pickDestination: @escaping @MainActor (URL?) -> URL? = DropRecipeSession.defaultPickDestination,
        pickInputFiles: @escaping @MainActor () -> [URL] = DropRecipeSession.defaultPickInputFiles,
        revealOutputs: @escaping @MainActor ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    ) {
        self.store = store
        self.pickDestination = pickDestination
        self.pickInputFiles = pickInputFiles
        self.revealOutputs = revealOutputs
    }

    deinit {
        activeTask?.cancel()
    }

    var selectedRecipe: DropRecipe? { store.selectedRecipe }

    func selectRecipe(_ id: UUID?) {
        guard !phase.isRunning else { return }
        store.select(id)
        if case .finished = phase { phase = .idle }
        refreshPlan()
    }

    @discardableResult
    func createRecipe() -> DropRecipe {
        let count = store.recipes.count + 1
        let name = count == 1 ? L10n.s("Web Screenshots") : L10n.f("Recipe %lld", count)
        let created = store.create(name: name)
        if case .finished = phase { phase = .idle }
        refreshPlan()
        return created
    }

    func updateSelected(_ mutate: (inout DropRecipe) -> Void) {
        guard var recipe = selectedRecipe, !phase.isRunning else { return }
        mutate(&recipe)
        store.update(recipe)
        refreshPlan()
    }

    func renameSelected(to newName: String) {
        guard let recipe = selectedRecipe, !phase.isRunning else { return }
        store.rename(id: recipe.id, to: newName)
        refreshPlan()
    }

    func deleteSelected() {
        guard let recipe = selectedRecipe, !phase.isRunning else { return }
        store.delete(id: recipe.id)
        if case .finished = phase { phase = .idle }
        refreshPlan()
    }

    func chooseDestination() {
        guard let recipe = selectedRecipe, !phase.isRunning else { return }
        guard let chosen = pickDestination(recipe.destinationURL) else { return }
        updateSelected { $0.destinationPath = chosen.standardizedFileURL.path }
    }

    func chooseInputFiles() {
        guard !phase.isRunning else { return }
        let urls = pickInputFiles()
        guard !urls.isEmpty else { return }
        stageFiles(urls)
    }

    func stageFiles(_ urls: [URL]) {
        guard !phase.isRunning else { return }
        stagedInputs = DropRecipeInput.stage(urls)
        phase = .idle
        refreshPlan()
    }

    func clearBatch() {
        guard !phase.isRunning else { return }
        stagedInputs = []
        plan = nil
        phase = .idle
    }

    func refreshPlan() {
        guard let recipe = selectedRecipe, !stagedInputs.isEmpty else {
            plan = nil
            return
        }
        plan = DropRecipePlanner.plan(recipe: recipe, inputs: stagedInputs)
    }

    @discardableResult
    func startRun(beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)? = nil) -> Task<Void, Never>? {
        guard !phase.isRunning else { return nil }
        refreshPlan()
        guard let currentPlan = plan, currentPlan.canRun else { return nil }
        phase = .running(DropRecipeRunProgress(completed: 0, total: currentPlan.items.count, currentFilename: nil))

        let task = Task { [weak self] in
            let summary = await DropRecipeRunner.execute(
                plan: currentPlan,
                progress: { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase.isRunning else { return }
                        self.phase = .running(update)
                    }
                },
                beforeEachItem: beforeEachItem
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeTask = nil
                self.phase = .finished(summary)
                self.stagedInputs = []
                self.plan = nil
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

/// Drop Recipes UI embedded in Settings → Converter. Reuses `SSection` and
/// `SCard` so it matches the native Settings window while keeping default
/// Basket drops and one-off Quick Convert untouched.
struct DropRecipesSection: View {
    @ObservedObject var store: DropRecipeStore
    @ObservedObject var session: DropRecipeSession
    @State private var isDropTargeted = false
    @State private var isRenaming = false
    @State private var renameDraft = ""
    @FocusState private var renameFieldFocused: Bool

    private static let edgePresets = [800, 1280, 1600, 2048]

    init(store: DropRecipeStore = .shared, session: DropRecipeSession) {
        self.store = store
        self.session = session
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            savedRecipesSection
            if let recipe = session.selectedRecipe {
                editorSection(recipe)
                runSection(recipe)
            }
        }
        .onChange(of: store.recipes) { _, _ in session.refreshPlan() }
        .onChange(of: store.selectedID) { _, _ in session.refreshPlan() }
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
                            .disabled(session.phase.isRunning)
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
                        .disabled(session.phase.isRunning)

                        if let recipe = session.selectedRecipe {
                            Button(L10n.s("Rename")) {
                                renameDraft = recipe.name
                                isRenaming = true
                                renameFieldFocused = true
                            }
                            .disabled(session.phase.isRunning)

                            Button(L10n.s("Delete"), role: .destructive) {
                                isRenaming = false
                                session.deleteSelected()
                            }
                            .disabled(session.phase.isRunning)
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
                    .disabled(session.phase.isRunning)
                }
                Stepper(value: Binding(
                    get: { recipe.maxEdge },
                    set: { val in session.updateSelected { $0.maxEdge = val } }
                ), in: DropRecipe.maxEdgeRange, step: 64) {
                    Text(L10n.f("%lld px", recipe.maxEdge))
                        .monospacedDigit()
                        .frame(minWidth: 58, alignment: .trailing)
                }
                .disabled(session.phase.isRunning)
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
            .disabled(session.phase.isRunning)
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
            .disabled(session.phase.isRunning)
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
            .disabled(session.phase.isRunning)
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
                .disabled(session.phase.isRunning)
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

    private func runSection(_ recipe: DropRecipe) -> some View {
        SSection(title: L10n.s("Run recipe")) {
            VStack(alignment: .leading, spacing: 12) {
                switch session.phase {
                case .idle:
                    dropTarget(recipe)
                    if let plan = session.plan {
                        previewCard(plan)
                    }
                case .running(let progress):
                    runningCard(progress)
                case .finished(let summary):
                    summaryCard(summary)
                }
            }
        }
    }

    private func dropTarget(_ recipe: DropRecipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? DroppyUI.mint : .white.opacity(0.22),
                    style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])
                )
                .frame(height: 110)
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 20))
                            .foregroundStyle(isDropTargeted ? DroppyUI.mint : .white)
                        Text(L10n.f("Drop PNG or JPEG files for %@", recipe.name))
                            .font(.system(size: 13, weight: .semibold))
                        Text(L10n.s("Preview filenames first. Originals are never modified."))
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                    .padding(.horizontal, 12)
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    providers.loadFileURLs { urls in
                        session.stageFiles(urls)
                    }
                }

            HStack {
                SLooseButton(title: L10n.s("Choose screenshots…")) {
                    session.chooseInputFiles()
                }
                Spacer()
            }
        }
    }

    private func previewCard(_ plan: DropRecipePlan) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.s("Dry-run preview"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(L10n.f("%lld ready · %lld renamed · %lld skipped",
                                plan.readyCount, plan.collisionCount, plan.unsupportedCount))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .monospacedDigit()
                }

                Divider().opacity(0.25)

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

                Divider().opacity(0.25)

                HStack {
                    Button(L10n.s("Clear")) { session.clearBatch() }
                    Spacer()
                    Button(L10n.s("Run Recipe")) { session.startRun() }
                        .buttonStyle(.borderedProminent)
                        .tint(DroppyUI.mint)
                        .disabled(!plan.canRun)
                }
            }
            .padding(14)
        }
    }

    private func runningCard(_ progress: DropRecipeRunProgress) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.f("Processing %lld of %lld", progress.completed, progress.total))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                    Spacer()
                    Button(L10n.s("Cancel")) { session.cancelRun() }
                }
                if let fraction = progress.transformProgress.fraction {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
                if let current = progress.currentFilename {
                    Text(current)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(14)
        }
    }

    private func summaryCard(_ summary: DropRecipeSummary) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: summary.wasCancelled ? "stop.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(summary.wasCancelled ? DroppyUI.amber : DroppyUI.mint)
                    Text(summary.wasCancelled ? L10n.s("Recipe cancelled") : L10n.s("Recipe complete"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(L10n.f("%lld saved · %lld failed · %lld skipped",
                                summary.succeededCount, summary.failedCount, summary.skippedCount))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .monospacedDigit()
                }

                Divider().opacity(0.25)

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
                                    .lineLimit(1)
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

                Divider().opacity(0.25)

                HStack {
                    if summary.succeededCount > 0 {
                        Button(L10n.s("Reveal in Finder")) {
                            session.revealSucceededOutputs()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DroppyUI.mint)
                    }
                    Spacer()
                    Button(L10n.s("Done")) { session.clearBatch() }
                }
            }
            .padding(14)
        }
    }
}
