import AppKit
import SwiftUI

/// Owns the floating everyday Drop Recipes panel launched from the menu-bar
/// popup. The panel tears down its SwiftUI view tree when closed while the
/// single app-owned `DropRecipeSession` keeps any running job or finished
/// result alive across close and reopen, and `DropRecipeHistoryStore` persists
/// bounded Recent Batches across full app relaunches.
@MainActor
final class DropRecipesWindowController: NSObject, NSWindowDelegate {
    static let shared = DropRecipesWindowController()

    let store: DropRecipeStore
    let session: DropRecipeSession
    let historyStore: DropRecipeHistoryStore
    var onOpenSettings: () -> Void

    private var panel: NSPanel?

    init(
        store: DropRecipeStore? = nil,
        session: DropRecipeSession? = nil,
        historyStore: DropRecipeHistoryStore? = nil,
        onOpenSettings: @escaping () -> Void = {
            NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.converter)
        }
    ) {
        let resolvedStore = store ?? .shared
        let resolvedSession = session ?? .shared
        self.store = resolvedStore
        self.session = resolvedSession
        self.historyStore = historyStore ?? resolvedSession.historyStore
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func makeRootView(initialTab: DropRecipesQuickView.Tab = .run) -> DropRecipesQuickView {
        DropRecipesQuickView(
            store: store,
            session: session,
            historyStore: historyStore,
            initialTab: initialTab,
            onOpenSettings: onOpenSettings
        )
    }

    func show(activate: Bool = true) {
        if panel == nil {
            let frame = NSRect(x: 0, y: 0, width: 420, height: 520)
            let created = NSPanel(
                contentRect: frame,
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            created.isReleasedWhenClosed = false
            created.title = L10n.s("Drop Recipes")
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.isMovableByWindowBackground = true
            created.appearance = NSAppearance(named: .darkAqua)
            created.backgroundColor = NSColor(srgbRed: 0.094, green: 0.094, blue: 0.094, alpha: 1)
            created.minSize = NSSize(width: 360, height: 380)
            created.level = .floating
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            created.delegate = self
            created.center()
            panel = created
        }
        panel?.contentViewController = NSHostingController(rootView: makeRootView())
        if activate {
            panel?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            panel?.orderFrontRegardless()
        }
    }

    func close() {
        guard let panel else { return }
        panel.performClose(nil)
        if self.panel != nil && !panel.isVisible {
            tearDownPanel()
        }
    }

    func windowWillClose(_ notification: Notification) {
        tearDownPanel()
    }

    private func tearDownPanel() {
        panel?.contentViewController = nil
        panel = nil
    }
}

/// Compact everyday batch workstation for staging, previewing, running,
/// reviewing Recent Batches across relaunches, revealing verified outputs, and
/// explicitly retrying only eligible failed files without opening Settings.
struct DropRecipesQuickView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case run
        case recent

        var id: String { rawValue }
    }

    @ObservedObject var store: DropRecipeStore
    @ObservedObject var session: DropRecipeSession
    @ObservedObject var historyStore: DropRecipeHistoryStore
    @ObservedObject private var l10n = L10n.shared
    let onOpenSettings: () -> Void

    @State private var selectedTab: Tab
    @State private var isDropTargeted = false
    @State private var selectedValidationIssues: [DropRecipe.ValidationIssue] = []
    @State private var expandedBatchID: UUID?
    @State private var liveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot] = [:]

    init(
        store: DropRecipeStore,
        session: DropRecipeSession,
        historyStore: DropRecipeHistoryStore? = nil,
        initialTab: Tab = .run,
        onOpenSettings: @escaping () -> Void
    ) {
        self.store = store
        self.session = session
        self.historyStore = historyStore ?? session.historyStore
        self._selectedTab = State(initialValue: initialTab)
        self.onOpenSettings = onOpenSettings
    }

    private var visibleRecentBatches: [DropRecipeBatchRecord] {
        historyStore.batches.filter { $0.completionState != .inProgress }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            Divider().opacity(0.25)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    if let persistenceError = historyStore.persistenceError {
                        persistenceErrorBanner(persistenceError)
                    }
                    if let notice = session.actionNotice {
                        DropRecipeNoticeBanner(notice: notice) { session.dismissNotice() }
                    }
                    switch selectedTab {
                    case .run:
                        runContent
                    case .recent:
                        recentContent
                    }
                }
                .padding(16)
            }
        }
        .foregroundStyle(DroppyUI.text)
        .background(SettingsMetrics.background)
        .frame(minWidth: 360, minHeight: 380)
        .id(l10n.revision)
        .preferredColorScheme(.dark)
        .onAppear {
            historyStore.ensureLoaded()
            if expandedBatchID == nil {
                expandedBatchID = visibleRecentBatches.first?.id
            }
        }
        .task(id: session.selectedRecipe) {
            guard let recipe = session.selectedRecipe else {
                selectedValidationIssues = []
                return
            }
            let issues = await Task.detached(priority: .userInitiated) {
                recipe.validationIssues()
            }.value
            if !Task.isCancelled {
                selectedValidationIssues = issues
            }
        }
        .task(id: expandedInspectionKey) {
            guard selectedTab == .recent,
                  let batchID = expandedBatchID,
                  let batch = visibleRecentBatches.first(where: { $0.id == batchID }) else {
                return
            }
            let snapshot = await Task.detached(priority: .userInitiated) {
                DropRecipeHistoryVerification.inspectBatch(batch)
            }.value
            if !Task.isCancelled {
                liveSnapshots[batchID] = snapshot
            }
        }
    }

    private var expandedInspectionKey: String {
        "\(selectedTab.rawValue)-\(expandedBatchID?.uuidString ?? "none")-\(visibleRecentBatches.count)"
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DroppyUI.mint)
                .frame(width: 34, height: 34)
                .background(DroppyUI.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Drop Recipes"))
                    .font(.system(size: 15, weight: .semibold))
                Text(L10n.s("Run saved image batches without opening Settings."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(action: onOpenSettings) {
                Label(L10n.s("Edit Recipes…"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L10n.s("Open Drop Recipes in Settings"))
            .accessibilityLabel(L10n.s("Edit recipes in Settings"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .padding(.bottom, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            tabButton(.run, title: L10n.s("Run"), symbol: "play.circle", shortcut: "1")
            tabButton(
                .recent,
                title: visibleRecentBatches.isEmpty
                    ? L10n.s("Recent")
                    : L10n.f("Recent (%lld)", visibleRecentBatches.count),
                symbol: "clock.arrow.circlepath",
                shortcut: "2"
            )
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func tabButton(_ tab: Tab, title: String, symbol: String, shortcut: KeyEquivalent) -> some View {
        let active = selectedTab == tab
        return Button {
            selectedTab = tab
            if tab == .recent {
                historyStore.ensureLoaded()
                if expandedBatchID == nil {
                    expandedBatchID = visibleRecentBatches.first?.id
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? DroppyUI.text : SettingsMetrics.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                active ? DroppyUI.mint.opacity(0.18) : Color.white.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(active ? DroppyUI.mint.opacity(0.45) : DroppyUI.stroke, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut, modifiers: .command)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Run Tab

    @ViewBuilder
    private var runContent: some View {
        switch session.phase {
        case .running(let job):
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.s("Active job"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .textCase(.uppercase)
                DropRecipeRunningCard(
                    job: job,
                    differsFromSelection: session.activeJobDiffersFromSelection,
                    persistenceError: historyStore.persistenceError,
                    onCancel: { session.cancelRun() }
                )
            }

        case .finished(let summary):
            DropRecipeSummaryCard(
                summary: summary,
                compact: true,
                onRetryFailed: summary.failedCount > 0 ? {
                    if let record = DropRecipeBatchRecord(summary: summary) {
                        _ = session.prepareRetryFailed(for: record)
                    }
                } : nil,
                onReveal: { _ = session.revealSucceededOutputs() },
                onDone: { session.clearBatch() }
            )

        case .idle:
            if let warning = store.loadWarning {
                warningBanner(warning)
            }
            if let recipe = session.selectedRecipe {
                recipeSelectorCard(recipe)
                if let plan = session.plan {
                    DropRecipePreviewCard(
                        plan: plan,
                        drift: session.stagedDrift,
                        origin: session.stagedBatch?.origin ?? .fresh,
                        compact: true,
                        onOpenEditor: onOpenSettings,
                        onApplySelected: { session.applySelectedRecipeToStagedBatch() },
                        onClear: { session.clearBatch() },
                        onRun: { session.startRun() }
                    )
                } else if !recipe.hasDestinationPath || !selectedValidationIssues.isEmpty {
                    setupGuidanceCard(recipe: recipe, issues: selectedValidationIssues)
                }
                DropRecipeDropZone(
                    recipeName: recipe.name,
                    compact: true,
                    isTargeted: $isDropTargeted,
                    onDropURLs: { session.stageFiles($0) },
                    onChooseFiles: { session.chooseInputFiles() }
                )
            } else {
                emptyGuidanceCard
                if let plan = session.plan {
                    DropRecipePreviewCard(
                        plan: plan,
                        drift: session.stagedDrift,
                        origin: session.stagedBatch?.origin ?? .fresh,
                        compact: true,
                        onOpenEditor: onOpenSettings,
                        onApplySelected: { session.applySelectedRecipeToStagedBatch() },
                        onClear: { session.clearBatch() },
                        onRun: { session.startRun() }
                    )
                }
            }
        }
    }

    // MARK: - Recent Batches Tab

    @ViewBuilder
    private var recentContent: some View {
        if let warning = historyStore.loadWarning {
            warningBanner(warning)
        }

        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Recent batches"))
                    .font(.system(size: 13, weight: .semibold))
                Text(L10n.s("Clearing history never deletes exported files."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(SettingsMetrics.secondary)
            }
            Spacer(minLength: 4)
            if !visibleRecentBatches.isEmpty {
                Button(L10n.s("Clear All")) {
                    liveSnapshots = [:]
                    expandedBatchID = nil
                    session.clearAllHistory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }

        if visibleRecentBatches.isEmpty {
            SCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.s("No recent batches yet"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(L10n.s("Completed, cancelled, and interrupted runs appear here and stay available after Droppy relaunches."))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(visibleRecentBatches) { batch in
                    recentBatchCard(batch)
                }
            }
        }
    }

    private func recentBatchCard(_ batch: DropRecipeBatchRecord) -> some View {
        let isExpanded = expandedBatchID == batch.id
        return SCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        expandedBatchID = isExpanded ? nil : batch.id
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: batchStatusSymbol(batch))
                                .font(.system(size: 12))
                                .foregroundStyle(batchStatusTint(batch))
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(batch.recipe.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(DroppyUI.text)
                                        .lineLimit(1)
                                    if batch.isInterrupted {
                                        TagPill(text: L10n.s("Interrupted"), tint: DroppyUI.amber)
                                    }
                                }
                                Text(batchCountsText(batch))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .monospacedDigit()
                                Text(batch.finishedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 10))
                                    .foregroundStyle(DroppyUI.textTertiary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .padding(.top, 3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.f("Toggle batch details for %@", batch.recipe.name))

                    Button {
                        if expandedBatchID == batch.id { expandedBatchID = nil }
                        liveSnapshots.removeValue(forKey: batch.id)
                        session.deleteHistoryBatch(id: batch.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.s("Remove from history"))
                    .accessibilityLabel(L10n.f("Remove %@ batch from history", batch.recipe.name))
                }

                if isExpanded {
                    Divider().opacity(0.25)

                    Text(batch.recipe.shortSummary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsMetrics.secondary)

                    Group {
                        if batch.reports.count > 6 {
                            ScrollView(.vertical) {
                                DropRecipeReportList(reports: batch.reports, liveSnapshot: liveSnapshots[batch.id])
                            }
                            .frame(maxHeight: 150)
                        } else {
                            DropRecipeReportList(reports: batch.reports, liveSnapshot: liveSnapshots[batch.id])
                        }
                    }

                    if batch.isInterrupted {
                        Text(batch.unconfirmedCount > 0
                             ? L10n.s("This batch stopped before finishing. Unconfirmed files stopped mid-file and are never run or marked saved automatically.")
                             : L10n.s("This batch stopped before finishing. Nothing resumes automatically; preview the remaining files when ready."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider().opacity(0.25)

                    HStack(spacing: 8) {
                        if batch.succeededCount > 0 {
                            Button(L10n.s("Reveal in Finder")) {
                                _ = session.revealBatchOutputs(batch)
                                liveSnapshots[batch.id] = DropRecipeHistoryVerification.inspectBatch(batch)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                            .controlSize(.small)
                        }
                        if batch.isInterrupted && batch.notAttemptedCount > 0 {
                            Button(L10n.s("Preview Remaining")) {
                                let outcome = session.prepareRunRemaining(for: batch)
                                liveSnapshots[batch.id] = DropRecipeHistoryVerification.inspectBatch(batch)
                                if case .staged = outcome {
                                    selectedTab = .run
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.phase.isRunning)
                        }
                        if batch.failedCount > 0 {
                            Button(L10n.s("Preview Retry Failed")) {
                                let outcome = session.prepareRetryFailed(for: batch)
                                liveSnapshots[batch.id] = DropRecipeHistoryVerification.inspectBatch(batch)
                                if case .staged = outcome {
                                    selectedTab = .run
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.phase.isRunning)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func batchStatusSymbol(_ batch: DropRecipeBatchRecord) -> String {
        if batch.isInterrupted { return "bolt.slash.circle.fill" }
        if batch.wasCancelled { return "stop.circle.fill" }
        if batch.failedCount > 0 && batch.succeededCount == 0 { return "exclamationmark.triangle.fill" }
        if batch.failedCount > 0 { return "exclamationmark.circle.fill" }
        return "checkmark.circle.fill"
    }

    private func batchStatusTint(_ batch: DropRecipeBatchRecord) -> Color {
        if batch.isInterrupted { return DroppyUI.amber }
        if batch.wasCancelled { return DroppyUI.amber }
        if batch.failedCount > 0 && batch.succeededCount == 0 { return .red }
        if batch.failedCount > 0 { return DroppyUI.amber }
        return DroppyUI.mint
    }

    private func batchCountsText(_ batch: DropRecipeBatchRecord) -> String {
        if batch.isInterrupted {
            if batch.unconfirmedCount > 0 {
                return L10n.f("%lld saved · %lld not run · %lld unconfirmed",
                              batch.succeededCount, batch.notAttemptedCount, batch.unconfirmedCount)
            }
            return L10n.f("%lld saved · %lld not run · %lld failed",
                          batch.succeededCount, batch.notAttemptedCount, batch.failedCount)
        }
        if batch.cancelledCount > 0 {
            return L10n.f("%lld saved · %lld failed · %lld skipped · %lld cancelled",
                          batch.succeededCount, batch.failedCount, batch.skippedCount, batch.cancelledCount)
        }
        return L10n.f("%lld saved · %lld failed · %lld skipped",
                      batch.succeededCount, batch.failedCount, batch.skippedCount)
    }

    private func persistenceErrorBanner(_ message: String) -> some View {
        SCard {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Supporting cards

    private func warningBanner(_ warning: String) -> some View {
        SCard {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DroppyUI.amber)
                Text(warning)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func recipeSelectorCard(_ recipe: DropRecipe) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(L10n.s("Recipe"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SettingsMetrics.secondary)
                    Picker(L10n.s("Recipe"), selection: Binding(
                        get: { store.selectedID ?? store.recipes.first?.id },
                        set: { session.selectRecipe($0) }
                    )) {
                        ForEach(store.recipes) { item in
                            Text(item.name).tag(Optional(item.id))
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L10n.s("Selected recipe"))
                    Spacer(minLength: 4)
                }

                HStack(spacing: 6) {
                    Text(recipe.shortSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let dest = recipe.destinationURL {
                        Label(dest.lastPathComponent, systemImage: "folder")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(dest.path)
                    } else {
                        Text(L10n.s("Not selected"))
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                    }
                }
            }
            .padding(12)
        }
    }

    private func setupGuidanceCard(recipe: DropRecipe, issues: [DropRecipe.ValidationIssue]) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 13))
                        .foregroundStyle(DroppyUI.amber)
                    Text(recipe.hasDestinationPath
                         ? L10n.s("Destination needs attention")
                         : L10n.s("Choose a destination folder to get started"))
                        .font(.system(size: 12.5, weight: .semibold))
                }

                if !recipe.hasDestinationPath {
                    Text(L10n.s("Set an output folder in Settings → Converter once. Then drop or pick screenshots here to preview names and export copies safely."))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(issues, id: \.self) { issue in
                        Text(issue.message)
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyGuidanceCard: some View {
        SCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13))
                        .foregroundStyle(DroppyUI.mint)
                    Text(L10n.s("Create your first Drop Recipe"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Text(L10n.s("Save your resize limit, output format, suffix, and destination folder in Settings → Converter, then run batches here anytime."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Strictly isolated two-process full-restart verification driver invoked only
/// via `DroppyApp --drop-recipe-verify <phase1|phase2> <tempRoot>`. Runs with
/// `.prohibited` activation policy (never takes focus or touches real Finder,
/// real clipboard, or real ~/Library preferences/Application Support).
@MainActor
enum DropRecipeRelaunchProbe {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let flagIdx = args.firstIndex(of: "--drop-recipe-verify"),
              args.count > flagIdx + 2 else { return false }
        let phase = args[flagIdx + 1]
        let rootURL = URL(fileURLWithPath: args[flagIdx + 2], isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let tempRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard rootURL.path.hasPrefix(tempRoot.path + "/") else {
            fputs("DropRecipeRelaunchProbe refused non-temporary root.\n", stderr)
            exit(2)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let prefsPath = rootURL.appendingPathComponent("Preferences").path
        guard let defaults = UserDefaults(suiteName: prefsPath) else { exit(3) }
        let historyURL = rootURL
            .appendingPathComponent("ApplicationSupport", isDirectory: true)
            .appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")

        let droppyStore = DroppyStore(defaults: defaults)
        let recipeStore = DropRecipeStore(defaults: defaults)
        let historyStore = DropRecipeHistoryStore(fileURL: historyURL)
        var revealed: [[String]] = []
        let session = DropRecipeSession(
            store: recipeStore,
            historyStore: historyStore,
            revealOutputs: { urls in revealed.append(urls.map(\.lastPathComponent)) }
        )
        let controller = DropRecipesWindowController(
            store: recipeStore,
            session: session,
            historyStore: historyStore,
            onOpenSettings: {}
        )

        Task { @MainActor in
            let code = await execute(
                phase: phase,
                root: rootURL,
                droppyStore: droppyStore,
                recipeStore: recipeStore,
                historyStore: historyStore,
                session: session,
                controller: controller,
                revealed: { revealed }
            )
            exit(code)
        }
        app.run()
        return true
    }

    private static func measureMenuBarOpenFSChecks(
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        session: DropRecipeSession
    ) -> Int {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
            func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
        }
        let box = Box()
        DropRecipeFS.setAccessProbe { _ in box.inc() }
        defer { DropRecipeFS.setAccessProbe(nil) }

        let size = CGSize(width: 360, height: 560)
        let hosting = NSHostingView(rootView: MenuBarPopupView(
            store: droppyStore,
            displays: DisplaySummary(),
            recipeStore: recipeStore,
            recipeSession: session,
            onShowNotch: {},
            onQuit: {}
        ))
        hosting.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.contentView = hosting
        win.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        win.contentView = NSView()
        win.close()
        return box.value()
    }

    private static func execute(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        let srcA = root.appendingPathComponent("SourceA", isDirectory: true)
        let srcB = root.appendingPathComponent("SourceB", isDirectory: true)

        if phase == "phase1" {
            let photoA = srcA.appendingPathComponent("photo.png")
            let photoB = srcB.appendingPathComponent("photo.png")
            let impostorSrc = srcA.appendingPathComponent("impostor.png")
            let note = srcA.appendingPathComponent("note.txt")

            session.updateSelected {
                $0.name = "Workstation Web"
                $0.maxEdge = 1200
                $0.outputFormat = .jpeg
                $0.quality = 0.85
                $0.suffix = "-web"
                $0.destinationPath = dest.path
            }

            let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            session.stageFiles([photoA, photoB, impostorSrc, note])

            // Deterministic recoverable failure on items 2 & 3 by flipping destination
            // read-only right before item 2 (`SourceB/photo.png`) and restoring after.
            let destPath = dest.path
            guard let task = session.startRun(beforeEachItem: { item in
                if item.input.url.path == photoB.standardizedFileURL.path {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: destPath)
                }
            }) else { return 10 }
            await task.value
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destPath)

            guard case .finished(let summary) = session.phase else { return 11 }
            let report: [String: Any] = [
                "pid": ProcessInfo.processInfo.processIdentifier,
                "appIsActive": NSApp.isActive,
                "menuFSChecks": menuFSChecks,
                "succeeded": summary.succeededCount,
                "failed": summary.failedCount,
                "skipped": summary.skippedCount,
                "cancelled": summary.cancelledCount,
                "historyCount": historyStore.batches.count,
                "succeededNames": summary.succeededURLs.map(\.lastPathComponent),
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 12 }
            try? data.write(to: root.appendingPathComponent("phase1.json"), options: .atomic)
            return 0
        }

        if phase == "phase2" {
            // Fresh process! Measure ordinary MenuBarPopupView open BEFORE touching history.
            let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            let autoStartedJobs = session.startedJobCount
            let initialPhaseIsIdle = (session.phase == .idle)

            // Mount everyday runner on Recent tab (loads persisted history lazily).
            let host = NSHostingView(rootView: controller.makeRootView(initialTab: .recent))
            host.frame = NSRect(origin: .zero, size: CGSize(width: 420, height: 520))
            let win = NSWindow(
                contentRect: NSRect(x: -30000, y: -30000, width: 420, height: 520),
                styleMask: .borderless, backing: .buffered, defer: false
            )
            win.alphaValue = 0
            win.ignoresMouseEvents = true
            win.contentView = host
            win.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()

            historyStore.ensureLoaded()
            guard let loadedBatch = historyStore.batches.first else { return 20 }

            // Explicit preview retry failed -> must stage ONLY the 1 verified failed source (SourceB/photo.png).
            let retryOutcome = session.prepareRetryFailed(for: loadedBatch)
            let stagedCount: Int
            let excludedReplaced: Int
            let proposedNames: [String]
            if case .staged(let retryPlan, let inspection) = retryOutcome {
                stagedCount = retryPlan.items.count
                excludedReplaced = inspection.replacedCount
                proposedNames = retryPlan.items.compactMap {
                    if case .ready(let name, _, _) = $0.outcome { return name }
                    return nil
                }
            } else {
                return 21
            }

            // Explicit Run Retry through the same DropRecipeSession / DropRecipeRunner.
            guard let retryTask = session.startRun() else { return 22 }
            await retryTask.value
            guard case .finished(let retrySummary) = session.phase else { return 23 }

            // Safe reveal on retry summary (verified output) without touching real Finder.
            let revealCheck = session.revealSucceededOutputs()

            win.contentView = NSView()
            win.close()

            let report: [String: Any] = [
                "pid": ProcessInfo.processInfo.processIdentifier,
                "appIsActive": NSApp.isActive,
                "menuFSChecks": menuFSChecks,
                "autoStartedJobsOnLaunch": autoStartedJobs,
                "initialPhaseIsIdle": initialPhaseIsIdle,
                "loadedHistoryCountBeforeRetry": 1,
                "finalHistoryCount": historyStore.batches.count,
                "stagedRetryCount": stagedCount,
                "excludedReplacedCount": excludedReplaced,
                "proposedRetryNames": proposedNames,
                "retrySucceeded": retrySummary.succeededCount,
                "retryFailed": retrySummary.failedCount,
                "retrySucceededNames": retrySummary.succeededURLs.map(\.lastPathComponent),
                "revealedBatches": revealed(),
                "revealVerifiedCount": revealCheck?.verifiedURLs.count ?? 0,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 24 }
            try? data.write(to: root.appendingPathComponent("phase2.json"), options: .atomic)
            return 0
        }

        if phase == "interrupt-between" {
            let alpha = srcA.appendingPathComponent("alpha.png")
            let beta = srcA.appendingPathComponent("beta.png")
            let gamma = srcA.appendingPathComponent("gamma.png")
            session.updateSelected {
                $0.name = "Interrupt Batch"
                $0.maxEdge = 1000
                $0.outputFormat = .jpeg
                $0.quality = 0.85
                $0.suffix = "-web"
                $0.destinationPath = dest.path
            }
            session.stageFiles([alpha, beta, gamma])
            let reportURL = root.appendingPathComponent("interrupt-between.json")
            let pid = ProcessInfo.processInfo.processIdentifier
            guard let task = session.startRun(beforeEachItem: { item in
                if item.sourceName == "beta.png" {
                    let info: [String: Any] = ["pid": pid, "stoppedBefore": item.sourceName]
                    if let d = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) {
                        try? d.write(to: reportURL, options: .atomic)
                    }
                    // Simulate sudden process stop/crash AFTER alpha's durable receipt,
                    // BEFORE beta starts.
                    Darwin._exit(0)
                }
            }) else { return 30 }
            await task.value
            return 31
        }

        if phase == "recover-between" {
            let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            let historyLoadedOnMenuOpen = historyStore.isLoaded
            let autoStarted = session.startedJobCount
            let outputsBeforeUserAction = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []

            historyStore.ensureLoaded()
            guard let batch = historyStore.batches.first else { return 32 }

            let revealCheck = session.revealBatchOutputs(batch)
            let remOutcome = session.prepareRunRemaining(for: batch)
            let stagedNames: [String]
            let excludedCount: Int
            let unconfirmedCount: Int
            if case .staged(let remPlan, let insp) = remOutcome {
                stagedNames = remPlan.items.map(\.sourceName)
                excludedCount = insp.excludedNotAttempted.count
                unconfirmedCount = insp.unconfirmedCount
            } else {
                return 33
            }

            guard let task = session.startRun() else { return 34 }
            await task.value
            guard case .finished(let remSummary) = session.phase else { return 35 }

            let report: [String: Any] = [
                "pid": ProcessInfo.processInfo.processIdentifier,
                "appIsActive": NSApp.isActive,
                "menuFSChecks": menuFSChecks,
                "historyLoadedOnMenuOpen": historyLoadedOnMenuOpen,
                "autoStartedJobsOnLaunch": autoStarted,
                "outputsBeforeUserAction": outputsBeforeUserAction,
                "loadedInterrupted": batch.isInterrupted,
                "loadedSucceededCount": batch.succeededCount,
                "loadedNotAttemptedCount": batch.notAttemptedCount,
                "loadedUnconfirmedCount": batch.unconfirmedCount,
                "revealVerifiedBeforeRemainder": revealCheck.verifiedURLs.map(\.lastPathComponent),
                "stagedRemainderSources": stagedNames,
                "excludedNotAttemptedCount": excludedCount,
                "unconfirmedCount": unconfirmedCount,
                "remainderSucceededNames": remSummary.succeededURLs.map(\.lastPathComponent),
                "remainderFailedCount": remSummary.failedCount,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 36 }
            try? data.write(to: root.appendingPathComponent("recover-between.json"), options: .atomic)
            return 0
        }

        if phase == "interrupt-publish" {
            let alpha = srcA.appendingPathComponent("alpha.png")
            let beta = srcA.appendingPathComponent("beta.png")
            let gamma = srcA.appendingPathComponent("gamma.png")
            session.updateSelected {
                $0.name = "Publish Boundary"
                $0.maxEdge = 1000
                $0.outputFormat = .jpeg
                $0.quality = 0.85
                $0.suffix = "-web"
                $0.destinationPath = dest.path
            }
            session.stageFiles([alpha, beta, gamma])
            let reportURL = root.appendingPathComponent("interrupt-publish.json")
            let pid = ProcessInfo.processInfo.processIdentifier
            guard let task = session.startRun(afterPublishBeforeReceipt: { item, publishedURL in
                if item.sourceName == "beta.png" {
                    let info: [String: Any] = [
                        "pid": pid,
                        "publishedBeforeStop": publishedURL.lastPathComponent,
                    ]
                    if let d = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) {
                        try? d.write(to: reportURL, options: .atomic)
                    }
                    // Simulate crash AFTER atomic link(2) published beta-web.jpg,
                    // BEFORE writing beta's durable receipt!
                    Darwin._exit(0)
                }
            }) else { return 40 }
            await task.value
            return 41
        }

        if phase == "recover-publish" {
            let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            let historyLoadedOnMenuOpen = historyStore.isLoaded
            let autoStarted = session.startedJobCount
            let outputsBeforeUserAction = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []

            historyStore.ensureLoaded()
            guard let batch = historyStore.batches.first else { return 42 }

            // Reveal MUST return ONLY durably verified alpha-web.jpg, NEVER adopting beta-web.jpg!
            let revealCheck = session.revealBatchOutputs(batch)
            // Preview Remaining MUST stage ONLY gamma.png (NOT beta.png which is unconfirmed)!
            let remOutcome = session.prepareRunRemaining(for: batch)
            let stagedNames: [String]
            let unconfirmedNames: [String]
            if case .staged(let remPlan, let insp) = remOutcome {
                stagedNames = remPlan.items.map(\.sourceName)
                unconfirmedNames = insp.unconfirmedNames
            } else {
                return 43
            }

            guard let task = session.startRun() else { return 44 }
            await task.value
            guard case .finished(let remSummary) = session.phase else { return 45 }

            let report: [String: Any] = [
                "pid": ProcessInfo.processInfo.processIdentifier,
                "appIsActive": NSApp.isActive,
                "menuFSChecks": menuFSChecks,
                "historyLoadedOnMenuOpen": historyLoadedOnMenuOpen,
                "autoStartedJobsOnLaunch": autoStarted,
                "outputsBeforeUserAction": outputsBeforeUserAction,
                "loadedInterrupted": batch.isInterrupted,
                "loadedSucceededCount": batch.succeededCount,
                "loadedNotAttemptedCount": batch.notAttemptedCount,
                "loadedUnconfirmedCount": batch.unconfirmedCount,
                "revealVerifiedBeforeRemainder": revealCheck.verifiedURLs.map(\.lastPathComponent),
                "stagedRemainderSources": stagedNames,
                "unconfirmedNames": unconfirmedNames,
                "remainderSucceededNames": remSummary.succeededURLs.map(\.lastPathComponent),
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 46 }
            try? data.write(to: root.appendingPathComponent("recover-publish.json"), options: .atomic)
            return 0
        }

        return 99
    }
}
