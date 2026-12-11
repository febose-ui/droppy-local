import AppKit
import CryptoKit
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
    private var requestedInitialTab: DropRecipesQuickView.Tab = .run
    private var requestedExpandedBatchID: UUID?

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

    func makeRootView(initialTab: DropRecipesQuickView.Tab = .run, initialExpandedBatchID: UUID? = nil) -> DropRecipesQuickView {
        DropRecipesQuickView(
            store: store,
            session: session,
            historyStore: historyStore,
            initialTab: initialTab,
            initialExpandedBatchID: initialExpandedBatchID,
            onOpenSettings: onOpenSettings,
            onClose: { [weak self] in self?.close() }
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
            created.titlebarSeparatorStyle = .none
            created.isMovableByWindowBackground = true
            created.appearance = NSAppearance(named: .darkAqua)
            created.backgroundColor = NSColor(srgbRed: 0.094, green: 0.094, blue: 0.094, alpha: 1)
            created.minSize = NSSize(width: 360, height: 380)
            created.level = .floating
            created.tabbingMode = .disallowed
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            created.delegate = self
            created.center()
            panel = created
        }
        let root = makeRootView(initialTab: requestedInitialTab, initialExpandedBatchID: requestedExpandedBatchID)
        requestedInitialTab = .run
        requestedExpandedBatchID = nil
        panel?.contentViewController = NSHostingController(rootView: root)
        if activate {
            panel?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            panel?.orderFrontRegardless()
        }
    }

    /// Opens the exact durable Recent batch when it is still represented in the
    /// bounded archive; returns false rather than opening a misleading fallback.
    @discardableResult
    func showRecentBatch(_ id: UUID, activate: Bool = true) -> Task<Bool, Never> {
        Task { @MainActor in
            await historyStore.ensureLoaded()
            guard historyStore.batches.contains(where: { $0.id == id }) else { return false }
            requestedInitialTab = .recent
            requestedExpandedBatchID = id
            show(activate: activate)
            return true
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
    let onClose: (() -> Void)?
    let initialSearchOpen: Bool
    let initialSearchQuery: String
    let initialSelectedOutputs: [DropRecipeRecentOutputSelection]
    let initialBasketFeedback: BasketVerifiedOutputAdditionReport?
    let initialExpandedBatchID: UUID?

    @State private var selectedTab: Tab
    @State private var isDropTargeted = false
    @State private var selectedValidationIssues: [DropRecipe.ValidationIssue] = []
    @State private var expandedBatchID: UUID?
    @State private var liveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot] = [:]
    @State private var receiptRequest: DropRecipeReceiptRequest?
    /// A Recent card's "View job results" asks the Find in Recent surface to
    /// open scoped to that batch's proven job; the surface consumes the id.
    @State private var jobScopeRequest: UUID?
    /// A Recent card's Basket review request carries only the exact batch id;
    /// the search surface reconstructs durable row tokens from the archive.
    @State private var basketReviewRequest: UUID?

    init(
        store: DropRecipeStore,
        session: DropRecipeSession,
        historyStore: DropRecipeHistoryStore? = nil,
        initialTab: Tab = .run,
        initialSearchOpen: Bool = false,
        initialSearchQuery: String = "",
        initialSelectedOutputs: [DropRecipeRecentOutputSelection] = [],
        initialBasketFeedback: BasketVerifiedOutputAdditionReport? = nil,
        initialExpandedBatchID: UUID? = nil,
        initialBasketReviewRequest: UUID? = nil,
        onOpenSettings: @escaping () -> Void,
        onClose: (() -> Void)? = nil
    ) {
        self.store = store
        self.session = session
        self.historyStore = historyStore ?? session.historyStore
        self._selectedTab = State(initialValue: initialTab)
        self.initialSearchOpen = initialSearchOpen
        self.initialSearchQuery = initialSearchQuery
        self.initialSelectedOutputs = initialSelectedOutputs
        self.initialBasketFeedback = initialBasketFeedback
        self.initialExpandedBatchID = initialExpandedBatchID
        self._expandedBatchID = State(initialValue: initialExpandedBatchID)
        self._basketReviewRequest = State(initialValue: initialBasketReviewRequest)
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
    }

    private var visibleRecentBatches: [DropRecipeBatchRecord] {
        historyStore.batches
    }

    private var recoveryActionsReady: Bool {
        session.draftState != nil && session.transferInspection != nil
            && !session.hasUnresolvedTransfer && session.draftState != .unreadable
    }

    private var displayPreferences = DroppyDisplayPreferences()

    var body: some View {
        let _ = displayPreferences.apply()
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            Divider().opacity(0.25)
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        Color.clear.frame(height: 0).id("recentTop")
                        if let persistenceError = selectedTab == .recent
                            ? historyStore.editError ?? historyStore.runError : historyStore.runError {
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
                .onChange(of: jobScopeRequest) { _, request in
                    guard request != nil else { return }
                    scrollProxy.scrollTo("recentTop", anchor: .top)
                }
                .onChange(of: basketReviewRequest) { _, request in
                    guard request != nil else { return }
                    scrollProxy.scrollTo("recentTop", anchor: .top)
                }
            }
            Divider().opacity(0.25)
            footerBar
        }
        .foregroundStyle(Color.primary)
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 360, minHeight: 380)
        .id(l10n.revision)
        .task(id: selectedTab) {
            if selectedTab == .run {
                await session.ensureDraftLoaded()
                return
            }
            async let draftLoad: Void = session.ensureDraftLoaded()
            async let historyLoad: Void = historyStore.ensureLoaded()
            _ = await (draftLoad, historyLoad)
            if !Task.isCancelled, expandedBatchID == nil {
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
        .sheet(item: $receiptRequest) { request in
            DropRecipeReceiptPreviewView(historyStore: historyStore, request: request)
        }
        .alert(L10n.s("Remove this history entry?"), isPresented: Binding(
            get: { session.pendingHistoryRemoval != nil },
            set: { if !$0 { session.cancelHistoryRemoval() } }
        )) {
            Button(L10n.s("Remove this entry"), role: .destructive) {
                let removedID = session.pendingHistoryRemoval?.batchID
                Task {
                    if await session.confirmHistoryRemoval(), let removedID {
                        if expandedBatchID == removedID { expandedBatchID = nil }
                        liveSnapshots.removeValue(forKey: removedID)
                    }
                }
            }
            Button(L10n.s("Cancel"), role: .cancel) {}
        } message: {
            if let pending = session.pendingHistoryRemoval {
                Text(DropRecipeSession.historyRemovalMessage(for: pending))
                    .fixedSize(horizontal: false, vertical: true)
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
                    .font(DroppyUI.titleFont(.semibold))
                Text(L10n.s("Run saved image batches without opening Settings."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(action: onOpenSettings) {
                Label(L10n.s("Edit Recipes…"), systemImage: "slider.horizontal.3")
                    .font(DroppyUI.bodyFont(.medium))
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
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func tabButton(_ tab: Tab, title: String, symbol: String, shortcut: KeyEquivalent) -> some View {
        let active = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                active ? DropRecipeWorkflowUI.accent.opacity(0.18) : DropRecipeWorkflowUI.quietFill,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(active ? DropRecipeWorkflowUI.accent.opacity(0.45) : DropRecipeWorkflowUI.cardStroke, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut, modifiers: .command)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Footer status

    private var footerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(footerStatus.tint)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(footerStatus.text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(footerStatus.text)
                .accessibilityLabel(footerStatus.text)
            Spacer(minLength: 6)
            if let onClose {
                Button(L10n.s("Close"), action: onClose)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(L10n.s("Close"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var footerStatus: (text: String, tint: Color) {
        switch session.menuStatus {
        case .running(let name, let completed, let total):
            return (L10n.f("Running %@", name) + " · " + L10n.f("Processing %lld of %lld", completed, total),
                    DroppyUI.mint)
        case .finished(let name, _, let failed, let cancelled):
            let state = failed > 0 ? L10n.s("Needs review") : (cancelled ? L10n.s("Cancelled") : L10n.s("Done"))
            return (L10n.f("Drop Recipes: %@", name) + " · " + state, failed > 0 || cancelled ? DroppyUI.amber : DroppyUI.mint)
        case .stopped(let name, let notAttempted):
            return (L10n.f("Drop Recipes: %@", name) + " · " + L10n.f("%lld not run", notAttempted), DroppyUI.amber)
        case .staged(let name, let count):
            return (L10n.f("Drop Recipes: %@", name) + " · " + L10n.f("%lld ready to save", count), DropRecipeWorkflowUI.accent)
        case .idle(_, let selectedName, let needsDestination):
            let name = selectedName ?? L10n.s("No recipe is selected.")
            let detail = needsDestination ? L10n.s("Choose a destination folder") : L10n.s("Ready to save")
            return (name + " · " + detail, needsDestination ? DroppyUI.amber : Color.secondary)
        }
    }

    // MARK: - Run Tab

    @ViewBuilder
    private var runContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !session.phase.isRunning {
                DropRecipeTransferCard(session: session)
                DropRecipeSavedDraftCard(session: session)
            }
            sectionHeader(L10n.s("Run recipe"), tag: runTag.text, tint: runTag.tint)
            switch session.phase {
            case .running(let job):
                DropRecipeRunningCard(
                    job: job,
                    differsFromSelection: session.activeJobDiffersFromSelection,
                    persistenceError: historyStore.runError,
                    onCancel: { session.cancelRun(id: job.id) }
                )

            case .finished(let summary):
                DropRecipeSummaryCard(
                    summary: summary,
                    compact: true,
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

            case .idle:
                if let warning = store.loadWarning {
                    warningBanner(warning)
                }
                if !session.hasPartPreview {
                    if let recipe = session.selectedRecipe {
                        recipeSelectorCard(recipe)
                    } else {
                        emptyGuidanceCard
                    }
                }
                if let batch = session.stagedBatch {
                    DropRecipePreviewCard(batch: batch, session: session, compact: true, onOpenEditor: onOpenSettings)
                        .id(batch.id)
                } else if let recipe = session.selectedRecipe, !recipe.hasDestinationPath || !selectedValidationIssues.isEmpty {
                    setupGuidanceCard(recipe: recipe, issues: selectedValidationIssues)
                }
                if let recipe = session.selectedRecipe, !session.hasPartPreview {
                    DropRecipeDropZone(
                        recipeName: recipe.name,
                        compact: true,
                        isTargeted: $isDropTargeted,
                        onDrop: { session.stageDrop($0) },
                        onChooseFiles: { session.chooseInputFiles() }
                    )
                }
            }
        }
    }

    private var runTag: (text: String, tint: Color) {
        switch session.phase {
        case .running:
            return (L10n.s("Active job"), DroppyUI.mint)
        case .finished(let summary):
            if summary.failedCount > 0 { return (L10n.s("Needs review"), DroppyUI.amber) }
            if summary.wasCancelled { return (L10n.s("Cancelled"), DroppyUI.amber) }
            return (L10n.s("Done"), DroppyUI.mint)
        case .idle:
            if session.stagedBatch != nil { return (L10n.s("Ready to save"), DropRecipeWorkflowUI.accent) }
            if session.selectedRecipe == nil { return (L10n.s("Choose recipe"), Color.secondary) }
            return (L10n.s("Idle"), Color.secondary)
        }
    }

    private func sectionHeader(_ title: String, tag: String? = nil, tint: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(Color.primary)
            Spacer(minLength: 6)
            if let tag {
                TagPill(text: tag, tint: tint)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Recent Batches Tab

    @ViewBuilder
    private var recentContent: some View {
        if let warning = historyStore.loadWarning {
            warningBanner(warning)
        }

        DropRecipeRecentSearchView(session: session, historyStore: historyStore, compact: true,
                                   initiallyOpen: initialSearchOpen, initialQuery: initialSearchQuery,
                                   initialSelectedOutputs: initialSelectedOutputs,
                                   initialBasketFeedback: initialBasketFeedback,
                                   jobScopeRequest: $jobScopeRequest,
                                   basketReviewRequest: $basketReviewRequest) {
            selectedTab = .run
        }

        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(L10n.s("Recent batches"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(Color.primary)
                    if !visibleRecentBatches.isEmpty {
                        TagPill(text: String(visibleRecentBatches.count), tint: DropRecipeWorkflowUI.accent)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Text(L10n.s("Clearing history never deletes exported files."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if session.phase.isRunning {
                    Text(L10n.s("Clearing Recent keeps recovery for the active batch."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if !visibleRecentBatches.isEmpty || historyStore.loadWarning != nil {
                Button(L10n.s("Clear All")) {
                    Task {
                        await session.clearAllHistory()
                        if historyStore.batches.isEmpty {
                            liveSnapshots = [:]
                            expandedBatchID = nil
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(historyStore.isEditing)
                .help(L10n.s("Clearing history never deletes exported files."))
            }
        }

        if !historyStore.isLoaded {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L10n.s("Loading recent batches…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if historyStore.isEditing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L10n.s("Updating recent batches…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
            }
            .accessibilityElement(children: .combine)
        }

        if historyStore.isLoaded && visibleRecentBatches.isEmpty && historyStore.loadWarning == nil {
            DropRecipeWorkflowCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DroppyUI.mint)
                            .frame(width: 28, height: 28)
                            .background(DroppyUI.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        Text(L10n.s("No recent batches yet"))
                            .font(DroppyUI.emphasisFont(.semibold))
                    }
                    Text(L10n.s("Completed, cancelled, and interrupted runs appear here and stay available after Droppy relaunches."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.s("Run")) { selectedTab = .run }
                        .buttonStyle(.borderedProminent)
                        .tint(DroppyUI.mint)
                        .controlSize(.small)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if !visibleRecentBatches.isEmpty {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(visibleRecentBatches) { batch in
                    recentBatchCard(batch)
                }
            }
        }
    }

    private func recentBatchCard(_ batch: DropRecipeBatchRecord) -> some View {
        let isExpanded = expandedBatchID == batch.id
        let jobMembers = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches)
        return DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        expandedBatchID = isExpanded ? nil : batch.id
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: batchStatusSymbol(batch))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(batchStatusTint(batch))
                                .frame(width: 28, height: 28)
                                .background(batchStatusTint(batch).opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(batch.recipe.name)
                                        .font(DroppyUI.emphasisFont(.semibold))
                                        .foregroundStyle(Color.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(batch.recipe.name)
                                    TagPill(text: batchStatusLabel(batch), tint: batchStatusTint(batch))
                                    if let part = batchPartLabel(batch) {
                                        TagPill(text: part, tint: DropRecipeWorkflowUI.accent)
                                    }
                                }
                                Text(batchCountsText(batch))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(Color.secondary)
                                    .monospacedDigit()
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(batch.finishedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(Color.secondary)
                                Text(batch.recipe.shortSummary)
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(batch.recipe.shortSummary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.secondary)
                                .padding(.top, 3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.f("Toggle batch details for %@", batch.recipe.name))
                    .accessibilityValue(batch.isInterrupted
                        ? L10n.f("%@ · %@", L10n.s("Interrupted"), batchCountsText(batch))
                        : batchCountsText(batch))

                    Button {
                        Task {
                            if await session.requestHistoryRemoval(for: batch) {
                                if expandedBatchID == batch.id { expandedBatchID = nil }
                                liveSnapshots.removeValue(forKey: batch.id)
                            }
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.s("Remove from history"))
                    .accessibilityLabel(L10n.f("Remove %@ batch from history", batch.recipe.name))
                    .disabled(historyStore.isEditing)
                }
                .padding(12)

                VStack(alignment: .leading, spacing: 4) {
                    if batch.unknownReportCount > 0 || batch.mayBeLegacyTruncated {
                        Text(batch.unknownReportCount > 0
                             ? L10n.f("Only %lld of %lld files are recorded. Unrecorded files are not available for recovery.",
                                      batch.reports.count, batch.inputCount ?? batch.reports.count)
                             : L10n.f("This older record may be incomplete. History previously kept at most %lld files.",
                                      DropRecipeHistoryStore.maxReportsPerBatch))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if batch.summarizedSkipCount > 0 {
                        Text(L10n.f("Individual reports: %lld · Skips summarized: %lld", batch.reports.count, batch.summarizedSkipCount))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let count = batch.unapprovedReadyCount, count > 0 {
                        Text(L10n.f("At approval, %lld other ready files were staged outside this part. Check Run for a saved draft.", count))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, isExpanded ? 0 : 10)

                if isExpanded {
                    Divider().opacity(0.25)

                    VStack(alignment: .leading, spacing: 8) {
                        if batch.reports.isEmpty {
                            Text(L10n.s("No files can be reviewed."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.secondary)
                        } else {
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
                        }

                        if let skips = batch.summarizedSkips {
                            ForEach(DropRecipeSkipReason.allCases, id: \.self) { reason in
                                if let count = skips[reason] {
                                    Text(L10n.f("%lld skipped: %@", count, reason.message))
                                        .font(DroppyUI.bodyFont())
                                        .foregroundStyle(Color.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }

                        if batch.isInterrupted {
                            Text(batch.unconfirmedCount > 0
                                 ? L10n.s("This batch stopped before finishing. Unconfirmed files stopped mid-file and are never run or marked saved automatically.")
                                 : L10n.s("This batch stopped before finishing. Nothing resumes automatically; preview the remaining files when ready."))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)

                    Divider().opacity(0.25)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 8)], alignment: .leading, spacing: 8) {
                        if batch.reports.contains(where: { report in
                            guard report.outputIdentity != nil,
                                  case .succeeded = report.status else { return false }
                            return true
                        }) {
                            Button(L10n.s("Review outputs for Basket")) {
                                basketReviewRequest = batch.id
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DroppyUI.mint)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .keyboardShortcut("b", modifiers: .command)
                            .help(L10n.s("Opens the explicit Basket review. Nothing is copied until you confirm."))
                            .accessibilityLabel(L10n.s("Review outputs for Basket"))
                            .accessibilityHint(L10n.s("Opens the explicit Basket review. Nothing is copied until you confirm."))
                        }
                        if batch.succeededCount > 0 {
                            Button(L10n.s("Reveal in Finder")) {
                                _ = session.revealBatchOutputs(batch)
                                liveSnapshots[batch.id] = DropRecipeHistoryVerification.inspectBatch(batch)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .accessibilityHint(L10n.s("Opens only successfully saved output files in Finder."))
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
                            .frame(maxWidth: .infinity)
                            .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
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
                            .frame(maxWidth: .infinity)
                            .disabled(session.phase.isRunning || historyStore.isEditing || !recoveryActionsReady)
                        }
                        Button(L10n.s("Receipt…")) {
                            receiptRequest = .archive(batch, revision: historyStore.archiveRevision)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        if let jobMembers {
                            Button(L10n.s("Job receipt…")) {
                                receiptRequest = .job(root: jobMembers[0], members: Array(jobMembers.dropFirst()),
                                                      revision: historyStore.archiveRevision)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            Button(L10n.s("View job results")) {
                                jobScopeRequest = batch.id
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .help(L10n.s("Show only the batches proven to belong to this job"))
                        }
                        if let remainder = session.recentRemainderHandoff(for: batch, in: historyStore.batches),
                           let record = remainder.records.first {
                            Button(L10n.s("Review saved remainder")) {
                                reviewRecentRemainder(record)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .help(L10n.s("Reviewing checks the originals and destination. Nothing runs until you confirm."))
                            .disabled(!recentRemainderCanOpen(record))
                        }
                    }
                    .padding(12)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func batchStatusLabel(_ batch: DropRecipeBatchRecord) -> String {
        if batch.isInterrupted { return L10n.s("Interrupted") }
        if batch.wasCancelled { return L10n.s("Cancelled") }
        if batch.failedCount > 0 && batch.succeededCount == 0 { return L10n.s("Failed") }
        if batch.failedCount > 0 { return L10n.s("Needs review") }
        return L10n.s("Completed")
    }

    private func batchPartLabel(_ batch: DropRecipeBatchRecord) -> String? {
        guard let members = DropRecipeJobReceipt.members(for: batch, in: historyStore.batches),
              members.count > 1 else { return nil }
        let approved = batch.jobPartIndex ?? (batch.jobID == nil ? 1 : nil)
        let index = approved ?? ((members.firstIndex(where: { $0.id == batch.id }) ?? 0) + 1)
        if DropRecipeJobReceipt.coverageProven(members),
           let total = members.dropFirst().compactMap(\.jobPartIndex).max() {
            return L10n.f("Part %lld of %lld", index, total)
        }
        return L10n.f("Part %lld", index)
    }

    private func recentRemainderCanOpen(_ record: DropRecipeSession.JobRemainderRecord) -> Bool {
        switch record {
        case .draft: return session.canOpenDraft
        case .transfer: return session.canOpenTransfer
        }
    }

    /// Same explicit preview path as the job-results remainder section: the
    /// durable record stages a preview only — nothing runs until the user
    /// confirms on the Run tab.
    private func reviewRecentRemainder(_ record: DropRecipeSession.JobRemainderRecord) {
        switch record {
        case .draft(let draft):
            Task {
                await session.openDraft(draft)
                if session.stagedBatch?.origin.draft == draft { selectedTab = .run }
            }
        case .transfer(let transfer, _):
            Task {
                await session.openTransfer(transfer)
                if session.stagedBatch?.origin.transfer == transfer { selectedTab = .run }
            }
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
        var counts = [L10n.f("%lld saved · %lld failed · %lld skipped",
                             batch.succeededCount, batch.failedCount, batch.skippedCount)]
        if batch.cancelledCount > 0 { counts.append(L10n.f("%lld cancelled", batch.cancelledCount)) }
        if batch.notAttemptedCount > 0 { counts.append(L10n.f("%lld not run", batch.notAttemptedCount)) }
        if batch.unconfirmedCount > 0 { counts.append(L10n.f("%lld unconfirmed", batch.unconfirmedCount)) }
        return counts.joined(separator: " · ")
    }

    private func persistenceErrorBanner(_ message: String) -> some View {
        DropRecipeWorkflowCard {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 24, height: 24)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(message)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Supporting cards

    private func warningBanner(_ warning: String) -> some View {
        DropRecipeWorkflowCard {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DroppyUI.amber)
                    .frame(width: 24, height: 24)
                    .background(DroppyUI.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(warning)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private func recipeSelectorCard(_ recipe: DropRecipe) -> some View {
        DropRecipeWorkflowCard {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .frame(width: 30, height: 30)
                        .background(DroppyUI.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.name)
                            .font(DroppyUI.emphasisFont(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(recipe.name)
                        Text(recipe.shortSummary)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(recipe.shortSummary)
                    }
                    Spacer(minLength: 6)
                    Menu {
                        ForEach(store.recipes) { item in
                            Button {
                                session.selectRecipe(item.id)
                            } label: {
                                if item.id == recipe.id {
                                    Label(item.name, systemImage: "checkmark")
                                } else {
                                    Text(item.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(L10n.s("Choose recipe"))
                                .font(DroppyUI.bodyFont(.medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(DropRecipeWorkflowUI.quietFill, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(L10n.s("Selected recipe"))
                }
                .padding(12)

                Divider().opacity(0.25)

                HStack(spacing: 7) {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(recipe.destinationURL?.lastPathComponent ?? L10n.s("No destination selected"))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let path = recipe.destinationURL?.deletingLastPathComponent().path, !path.isEmpty {
                            Text(path)
                                .font(DroppyUI.captionFont())
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 4)
                    if recipe.destinationURL == nil {
                        Text(L10n.s("Not selected"))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(DroppyUI.amber)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .help(recipe.destinationURL?.path ?? L10n.s("Choose a destination before running this recipe."))
            }
        }
    }

    private func setupGuidanceCard(recipe: DropRecipe, issues: [DropRecipe.ValidationIssue]) -> some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DroppyUI.amber)
                        .frame(width: 28, height: 28)
                        .background(DroppyUI.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    Text(recipe.hasDestinationPath
                         ? L10n.s("Destination needs attention")
                         : L10n.s("Choose a destination folder to get started"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !recipe.hasDestinationPath {
                    Text(L10n.s("Set an output folder in Settings → Converter once. Then drop or pick screenshots here to preview names and export copies safely."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(issues, id: \.self) { issue in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(DroppyUI.amber)
                                    .padding(.top, 1)
                                Text(issue.message)
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyGuidanceCard: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .frame(width: 28, height: 28)
                        .background(DroppyUI.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    Text(L10n.s("Create your first Drop Recipe"))
                        .font(DroppyUI.emphasisFont(.semibold))
                }
                Text(L10n.s("Save your resize limit, output format, suffix, and destination folder in Settings → Converter, then run batches here anytime."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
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

    /// Offscreen measurement windows must outlive their close: releasing an
    /// NSWindow while a transform animation is still registered makes a later
    /// CoreAnimation commit dealloc the animation against a dangling pointer
    /// (_NSWindowTransformAnimation) and crash the probe process. The probe
    /// exits moments later, so retaining them costs nothing.
    private static var retainedMeasurementWindows: [NSWindow] = []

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
        retainedMeasurementWindows.append(win)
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

        if phase == "basket-evidence-seed" || phase == "basket-evidence-check" {
            // Post-parking evidence fixture: real temp files, real
            // addVerifiedOutputs publication, relaunch continuity across two
            // processes sharing only the isolated defaults suite. Report:
            // basket-evidence.json. Passed/failed counts are explicit.
            func writeEvidenceReport(_ fields: [String: Any]) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("basket-evidence.json"), options: .atomic)) != nil else { return 91 }
                return 0
            }
            let defaults = recipeStore.defaultsDomain
            let key0 = BasketSlots.storeKey(forSlot: 0)
            let outA = root.appendingPathComponent("EvOutA", isDirectory: true)
            let outB = root.appendingPathComponent("EvOutB", isDirectory: true)
            let fileA = outA.appendingPathComponent("shared-web.txt")
            let fileB = outB.appendingPathComponent("shared-web.txt")
            let legacyFile = outA.appendingPathComponent("ordinary-drop.txt")

            if phase == "basket-evidence-seed" {
                for dir in [outA, outB] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
                try? Data("alpha-reviewed-content".utf8).write(to: fileA)
                try? Data("beta-reviewed-content".utf8).write(to: fileB)
                try? Data("ordinary".utf8).write(to: legacyFile)
                guard let recipe = recipeStore.recipes.first else { return 92 }
                func reportEntry(_ name: String, output: URL) -> DropRecipeItemReport {
                    DropRecipeItemReport(id: UUID(), sourceURL: root.appendingPathComponent(name),
                                         sourceName: name, sourceIdentity: nil,
                                         outputIdentity: FileIdentity.current(for: output),
                                         status: .succeeded(outputURL: output, width: 30, height: 30))
                }
                let batchRecord = DropRecipeBatchRecord(
                    recipe: recipe,
                    reports: [reportEntry("a.txt", output: fileA), reportEntry("b.txt", output: fileB)],
                    wasCancelled: false
                )
                historyStore.apply(.init(revision: 1, batches: [batchRecord], warningKey: nil))
                let selections = DropRecipeRecentSearchView.basketReviewSelections(
                    for: batchRecord.id, in: [batchRecord], archiveRevision: historyStore.archiveRevision
                ).map { $0.withCapturedSignet() }
                guard selections.count == 2, selections.allSatisfy({ $0.signet != nil }) else { return 93 }
                let stores = [ShelfTrayStore(defaults: defaults, key: key0,
                                             copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))]
                let result = await BasketDelivery.addVerifiedOutputs(
                    selections: selections, historyStore: historyStore, defaults: defaults, stores: stores
                )
                // One ordinary, evidence-free row beside them: the legacy control.
                stores[0].addIdentityTrackedDirectFiles([legacyFile])
                defaults.synchronize()
                return writeEvidenceReport([
                    "phase": "seeded", "added": result.addedCount,
                    "changedIdentity": result.changedCount, "rowCount": stores[0].items.count,
                    "signedRows": stores[0].items.filter { $0.outputSignet != nil }.count,
                ])
            }

            // CHECK: a new process over the same persisted state — relaunch
            // continuity is inherent, not simulated.
            let store = ShelfTrayStore(defaults: defaults, key: key0,
                                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))
            var passed = 0
            var failed = 0
            var failures: [String] = []
            func expect(_ condition: Bool, _ name: String) {
                if condition { passed += 1 } else { failed += 1; failures.append(name) }
            }
            guard let rowA = store.items.first(where: { $0.path == fileA.path }),
                  let rowB = store.items.first(where: { $0.path == fileB.path }),
                  let legacyRow = store.items.first(where: { $0.path == legacyFile.path }) else {
                return writeEvidenceReport(["phase": "check", "passed": passed, "failed": 1, "failures": ["rows-missing-after-relaunch"]])
            }
            expect(rowA.outputSignet != nil && rowB.outputSignet != nil, "evidence-survives-relaunch")
            expect(legacyRow.outputSignet == nil, "legacy-row-carries-no-evidence")
            expect(rowA.path != rowB.path && rowA.name == rowB.name, "same-basename-distinct-directories")

            // While-open mutation: rewrite row A in place (same filesystem
            // object — verified by identical identity before/after).
            let identityBefore = FileIdentity.current(for: fileA)
            if let handle = try? FileHandle(forWritingTo: fileA) {
                try? handle.truncate(atOffset: 0)
                try? handle.write(contentsOf: Data("edited-while-open".utf8))
                try? handle.close()
            }
            expect(FileIdentity.current(for: fileA) == identityBefore, "edit-is-truly-in-place")

            // Preflight: the changed row is blocked, the untouched same-basename
            // sibling in a different directory is used — honest partial success.
            if case .success = await TrayShare.preflight(rowA, in: store) {
                expect(false, "preflight-blocks-changed-row")
            } else { expect(true, "preflight-blocks-changed-row") }
            if case .success(let urlB) = await TrayShare.preflight(rowB, in: store) {
                expect(urlB.path == fileB.path, "preflight-uses-untouched-sibling")
            } else { expect(false, "preflight-uses-untouched-sibling") }
            expect(store.staleEvidence == [rowA.id], "stale-set-is-exactly-the-changed-row")
            expect(TrayShare.verifiedURL(for: rowA, in: store) == nil, "sync-drag-provider-refuses-after-preflight")
            expect(TrayShare.verifiedURL(for: rowB, in: store) != nil, "sibling-still-usable")

            // Explicit re-review clears ONLY that row; sibling evidence untouched.
            let evidenceBBefore = rowB.outputSignet
            let reReviewed = await store.reReviewParked(id: rowA.id)
            expect(reReviewed, "re-review-succeeds")
            expect(store.staleEvidence.isEmpty, "re-review-clears-only-stale-row")
            expect(store.items.first(where: { $0.id == rowB.id })?.outputSignet == evidenceBBefore, "sibling-evidence-untouched")
            if case .success = await TrayShare.preflight(rowA, in: store) {
                expect(true, "re-reviewed-row-passes-preflight")
            } else { expect(false, "re-reviewed-row-passes-preflight") }

            // Atomic replacement: a NEW filesystem object at the same path is
            // missing/replaced — never silently adopted as the reviewed content.
            try? FileManager.default.removeItem(at: fileB)
            try? Data("impostor-content".utf8).write(to: fileB)
            let statusB = await ShelfTrayStore.evaluateParkedEvidence(for: rowB)
            expect(statusB == .missing, "replaced-file-is-missing-not-changed")
            expect(statusB != .ready, "replacement-never-silently-adopted")
            expect(store.items.first(where: { $0.id == rowB.id })?.isMissing() == true, "missing-path-own-classification")

            // Legacy control: an in-place edit to an evidence-free row is
            // honestly undetected — classified legacy, never condemned.
            if let handle = try? FileHandle(forWritingTo: legacyFile) {
                try? handle.truncate(atOffset: 0)
                try? handle.write(contentsOf: Data("legacy-edited".utf8))
                try? handle.close()
            }
            let legacyStatus = await ShelfTrayStore.evaluateParkedEvidence(for: legacyRow)
            expect(legacyStatus == .legacy, "edited-legacy-row-stays-legacy")
            await store.refreshParkedEvidence()
            expect(!store.staleEvidence.contains(legacyRow.id), "legacy-never-condemned")

            return writeEvidenceReport([
                "phase": "check", "passed": passed, "failed": failed, "failures": failures,
                "staleCount": store.staleEvidence.count,
            ])
        }

        if phase == "basket-review-smoke" || phase == "basket-review-smoke-c" || phase == "basket-review-smoke-d" || phase == "basket-review-scoped" || phase == "basket-review-recipe-stale" || phase == "basket-review-cancel" {
            func writeReviewReport(_ fields: [String: Any]) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("basket-review-smoke.json"), options: .atomic)) != nil else { return 91 }
                return 0
            }
            let markerURL = root.appendingPathComponent("basket-review-seeded")
            let defaults = recipeStore.defaultsDomain
            let key0 = BasketSlots.storeKey(forSlot: 0)
            let key1 = BasketSlots.storeKey(forSlot: 1)
            let copies0 = root.appendingPathComponent("Copies0", isDirectory: true)
            let copies1 = root.appendingPathComponent("Copies1", isDirectory: true)
            try? FileManager.default.createDirectory(at: copies0, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: copies1, withIntermediateDirectories: true)

            if !FileManager.default.fileExists(atPath: markerURL.path) {
                // Process A: create real inputs and persist two different slots.
                let aDir = root.appendingPathComponent("A", isDirectory: true)
                let bDir = root.appendingPathComponent("B", isDirectory: true)
                let dest = root.appendingPathComponent("Dest", isDirectory: true)
                for dir in [aDir,bDir,dest] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
                let a = aDir.appendingPathComponent("same.png")
                let b = bDir.appendingPathComponent("same.png")
                let sub = root.appendingPathComponent("substituted.png")
                let copy = root.appendingPathComponent("managed.png")
                let other = root.appendingPathComponent("other.png")
                let note = root.appendingPathComponent("note.txt")
                let draftSource = root.appendingPathComponent("later.png")
                for url in [a,b,sub,copy,other,draftSource] { try? Data(url.lastPathComponent.utf8).write(to: url) }
                try? Data("note".utf8).write(to: note)
                if var recipe = recipeStore.recipes.first {
                    recipe.destinationPath = dest.path
                    recipeStore.update(recipe)
                }
                let store0 = ShelfTrayStore(defaults: defaults, copiesFolder: copies0, key: key0, copiesFolderName: "BasketCopies0")
                store0.addIdentityTrackedDirectFiles([a,b,sub])
                let managed = ShelfTrayStore.Item(path: copy.path, source: root.appendingPathComponent("original.png").path)
                let folder = root.appendingPathComponent("Folder", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let rows = store0.items + [managed, ShelfTrayStore.Item(path: note.path), ShelfTrayStore.Item(path: folder.path)]
                defaults.set(try? JSONEncoder().encode(rows), forKey: key0)
                let store1 = ShelfTrayStore(defaults: defaults, copiesFolder: copies1, key: key1, copiesFolderName: "BasketCopies1")
                store1.addIdentityTrackedDirectFiles([other])
                // True replacement after identity capture: remove, then recreate.
                try? FileManager.default.removeItem(at: sub)
                try? Data("impostor".utf8).write(to: sub)
                defaults.synchronize()
                try? Data("seeded".utf8).write(to: markerURL)
                return writeReviewReport(["phase": "seeded", "slot1Count": store1.items.count])
            }

            // Processes B/C: use the product BasketController route, including
            // its presentation call into the isolated shared runner controller.
            let basketController = BasketController(defaults: defaults, recipeSession: session, recipesController: controller)
            let store0 = basketController.store(forSlot: 0)
            let topology = BasketSlotTopology.current(defaults: defaults)
            var persistedDraft: DropRecipeDraft?
            func seedPersistedDraft() async {
                guard let recipe = recipeStore.selectedRecipe,
                      let destination = recipe.destinationURL else { return }
                let draftSource = root.appendingPathComponent("later.png")
                let inputs = DropRecipeInput.stage([draftSource])
                persistedDraft = try? await historyStore.storage.saveDraft(
                    recipe: recipe, destinationIdentity: FileIdentity.current(for: destination),
                    inputs: inputs, limit: DropRecipeHistoryStore.maxReportsPerBatch, replacing: nil
                )
            }
            if phase == "basket-review-smoke-d",
               case .saved(let draft) = await historyStore.storage.loadDraft() {
                // The draft was written by process C. Reading it here only records
                // the exact persisted value for comparison after the handoff.
                persistedDraft = draft
            }
            if phase == "basket-review-scoped",
               let item = store0.items.first(where: { $0.path == root.appendingPathComponent("A/same.png").path }) {
                let outcome = await basketController.invokeReviewInRecipesFromBasketAction(
                    slot: 0, items: [item], topology: topology, scope: .file(item.id, name: item.name), recipe: recipeStore.selectedRecipe
                ).value
                var fields: [String: Any] = [
                    "slot0Count": store0.items.count, "slot1Count": basketController.store(forSlot: 1).items.count,
                    "runnerVisible": controller.isVisible, "startedJobs": session.startedJobCount,
                    "stagedCount": session.stagedInputs.count, "sameSession": controller.session === session,
                    "scopedCount": 1, "outcome": outcome == .busy ? "busy" : "other"
                ]
                if case .staged(let plan) = outcome {
                    fields["outcome"] = "staged"; fields["ready"] = plan.readyCount; fields["skipped"] = plan.unsupportedCount
                }
                return writeReviewReport(fields)
            }

            let chosenRecipe = recipeStore.selectedRecipe
            if phase == "basket-review-cancel" {
                let cancelDir = root.appendingPathComponent("CancelInputs", isDirectory: true)
                try? FileManager.default.createDirectory(at: cancelDir, withIntermediateDirectories: true)
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                           isPlanar: false, colorSpaceName: .deviceRGB,
                                           bytesPerRow: 0, bitsPerPixel: 0)!
                guard let png = rep.representation(using: .png, properties: [:]) else { return 92 }
                var urls: [URL] = []
                urls.reserveCapacity(4_000)
                for index in 0..<4_000 {
                    let url = cancelDir.appendingPathComponent(String(format: "cancel-%04d.png", index))
                    guard (try? png.write(to: url, options: .atomic)) != nil else { return 92 }
                    urls.append(url)
                }
                let originalBytes = urls.compactMap { try? Data(contentsOf: $0) }
                store0.addIdentityTrackedDirectFiles(urls)
                let action = basketController.invokeReviewInRecipesFromBasketAction(
                    slot: 0, items: store0.items, topology: topology, recipe: chosenRecipe
                )
                var sawPreparing = false
                for _ in 0..<20_000 {
                    if session.isPreparingBasketReview {
                        sawPreparing = true
                        break
                    }
                    await Task.yield()
                }
                if sawPreparing { session.cancelBasketReview() }
                let outcome = await action.value
                let afterBytes = urls.compactMap { try? Data(contentsOf: $0) }
                var fields: [String: Any] = [
                    "phase": "cancel",
                    "sawPreparing": sawPreparing,
                    "outcome": outcome == .cancelled ? "cancelled" : "other",
                    "inputCount": urls.count,
                    "basketCount": store0.items.count,
                    "stagedCount": session.stagedInputs.count,
                    "hasPreview": session.stagedBatch != nil,
                    "startedJobs": session.startedJobCount,
                    "sourceBytesUnchanged": afterBytes == originalBytes,
                    "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == chosenRecipe?.id
                ]
                if outcome != .cancelled {
                    if case .staged(let plan) = outcome {
                        fields["outcome"] = "staged"
                        fields["ready"] = plan.readyCount
                    }
                }
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("basket-review-cancel.json"), options: .atomic)) != nil else { return 91 }
                return 0
            }
            // Invoke the exact wired Basket-panel action. The topology is
            // intentionally captured first so phase C can invalidate it in
            // the final gap, while production uses whatever the button saw.
            let panelAction: () -> Task<DropRecipeSession.BasketReviewHandoff, Never> = {
                basketController.invokeReviewInRecipesFromBasketAction(slot: 0, items: store0.items, topology: topology, recipe: chosenRecipe)
            }
            let firstAction = panelAction()
            if phase == "basket-review-smoke-c" {
                // The action has started and is loading durable draft/transfer
                // state. Mutate in that gap; final validation must reject the
                // topology captured when the user invoked the Basket action.
                DispatchQueue.main.async {
                    defaults.set(false, forKey: SettingsKey.basketMulti)
                }
            }
            if phase == "basket-review-recipe-stale", var edited = chosenRecipe {
                DispatchQueue.main.async {
                    edited.quality = max(0.1, edited.quality - 0.1)
                    recipeStore.update(edited)
                }
            }
            let outcome = await firstAction.value
            let repeated = await panelAction().value
            if phase == "basket-review-smoke-c" {
                // Persist the remainder only after exercising the topology refusal;
                // the next physical process must reload and preserve it.
                await seedPersistedDraft()
            }
            var fields: [String: Any] = [
                "slot0Count": store0.items.count,
                "slot1Count": basketController.store(forSlot: 1).items.count,
                "runnerVisible": controller.isVisible,
                "startedJobs": session.startedJobCount,
                "stagedCount": session.stagedInputs.count,
                "sameSession": controller.session === session,
                "multiChangedRefused": phase == "basket-review-smoke-c" ? (outcome == .changed) : false,
                "recipeChangedRefused": phase == "basket-review-recipe-stale" ? (outcome == .recipeChanged) : false,
                "draftRefused": phase == "basket-review-smoke-d" ? (outcome == .busy && session.stagedInputs.isEmpty) : false,
                "draftPreserved": persistedDraft.map { session.draftState == .saved($0) } ?? false,
                "repeatBusy": repeated == .busy,
            ]
            switch outcome {
            case .busy: fields["outcome"] = "busy"
            case .empty: fields["outcome"] = "empty"
            case .changed: fields["outcome"] = "changed"
            case .noRecipe: fields["outcome"] = "noRecipe"
            case .recipeChanged: fields["outcome"] = "recipeChanged"
            case .cancelled: fields["outcome"] = "cancelled"
            case .staged: break
            }
            if case .staged(let plan) = outcome {
                fields["outcome"] = "staged"
                fields["ready"] = plan.readyCount
                fields["skipped"] = plan.unsupportedCount
                fields["names"] = plan.items.map(\.sourceName)
                fields["changedIdentity"] = plan.items.filter { if case .unsupported(.changedIdentity) = $0.outcome { true } else { false } }.count
                fields["unsupported"] = plan.items.filter { if case .unsupported(.unsupportedImage) = $0.outcome { true } else { false } }.count
                fields["folder"] = plan.items.filter { if case .unsupported(.folder) = $0.outcome { true } else { false } }.count
                // Offscreen capture of the existing runner after the real invocation.
                let host = NSHostingView(rootView: controller.makeRootView())
                host.frame = NSRect(origin: .zero, size: CGSize(width: 420, height: 520))
                let win = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 420, height: 520), styleMask: .borderless, backing: .buffered, defer: false)
                win.alphaValue = 0; win.ignoresMouseEvents = true; win.contentView = host; win.orderFrontRegardless()
                host.layoutSubtreeIfNeeded(); win.displayIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: root.appendingPathComponent("basket-review-runner.png"), options: .atomic)
                        fields["captureWritten"] = true
                    }
                }
                win.contentView = NSView(); win.close()
            }
            return writeReviewReport(fields)
        }

        if phase == "basket-add-smoke" {
            func writeBasketReport(_ fields: [String: Any]) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("basket-add-smoke.json"), options: .atomic)) != nil else { return 91 }
                return 0
            }

            let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            let loadedOnMenuOpen = historyStore.isLoaded
            await historyStore.ensureLoaded()

            func lookup(_ sourceName: String) -> (DropRecipeBatchRecord, DropRecipeItemReport)? {
                for batch in historyStore.batches {
                    if let report = batch.reports.first(where: { $0.sourceName == sourceName }) {
                        return (batch, report)
                    }
                }
                return nil
            }

            let runCountURL = root.appendingPathComponent("basket-run-count")
            let runIndex = (try? String(contentsOf: runCountURL)).flatMap(Int.init) ?? 0

            // Seed two differently populated slots once: the pinned duplicate
            // lives in Basket 1 and an unrelated direct reference in Basket 2.
            // The verified outputs must therefore make a deliberate choice of
            // Basket 3 rather than following the persisted automatic slot.
            guard let pinned = lookup("pinned.png"),
                  case .succeeded(let pinnedURL, _, _) = pinned.1.status else { return 81 }
            let seedMarker = root.appendingPathComponent("basket-seeded")
            let defaults = recipeStore.defaultsDomain
            let seedStore = ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: 0),
                                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))
            let occupiedStore = ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: 1),
                                               copiesFolderName: BasketSlots.copiesFolderName(forSlot: 1))
            if !FileManager.default.fileExists(atPath: seedMarker.path) {
                seedStore.addIdentityTrackedDirectFiles([pinnedURL])
                if let item = seedStore.items.first(where: { $0.path == pinnedURL.path }) {
                    seedStore.togglePin(id: item.id)
                }
                occupiedStore.addIdentityTrackedDirectFiles([root.appendingPathComponent("elsewhere.png")])
                defaults.synchronize()
                do { try Data("seeded".utf8).write(to: seedMarker, options: .atomic) } catch { return 82 }
            }

            var names = ["shared-b.png", "pinned.png", "shared-a.png", "substituted.png", "missing.png", "unconfirmed.png"]
            if runIndex == 2 { names.append("late.png") }
            var selections: [DropRecipeRecentOutputSelection] = []
            for name in names {
                guard let found = lookup(name) else { return 83 }
                selections.append(DropRecipeRecentOutputSelection(
                    batch: found.0, report: found.1, archiveRevision: historyStore.archiveRevision
                ))
            }

            final class FSBox: @unchecked Sendable {
                private let lock = NSLock(); private var count = 0
                func inc() { lock.lock(); count += 1; lock.unlock() }
                func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
            }
            let fsBox = FSBox()
            DropRecipeFS.setAccessProbe { _ in fsBox.inc() }
            let typeResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "shared")
            DropRecipeFS.setAccessProbe(nil)

            let preexisting = (0..<BasketSlots.maximum).flatMap { BasketDelivery.persistedItems(slot: $0, in: defaults) }
            let topology = BasketSlotTopology.current(defaults: defaults)
            let result = await BasketDelivery.addVerifiedOutputs(
                selections: selections, historyStore: historyStore,
                destination: .slot(2, topology: topology), defaults: defaults,
                precheckDelayNanoseconds: runIndex == 0 ? 20_000_000 : 0,
                beforePublication: {
                    if runIndex == 2 { defaults.set(false, forKey: SettingsKey.basketMulti) }
                }
            )
            defaults.synchronize()
            let perSlot = (0..<BasketSlots.maximum).map { BasketDelivery.persistedItems(slot: $0, in: defaults) }
            let persisted = perSlot.flatMap(\.self)
            let outputPaths = persisted.map(\.path).filter { $0.contains("-web.png") }
            let pinnedRows = persisted.filter { $0.path == pinnedURL.path }
            try? String(runIndex + 1).write(to: runCountURL, atomically: true, encoding: .utf8)

            return writeBasketReport([
                "menuFSChecks": menuFSChecks,
                "historyLoadedOnMenuOpen": loadedOnMenuOpen,
                "searchTypeFSChecks": fsBox.value(),
                "searchMatches": typeResults.totalMatchCount,
                "preexistingCount": preexisting.count,
                "requested": result.requestedCount,
                "added": result.addedCount,
                "alreadyPresent": result.alreadyPresentCount,
                "missing": result.missingCount,
                "changed": result.changedCount,
                "accounted": result.accountedCount,
                "precheckVerified": result.precheckVerifiedCount,
                "slot": result.slot,
                "explicitSlot": result.explicitDestinationSlot ?? -1,
                "requiresReselection": result.destinationRequiresReselection,
                "duplicateSlots": result.duplicateLocations.map(\.slot),
                "runIndex": runIndex,
                "addedPaths": result.addedPaths,
                "slot0Paths": perSlot[0].map(\.path),
                "slot1Paths": perSlot[1].map(\.path),
                "slot2Paths": perSlot[2].map(\.path),
                "slot3Paths": perSlot[3].map(\.path),
                "persistedCount": persisted.count,
                "persistedPaths": persisted.map(\.path),
                "outputPaths": outputPaths,
                "uniquePersistedPathCount": Set(persisted.map(\.path)).count,
                "pinnedRowCount": pinnedRows.count,
                "pinnedPreserved": pinnedRows.first?.pinned == true,
                "directReferences": persisted.allSatisfy(\.isDirectReference),
                "startedJobs": session.startedJobCount,
            ])
        }

        if phase == "search-smoke" {
            func writeSearchReport(_ fields: [String: Any]) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("search-smoke.json"), options: .atomic)) != nil else { return 90 }
                return 0
            }

            let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            let loadedOnMenuOpen = historyStore.isLoaded

            // Mount the real narrow runner surface already focused in Find in Recent.
            let host = NSHostingView(rootView: DropRecipesQuickView(
                store: recipeStore, session: session, historyStore: historyStore,
                initialTab: .recent, initialSearchOpen: true, initialSearchQuery: "café", onOpenSettings: {}
            ))
            host.frame = NSRect(origin: .zero, size: CGSize(width: 420, height: 520))
            let win = NSWindow(
                contentRect: NSRect(x: -30000, y: -30000, width: 420, height: 520),
                styleMask: .borderless, backing: .buffered, defer: false
            )
            win.alphaValue = 0
            win.ignoresMouseEvents = true
            win.contentView = host
            win.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(80))
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()

            await historyStore.ensureLoaded()
            final class FSBox: @unchecked Sendable {
                private let lock = NSLock(); private var count = 0
                func inc() { lock.lock(); count += 1; lock.unlock() }
                func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
            }
            let fsBox = FSBox()
            DropRecipeFS.setAccessProbe { _ in fsBox.inc() }
            let unicodeResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café")
            let outputResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "shared-web", filter: .completed)
            let failedResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café", filter: .failed)
            let unconfirmedResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café", filter: .unconfirmed)
            let pendingResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café", filter: .pending)
            DropRecipeFS.setAccessProbe(nil)

            var revealStatus = "absent"
            var replacedStatus = "absent"
            var verifiedRevealCount = 0
            for group in unicodeResults.groups {
                for match in group.matches {
                    if match.outcome == .completed, match.report.sourceName.contains("replaced") {
                        if let status = session.revealOutput(in: group.batch, reportID: match.report.id) {
                            replacedStatus = String(describing: status)
                        }
                    } else if match.outcome == .completed, revealStatus == "absent" {
                        if let status = session.revealOutput(in: group.batch, reportID: match.report.id) {
                            revealStatus = String(describing: status)
                            if case .verified = status { verifiedRevealCount = 1 }
                        }
                    }
                }
            }

            await session.ensureDraftLoaded()
            var retryOutcome = "absent"
            var remainderOutcome = "absent"
            if let group = unicodeResults.groups.first(where: { $0.batch.failedCount > 0 }),
               let match = group.matches.first(where: { $0.outcome == .failed }) {
                retryOutcome = String(describing: session.prepareRetryFailed(for: group.batch, reportID: match.report.id))
            }
            if let group = unicodeResults.groups.first(where: { $0.batch.notAttemptedCount > 0 }),
               let match = group.matches.first(where: { $0.outcome == .pending }) {
                remainderOutcome = String(describing: session.prepareRunRemaining(for: group.batch, reportID: match.report.id))
            }
            let transferState: String
            switch session.transferInspection {
            case .some(.reviewable): transferState = "reviewable"
            case .some(.owned): transferState = "owned"
            case .some(.unreadable): transferState = "unreadable"
            case .some(.unverifiable): transferState = "unverifiable"
            default: transferState = "absent"
            }
            let transferPath = historyStore.storage.transferURL.path
            await session.clearAllHistory()
            let postClearMatches = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "café").totalMatchCount

            win.contentView = NSView()
            win.close()
            return writeSearchReport([
                "menuFSChecks": menuFSChecks,
                "historyLoadedOnMenuOpen": loadedOnMenuOpen,
                "filterFSChecks": fsBox.value(),
                "unicodeMatches": unicodeResults.totalMatchCount,
                "unicodeGroups": unicodeResults.groups.count,
                "outputMatches": outputResults.totalMatchCount,
                "failedMatches": failedResults.totalMatchCount,
                "unconfirmedMatches": unconfirmedResults.totalMatchCount,
                "pendingMatches": pendingResults.totalMatchCount,
                "legacyOmissions": unicodeResults.hasLegacyOmissionsInMatches,
                "revealStatus": revealStatus,
                "verifiedRevealCount": verifiedRevealCount,
                "replacedStatus": replacedStatus,
                "revealedBatches": revealed(),
                "retryOutcome": retryOutcome,
                "remainderOutcome": remainderOutcome,
                "startedJobs": session.startedJobCount,
                "transferState": transferState,
                "postClearMatches": postClearMatches,
                "transferSurvivedClear": FileManager.default.fileExists(atPath: transferPath),
                "runnerHosted": true
            ])
        }

        if phase == "receipt-seed" || phase == "receipt-verify" {
            func writeReceiptReport(_ fields: [String: Any]) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                let shortPhase = phase.hasPrefix("receipt-") ? String(phase.dropFirst("receipt-".count)) : phase
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("receipt-\(shortPhase).json"), options: .atomic)) != nil else { return 91 }
                return 0
            }
            func sha256Hex(_ data: Data) -> String {
                SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            }
            func touch(_ url: URL, _ text: String = "fixture") throws {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url, options: .atomic)
            }
            func receiptItem(_ name: String, source: URL, status: DropRecipeItemReport.Status,
                             sourceIdentity: String? = nil, outputIdentity: String? = nil) -> DropRecipeItemReport {
                DropRecipeItemReport(id: UUID(), sourceURL: source, sourceName: name,
                                     sourceIdentity: sourceIdentity, outputIdentity: outputIdentity, status: status)
            }
            final class ReceiptFSBox: @unchecked Sendable {
                private let lock = NSLock(); private var count = 0
                func inc() { lock.lock(); count += 1; lock.unlock() }
                func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
            }

            if phase == "receipt-seed" {
                await historyStore.ensureLoaded()
                let srcDir = root.appendingPathComponent("ReceiptSource", isDirectory: true)
                let saveDir = root.appendingPathComponent("ReceiptSave", isDirectory: true)
                try? FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
                try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
                try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)

                let failSrc = srcDir.appendingPathComponent("fail.png")
                let pendingSrc = srcDir.appendingPathComponent("pending.png")
                func src(_ name: String) -> URL { srcDir.appendingPathComponent(name) }

                let keepOut = dest.appendingPathComponent("keep-web.jpg")
                let goneOut = dest.appendingPathComponent("gone-web.jpg")
                let swapOut = dest.appendingPathComponent("swap-renamed.jpg")
                var keepID: String?; var goneID: String?; var swapID: String?
                do {
                    try touch(failSrc)
                    try touch(pendingSrc)
                    try touch(keepOut, "keep-v1")
                    try touch(goneOut, "gone-v1")
                    try touch(swapOut, "swap-v1")
                    keepID = FileIdentity.current(for: keepOut)
                    goneID = FileIdentity.current(for: goneOut)
                    swapID = FileIdentity.current(for: swapOut)
                    try FileManager.default.removeItem(at: goneOut)
                    try touch(swapOut, "swap-v2-replaced")
                } catch {
                    return writeReceiptReport(["outcome": "seedFailed", "error": "fixture: \(error)"])
                }

                let recipe = DropRecipe(name: "Receipt Fixture", maxEdge: 800, outputFormat: .jpeg,
                                        quality: 0.8, suffix: "-web", destinationPath: dest.path)
                let finishedAt = Date(timeIntervalSince1970: 1_800_000_000)
                let finalReports = [
                    receiptItem("keep.png", source: src("keep.png"),
                                status: .succeeded(outputURL: keepOut, width: 16, height: 16),
                                outputIdentity: keepID),
                    receiptItem("gone.png", source: src("gone.png"),
                                status: .succeeded(outputURL: goneOut, width: 16, height: 16),
                                outputIdentity: goneID),
                    receiptItem("swap.png", source: src("swap.png"),
                                status: .succeeded(outputURL: swapOut, width: 16, height: 16),
                                outputIdentity: swapID),
                    receiptItem("fail.png", source: failSrc,
                                status: .failed(reason: "fixture encode failure"),
                                sourceIdentity: FileIdentity.current(for: failSrc)),
                    receiptItem("skip.txt", source: src("skip.txt"),
                                status: .skipped(reason: DropRecipeSkipReason.folder.message)),
                    receiptItem("cancel.png", source: src("cancel.png"), status: .cancelled),
                    receiptItem("pending.png", source: pendingSrc, status: .notAttempted,
                                sourceIdentity: FileIdentity.current(for: pendingSrc)),
                    receiptItem("mystery.png", source: src("mystery.png"), status: .unconfirmed),
                ]
                let batch = DropRecipeBatchRecord(
                    id: UUID(), finishedAt: finishedAt, recipe: recipe, reports: finalReports,
                    wasCancelled: false, completionState: .interrupted,
                    destinationIdentity: FileIdentity.current(for: dest),
                    inputCount: finalReports.count, unapprovedReadyCount: 1
                )
                let initialReports = finalReports.map { report -> DropRecipeItemReport in
                    guard report.status.isSkipped == false else { return report }
                    return DropRecipeItemReport(id: report.id, sourceURL: report.sourceURL,
                                                sourceName: report.sourceName,
                                                sourceIdentity: report.sourceIdentity,
                                                outputIdentity: nil, status: .notAttempted)
                }
                let initial = DropRecipeBatchRecord(
                    id: batch.id, finishedAt: finishedAt, recipe: recipe, reports: initialReports,
                    wasCancelled: false, completionState: .inProgress,
                    destinationIdentity: batch.destinationIdentity,
                    inputCount: batch.inputCount, unapprovedReadyCount: batch.unapprovedReadyCount
                )
                do {
                    try await historyStore.storage.begin(initial)
                    for report in finalReports {
                        switch report.status {
                        case .succeeded(let url, let w, let h):
                            try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                                status: .succeeded(outputURL: url, width: w, height: h),
                                outputIdentity: report.outputIdentity)
                        case .failed(let reason):
                            try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                                status: .failed(reason: reason))
                        case .cancelled:
                            try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                                status: .cancelled)
                        case .unconfirmed:
                            try await historyStore.storage.checkpoint(batchID: batch.id, itemID: report.id,
                                status: .unconfirmed)
                        case .skipped, .notAttempted, .inProgress:
                            break
                        }
                    }
                    let outcome = await historyStore.storage.finish(batch)
                    historyStore.apply(outcome.snapshot)
                } catch {
                    return writeReceiptReport(["outcome": "seedFailed", "error": "\(error)"])
                }
                guard let archived = historyStore.batches.first else {
                    return writeReceiptReport(["outcome": "seedFailed", "error": "archive empty"])
                }
                let fsBox = ReceiptFSBox()
                DropRecipeFS.setAccessProbe { _ in fsBox.inc() }
                let textContent = DropRecipeBatchReceipt(batch: archived, recordSource: "archive")
                    .content(format: .text)
                let csvContent = DropRecipeBatchReceipt(batch: archived, recordSource: "archive")
                    .content(format: .csv)
                DropRecipeFS.setAccessProbe(nil)
                let receipt = DropRecipeBatchReceipt(batch: archived, recordSource: "archive")
                return writeReceiptReport([
                    "outcome": "seeded",
                    "batchID": batch.id.uuidString,
                    "archiveRevision": historyStore.archiveRevision,
                    "batches": historyStore.batches.count,
                    "renderFSChecks": fsBox.value(),
                    "textBytes": textContent.utf8.count,
                    "csvBytes": csvContent.utf8.count,
                    "textSHA256": sha256Hex(Data(textContent.utf8)),
                    "csvSHA256": sha256Hex(Data(csvContent.utf8)),
                    "counts": [
                        "completed": receipt.counts.completed, "failed": receipt.counts.failed,
                        "skipped": receipt.counts.skipped, "cancelled": receipt.counts.cancelled,
                        "notRun": receipt.counts.notRun, "unconfirmed": receipt.counts.unconfirmed,
                        "recordedReports": receipt.counts.recordedReports,
                        "unapprovedReady": receipt.counts.unapprovedReady ?? -1,
                        "unrecordedReports": receipt.counts.unrecordedReports,
                    ],
                    "rows": receipt.rows.count,
                    "renamedRows": receipt.rows.filter(\.renamed).count,
                    "notCheckedRows": receipt.rows.filter { $0.verification == .notChecked }.count,
                    "warnings": receipt.warnings.map(\.key),
                ])
            }

            // receipt-verify: distinct process after the seed exited. Reloads the
            // real archive (the Recent path), rebuilds the identical receipt,
            // checks identities only on the explicit action, and exercises the
            // guarded save boundary with injected fixture destinations.
            await historyStore.ensureLoaded()
            guard let batch = historyStore.batches.first else {
                return writeReceiptReport(["outcome": "verifyFailed", "error": "archive empty"])
            }
            let seedURL = root.appendingPathComponent("receipt-seed.json")
            let seedReport = (try? JSONSerialization.jsonObject(with: Data(contentsOf: seedURL))) as? [String: Any] ?? [:]
            let request = DropRecipeReceiptRequest.archive(batch, revision: historyStore.archiveRevision)
            let currentBefore = request.isCurrent(in: historyStore)

            let renderBox = ReceiptFSBox()
            DropRecipeFS.setAccessProbe { _ in renderBox.inc() }
            let uncheckedReceipt = DropRecipeBatchReceipt(batch: batch, recordSource: request.recordSource)
            let textContent = uncheckedReceipt.content(format: .text)
            let csvContent = uncheckedReceipt.content(format: .csv)
            DropRecipeFS.setAccessProbe(nil)
            let renderFSChecks = renderBox.value()
            let textHash = sha256Hex(Data(textContent.utf8))
            let csvHash = sha256Hex(Data(csvContent.utf8))

            let inspectBox = ReceiptFSBox()
            DropRecipeFS.setAccessProbe { _ in inspectBox.inc() }
            let snapshot = DropRecipeHistoryVerification.inspectBatch(batch)
            DropRecipeFS.setAccessProbe(nil)
            let inspectFSChecks = inspectBox.value()
            let checkedAt = Date(timeIntervalSince1970: 1_800_000_100)
            let checkedReceipt = DropRecipeBatchReceipt(
                batch: batch, liveSnapshot: snapshot, checkedAt: checkedAt,
                recordSource: request.recordSource)
            func verification(ofOutput name: String) -> String? {
                checkedReceipt.rows.first { $0.output == name }?.verification.rawValue
            }
            func verification(ofSource name: String) -> String? {
                checkedReceipt.rows.first { $0.source == name }?.verification.rawValue
            }

            let saveDir = root.appendingPathComponent("ReceiptSave", isDirectory: true)
            try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
            let watchedFiles = batch.reports.compactMap { report -> URL? in
                switch report.status {
                case .succeeded(let url, _, _): return url
                case .failed, .notAttempted: return report.sourceURL
                default: return nil
                }
            }.filter { FileManager.default.fileExists(atPath: $0.path) }
            let beforeHashes = watchedFiles.reduce(into: [String: String]()) { $0[$1.path] = sha256Hex((try? Data(contentsOf: $1)) ?? Data()) }

            var saveOutcomes: [String: String] = [:]
            var collisionPreserved = false
            var staleFileAbsent = false
            var filesAfterSave: [String] = []
            var textBytesMatch = false
            var csvBytesMatch = false
            do {
                let cancelOutcome = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: historyStore,
                    liveSnapshot: nil, checkedAt: nil, format: .text) { nil }
                saveOutcomes["cancel"] = String(describing: cancelOutcome)

                let textURL = saveDir.appendingPathComponent("saved-text.txt")
                let textOutcome = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: historyStore,
                    liveSnapshot: nil, checkedAt: nil, format: .text) { textURL }
                saveOutcomes["text"] = String(describing: textOutcome)
                let textBytes = (try? String(contentsOf: textURL, encoding: .utf8)) ?? ""
                textBytesMatch = textBytes == textContent

                let csvURL = saveDir.appendingPathComponent("saved-csv.csv")
                let csvOutcome = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: historyStore,
                    liveSnapshot: nil, checkedAt: nil, format: .csv) { csvURL }
                saveOutcomes["csv"] = String(describing: csvOutcome)
                csvBytesMatch = ((try? String(contentsOf: csvURL, encoding: .utf8)) ?? "") == csvContent

                let takenURL = saveDir.appendingPathComponent("taken.txt")
                try touch(takenURL, "ORIGINAL")
                let collisionOutcome = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: historyStore,
                    liveSnapshot: nil, checkedAt: nil, format: .text) { takenURL }
                saveOutcomes["collision"] = String(describing: collisionOutcome)
                collisionPreserved = (try? String(contentsOf: takenURL, encoding: .utf8)) == "ORIGINAL"

                let staleURL = saveDir.appendingPathComponent("stale.txt")
                let staleOutcome = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: historyStore,
                    liveSnapshot: nil, checkedAt: nil, format: .text) {
                        await historyStore.clearAll()
                        return staleURL
                    }
                saveOutcomes["stale"] = String(describing: staleOutcome)
                staleFileAbsent = !FileManager.default.fileExists(atPath: staleURL.path)
                filesAfterSave = (try? FileManager.default.contentsOfDirectory(atPath: saveDir.path).sorted()) ?? []
            } catch {
                saveOutcomes["error"] = "\(error)"
            }

            let probePasteboard = NSPasteboard(name: NSPasteboard.Name("receipt-probe-\(ProcessInfo.processInfo.processIdentifier)"))
            let copyOK = DropRecipeReceiptIO.copy(textContent, pasteboard: probePasteboard)
            let pasteboardMatch = probePasteboard.string(forType: .string) == textContent
            let afterHashes = watchedFiles.reduce(into: [String: String]()) { $0[$1.path] = sha256Hex((try? Data(contentsOf: $1)) ?? Data()) }
            let sourcesUnchanged = beforeHashes == afterHashes

            return writeReceiptReport([
                "outcome": "verified",
                "batchID": batch.id.uuidString,
                "isCurrent": currentBefore,
                "renderFSChecks": renderFSChecks,
                "inspectFSChecks": inspectFSChecks,
                "textSHA256": textHash, "csvSHA256": csvHash,
                "seedTextSHA256": seedReport["textSHA256"] as? String ?? "",
                "seedCSVSHA256": seedReport["csvSHA256"] as? String ?? "",
                "textHashMatch": textHash == (seedReport["textSHA256"] as? String ?? ""),
                "csvHashMatch": csvHash == (seedReport["csvSHA256"] as? String ?? ""),
                "verification": [
                    "keep-web.jpg": verification(ofOutput: "keep-web.jpg") ?? "absent",
                    "gone-web.jpg": verification(ofOutput: "gone-web.jpg") ?? "absent",
                    "swap-renamed.jpg": verification(ofOutput: "swap-renamed.jpg") ?? "absent",
                    "fail.png": verification(ofSource: "fail.png") ?? "absent",
                    "pending.png": verification(ofSource: "pending.png") ?? "absent",
                ],
                "saveOutcomes": saveOutcomes,
                "savedTextBytesMatch": textBytesMatch,
                "savedCSVBytesMatch": csvBytesMatch,
                "collisionPreserved": collisionPreserved,
                "staleFileAbsent": staleFileAbsent,
                "requestCurrentAfterClear": request.isCurrent(in: historyStore),
                "filesAfterSave": filesAfterSave,
                "copyOK": copyOK, "pasteboardMatch": pasteboardMatch,
                "sourcesUnchanged": sourcesUnchanged,
                "textMarkers": textContent.contains("status=interrupted")
                    && textContent.contains("completed=3") && textContent.contains("rows_begin")
                    && textContent.contains("rows_end") && textContent.contains("warning_files_not_checked="),
                "csvMarkers": csvContent.hasPrefix("record_type,key,value,source,output,outcome,detail,renamed,count,verification\n")
                    && csvContent.contains("\"unapproved\"") && csvContent.contains("not_in_part"),
            ])
        }

        if phase == "basket-roundtrip-seed" || phase == "basket-roundtrip-first" || phase == "basket-roundtrip-resume" {
            func writeRoundReport(_ fields: [String: Any]) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("\(phase).json"), options: .atomic)) != nil else { return 91 }
                return 0
            }
            func writePNG(_ url: URL) throws {
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url, options: .atomic)
            }
            let marker = root.appendingPathComponent("basket-roundtrip-seeded")
            let defaults = recipeStore.defaultsDomain
            let key0 = BasketSlots.storeKey(forSlot: 0)
            let key1 = BasketSlots.storeKey(forSlot: 1)
            let key2 = BasketSlots.storeKey(forSlot: 2)
            let roundSrc = root.appendingPathComponent("RoundSources", isDirectory: true)
            let roundDest = root.appendingPathComponent("RoundExport", isDirectory: true)

            if !FileManager.default.fileExists(atPath: marker.path) {
                guard phase == "basket-roundtrip-seed" else { return 92 }
                guard (try? FileManager.default.createDirectory(at: roundSrc, withIntermediateDirectories: true)) != nil else { return 92 }
                guard (try? FileManager.default.createDirectory(at: roundDest, withIntermediateDirectories: true)) != nil else { return 92 }
                var ready: [URL] = []
                for index in 0..<501 {
                    let url = roundSrc.appendingPathComponent(String(format: "round-%03d.png", index))
                    guard (try? writePNG(url)) != nil else { return 92 }
                    ready.append(url)
                }
                let note = roundSrc.appendingPathComponent("note.txt")
                guard (try? Data("skip".utf8).write(to: note, options: .atomic)) != nil else { return 92 }
                let folder = roundSrc.appendingPathComponent("Folder", isDirectory: true)
                guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return 92 }
                let pinned = roundSrc.appendingPathComponent("pinned-sibling.png")
                guard (try? writePNG(pinned)) != nil else { return 92 }
                let otherSlotFile = roundSrc.appendingPathComponent("other-slot.png")
                guard (try? writePNG(otherSlotFile)) != nil else { return 92 }
                let targetPin = roundSrc.appendingPathComponent("target-pin.png")
                guard (try? writePNG(targetPin)) != nil else { return 92 }

                // Two presets: the global selection is One, while the Basket
                // flow intentionally binds non-global Two.
                let first = recipeStore.create(name: "One", destinationPath: roundDest.path)
                var second = recipeStore.create(name: "Two", destinationPath: roundDest.path)
                second.suffix = "-two"
                recipeStore.update(second)
                recipeStore.select(first.id)

                let store0 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies0"), key: key0, copiesFolderName: "Copies0")
                store0.addIdentityTrackedDirectFiles(ready + [pinned])
                var rows = store0.items
                let readyPaths = Set(ready.map(\.path))
                for index in rows.indices {
                    if readyPaths.contains(rows[index].path) { rows[index].folderID = "round" }
                    if rows[index].path == pinned.path { rows[index].pinned = true }
                }
                rows.append(ShelfTrayStore.Item(path: note.path, folderID: "round"))
                rows.append(ShelfTrayStore.Item(path: folder.path, folderID: "round"))
                guard let rowsData = try? JSONEncoder().encode(rows),
                      let foldersData = try? JSONEncoder().encode([ShelfTrayStore.Folder(id: "round", name: "Round", path: roundSrc.path)]) else { return 92 }
                defaults.set(rowsData, forKey: key0)
                defaults.set(foldersData, forKey: ShelfTrayStore.foldersKey(forStore: key0))
                let store1 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies1"), key: key1, copiesFolderName: "Copies1")
                store1.addIdentityTrackedDirectFiles([otherSlotFile])
                let store2 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies2"), key: key2, copiesFolderName: "Copies2")
                store2.addIdentityTrackedDirectFiles([targetPin])
                if let pin = store2.items.first { store2.togglePin(id: pin.id) }
                defaults.synchronize()
                guard (try? Data("seeded".utf8).write(to: marker, options: .atomic)) != nil else { return 92 }
                return writeRoundReport(["phase": "seeded", "ready": ready.count, "slot1Count": store1.items.count])
            }

            guard phase != "basket-roundtrip-seed" else {
                return writeRoundReport(["phase": "alreadySeeded"])
            }
            let basketController = BasketController(defaults: defaults, recipeSession: session, recipesController: controller)
            let store0 = basketController.store(forSlot: 0)
            let topology = BasketSlotTopology.current(defaults: defaults)
            let globalID = recipeStore.selectedRecipe?.id
            guard let chosen = recipeStore.recipes.first(where: { $0.name == "Two" }) else { return 93 }

            if phase == "basket-roundtrip-first" {
                let members = store0.items(inFolder: "round")
                let outcome = await basketController.invokeReviewInRecipesFromBasketAction(
                    slot: 0, items: members, topology: topology,
                    scope: .folder(id: "round", name: "Round"), recipe: chosen
                ).value
                guard case .staged(let initialPlan) = outcome else { return 94 }
                guard let full = session.stagedBatch else { return 95 }
                await session.previewPart(limit: DropRecipeHistoryStore.maxReportsPerBatch, reviewing: full.id)?.value
                guard let preview = session.stagedBatch, let run = session.startRun(reviewing: preview.id) else { return 96 }
                await run.value
                guard let summary = session.phase.finishedSummary else { return 97 }
                let outputsAfterFirst = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
                await session.saveRemainingDraft(after: summary.id)
                guard case .saved(let draft) = session.draftState else { return 98 }
                // Job-receipt provenance: part 1 archives as the job root
                // (jobID nil), the saved remainder draft carries that root id,
                // and no combined receipt exists until a continuation lands.
                await historyStore.ensureLoaded()
                let archivedPart1 = historyStore.batches.first { $0.id == summary.id }
                let firstReceipt = archivedPart1.map {
                    DropRecipeBatchReceipt(batch: $0, recordSource: "archive")
                }
                let firstJobMembers = archivedPart1.flatMap {
                    DropRecipeJobReceipt.members(for: $0, in: historyStore.batches)
                }
                return writeRoundReport([
                    "initialReady": initialPlan.readyCount, "initialSkipped": initialPlan.unsupportedCount,
                    "firstReady": preview.plan.readyCount, "firstSkipped": preview.plan.unsupportedCount,
                    "completed": summary.succeededCount, "pendingAfterFirst": session.pendingPartCount,
                    "draftSaved": draft.sources.count, "outputsAfterFirstCount": outputsAfterFirst.count,
                    "firstOutput": outputsAfterFirst.first as Any, "lastFirstPartOutput": outputsAfterFirst.last as Any,
                    "startedJobs": session.startedJobCount, "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == globalID,
                    "slot1Count": basketController.store(forSlot: 1).items.count,
                    "slot2Count": basketController.store(forSlot: 2).items.count,
                    "noSecondPartAutoStart": session.startedJobCount == 1 && outputsAfterFirst.count == DropRecipeHistoryStore.maxReportsPerBatch,
                    "part1Archived": archivedPart1 != nil,
                    "part1JobIDNil": archivedPart1?.jobID == nil,
                    "draftJobIDIsPart1": draft.jobID == summary.id,
                    "firstJobMemberCount": firstJobMembers?.count ?? 0,
                    "firstReceiptUnapprovedReady": firstReceipt?.counts.unapprovedReady ?? -1,
                    "firstReceiptCompleted": firstReceipt?.counts.completed ?? -1,
                    "firstReceiptInputs": firstReceipt.map { $0.counts.inputCount ?? -1 } ?? -1,
                    "firstReceiptShowsUnapproved": firstReceipt?.content(format: .text).contains("unapproved_ready=1") == true
                ])
            }

            // Process C: relaunch, inspect/open the durable remainder, and require
            // the explicit preview ID before the final one-file part can run.
            let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            await session.ensureDraftLoaded()
            guard case .saved(let draft) = session.draftState else { return 99 }

            // Lone-root remainder handoff: part 1 sits in Recent with zero
            // continuation records — members(for:) proves no job yet — and the
            // saved draft's persisted jobID == root id is the only evidence.
            // The card path must stage the same explicit preview: one file,
            // no output, no start until the separate approval below.
            await historyStore.ensureLoaded()
            var loneRootFound = false
            var loneNoJobMembers = false
            var loneHandoffRecords = -1
            var loneIsDraft = false
            var loneCanOpen = false
            var loneStagedDraft = false
            var loneStagedCount = -1
            var loneStartedJobs = -1
            var loneArchiveUnchanged = false
            var loneOutputsUnchanged = false
            var loneDraftStillSaved = false
            var loneForeignEmpty = false
            var loneForeignReason = "skipped"
            if let loneRootID = draft.jobID,
               let loneRootBatch = historyStore.batches.first(where: { $0.id == loneRootID }) {
                loneRootFound = true
                loneNoJobMembers = DropRecipeJobReceipt.members(for: loneRootBatch, in: historyStore.batches) == nil
                if let loneHandoff = session.recentRemainderHandoff(for: loneRootBatch, in: historyStore.batches) {
                    loneHandoffRecords = loneHandoff.records.count
                    if case .draft(let proven) = loneHandoff.records.first {
                        loneIsDraft = true
                        loneCanOpen = session.canOpenDraft
                        let archiveBefore = historyStore.batches.count
                        let outputsBefore = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted())?.count ?? -1
                        await session.openDraft(proven)
                        loneStagedDraft = session.stagedBatch?.origin.draft == draft
                        loneStagedCount = session.stagedBatch?.inputs.count ?? -1
                        loneStartedJobs = session.startedJobCount
                        loneArchiveUnchanged = historyStore.batches.count == archiveBefore
                        loneDraftStillSaved = session.draftState == .saved(draft)
                        let outputsAfter = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted())?.count ?? -1
                        loneOutputsUnchanged = outputsBefore >= 0 && outputsAfter == outputsBefore
                    }
                    let foreignHandoff = session.jobRemainderHandoff(rootID: UUID())
                    loneForeignEmpty = foreignHandoff.records.isEmpty
                    switch foreignHandoff.unavailable {
                    case .checking?: loneForeignReason = "checking"
                    case .none?: loneForeignReason = "none"
                    case .unproven?: loneForeignReason = "unproven"
                    case .otherJob?: loneForeignReason = "otherJob"
                    case nil: loneForeignReason = "nil"
                    }
                }
            }
            await session.openDraft(draft)
            guard let finalPreview = session.stagedBatch else { return 100 }
            let outputsBeforeConfirm = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
            let startedBeforeConfirm = session.startedJobCount
            let unapprovedStart = session.startRun() == nil
            guard let confirm = session.startRun(reviewing: finalPreview.id) else { return 101 }
            await confirm.value
            guard let finalSummary = session.phase.finishedSummary else { return 102 }
            let finalOutputs = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []

            // Find the final verified export in Recent and add only that output
            // to explicit Basket 3 through the existing verified-output path.
            await historyStore.ensureLoaded()
            var selection: DropRecipeRecentOutputSelection?
            for batch in historyStore.batches {
                if let report = batch.reports.first(where: { $0.sourceName == "round-500.png" }),
                   case .succeeded = report.status {
                    selection = DropRecipeRecentOutputSelection(batch: batch, report: report, archiveRevision: historyStore.archiveRevision)
                }
            }
            guard let selection else { return 103 }
            let addTopology = BasketSlotTopology.current(defaults: defaults)
            let addResult = await BasketDelivery.addVerifiedOutputs(
                selections: [selection], historyStore: historyStore,
                destination: .slot(2, topology: addTopology), defaults: defaults
            )
            let slot2Rows = BasketDelivery.persistedItems(slot: 2, in: defaults)

            // Combined job receipt: the archived parts prove one user-approved
            // multipart job through persisted jobID linkage only. An unrelated
            // batch carrying the same recipe snapshot is merged into the archive
            // file and reloaded through the real decode path to prove it can
            // never join the job.
            var jobFields: [String: Any] = [:]
            var slot1CountBeforeScopeAdds = -1
            if let rootID = finalSummary.jobID,
               let rootBatch = historyStore.batches.first(where: { $0.id == rootID }),
               let partBatch = historyStore.batches.first(where: { $0.id == finalSummary.id }),
               partBatch.jobID == rootID, rootBatch.jobID == nil,
               let jobMembers = DropRecipeJobReceipt.members(for: partBatch, in: historyStore.batches) {
                let job = DropRecipeJobReceipt(members: jobMembers, recordSource: "archive")
                let jobText = job.content(format: .text)
                _ = job.content(format: .csv)
                let renderProbeBox = FSProbeCounter()
                DropRecipeFS.setAccessProbe { _ in renderProbeBox.increment() }
                _ = DropRecipeJobReceipt(members: jobMembers).content(format: .text)
                _ = DropRecipeJobReceipt(members: jobMembers).content(format: .csv)
                DropRecipeFS.setAccessProbe(nil)
                let renderProbe = renderProbeBox.value

                // Explicit check is the only file scan and covers every part.
                var snapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot] = [:]
                for member in jobMembers {
                    snapshots[member.id] = await Task.detached(priority: .userInitiated) {
                        DropRecipeHistoryVerification.inspectBatch(member)
                    }.value
                }
                let checkedJob = DropRecipeJobReceipt(members: jobMembers, liveSnapshots: snapshots,
                                                      checkedAt: Date(), recordSource: "archive")
                let checkedText = checkedJob.content(format: .text)

                // Unrelated same-recipe batch: identical recipe snapshot, no
                // jobID, and a source name identical to a real part-1 file so
                // scoped search must prove it can never join the job.
                // Written into the archive file, then reloaded fresh.
                let unrelatedReport = DropRecipeItemReport(
                    id: UUID(),
                    sourceURL: roundSrc.appendingPathComponent("unrelated.png"),
                    sourceName: "round-000.png",
                    sourceIdentity: nil, outputIdentity: nil,
                    status: .succeeded(outputURL: roundDest.appendingPathComponent("unrelated-two.jpg"),
                                       width: 16, height: 16)
                )
                let unrelated = DropRecipeBatchRecord(
                    id: UUID(), finishedAt: Date(), recipe: rootBatch.recipe,
                    reports: [unrelatedReport], wasCancelled: false, completionState: .completed,
                    destinationIdentity: rootBatch.destinationIdentity, inputCount: 1, jobID: nil
                )
                var merged = historyStore.batches + [unrelated]
                merged.sort { $0.finishedAt > $1.finishedAt }
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.sortedKeys]
                let archiveWriteOK = (try? encoder.encode(DropRecipeHistoryStorage.Envelope(
                    schemaVersion: DropRecipeHistoryStore.currentSchemaVersion, batches: merged
                )).write(to: historyStore.fileURL, options: .atomic)) != nil
                let receiptStore = DropRecipeHistoryStore(fileURL: historyStore.fileURL)
                await receiptStore.ensureLoaded()
                let reloadedCount = receiptStore.batches.count
                let reloadedMembers = DropRecipeJobReceipt.members(for: partBatch, in: receiptStore.batches)
                let reloadedJob = reloadedMembers.map {
                    DropRecipeJobReceipt(members: $0, recordSource: "archive")
                }
                let request = reloadedMembers.map {
                    DropRecipeReceiptRequest.job(root: $0[0], members: Array($0.dropFirst()),
                                                 revision: receiptStore.archiveRevision)
                }
                let expectedJobText = reloadedJob?.content(format: .text)
                let expectedJobCSV = reloadedJob?.content(format: .csv)

                // Job-results scope: the same proven jobID linkage opens a
                // deliberate scoped view over exactly the archived parts.
                // Membership, browse and search stay snapshot-only; the
                // unrelated same-name batch can never join. Selections are
                // explicit picks — one verified output per distinct part —
                // and every file is re-verified at the Basket boundary.
                var openedScope: DropRecipeJobResultsScope?
                var scopeSelections: [DropRecipeRecentOutputSelection] = []
                var scopeBrowseTotal = -1
                var scopeGlobalBrowseTotal = -1
                var scopeSameNameScoped = -1
                var scopeSameNameGlobal = -1
                var scopeUnrelatedScoped = -1
                var scopeUnrelatedGlobal = -1
                var scopeFSChecks = -1
                var scopeForeignRefused = false
                var scopeRootRemovedInvalidates = false
                var scopeAddReport: BasketVerifiedOutputAdditionReport?
                var scopeDedupReport: BasketVerifiedOutputAdditionReport?
                var scopeChangedReport: BasketVerifiedOutputAdditionReport?
                var scopeInPlaceEditedReport: BasketVerifiedOutputAdditionReport?
                var scopeInPlaceReReviewedReport: BasketVerifiedOutputAdditionReport?
                // Slot 1 stays untouched by the main flow; only the explicit
                // scoped selection below may add to it.
                slot1CountBeforeScopeAdds = basketController.store(forSlot: 1).items.count
                if let scope = DropRecipeJobResultsScope.open(for: partBatch, in: receiptStore.batches) {
                    openedScope = scope
                    scopeForeignRefused = DropRecipeJobResultsScope.open(for: unrelated, in: receiptStore.batches) == nil
                    let withoutRoot = receiptStore.batches.filter { $0.id != rootID }
                    scopeRootRemovedInvalidates = scope.resolve(in: withoutRoot) == nil
                    let fsProbeBox = FSProbeCounter()
                    DropRecipeFS.setAccessProbe { _ in fsProbeBox.increment() }
                    let scopeSnapshot = DropRecipeRecentSearchSnapshot(batches: scope.members)
                    let globalSnapshot = DropRecipeRecentSearchSnapshot(batches: receiptStore.batches)
                    scopeBrowseTotal = scopeSnapshot.browse().totalMatchCount
                    scopeGlobalBrowseTotal = globalSnapshot.browse().totalMatchCount
                    scopeSameNameScoped = scopeSnapshot.search(query: "round-000").totalMatchCount
                    scopeSameNameGlobal = globalSnapshot.search(query: "round-000").totalMatchCount
                    scopeUnrelatedScoped = scopeSnapshot.search(query: "unrelated").totalMatchCount
                    scopeUnrelatedGlobal = globalSnapshot.search(query: "unrelated").totalMatchCount
                    DropRecipeFS.setAccessProbe(nil)
                    scopeFSChecks = fsProbeBox.value

                    func pick(_ member: DropRecipeBatchRecord, named sourceName: String,
                              revision: Int) -> DropRecipeRecentOutputSelection? {
                        guard let report = member.reports.first(where: { $0.sourceName == sourceName }),
                              case .succeeded = report.status else { return nil }
                        return DropRecipeRecentOutputSelection(batch: member, report: report,
                                                                archiveRevision: revision)
                    }
                    let revision = receiptStore.archiveRevision
                    if let firstPick = pick(scope.members[0], named: "round-001.png", revision: revision),
                       let secondPick = pick(scope.members[1], named: "round-500.png", revision: revision) {
                        scopeSelections = [firstPick, secondPick]
                        let scopeTopology = BasketSlotTopology.current(defaults: defaults)
                        scopeAddReport = await BasketDelivery.addVerifiedOutputs(
                            selections: scopeSelections, historyStore: receiptStore,
                            destination: .slot(1, topology: scopeTopology), defaults: defaults)
                        scopeDedupReport = await BasketDelivery.addVerifiedOutputs(
                            selections: scopeSelections, historyStore: receiptStore,
                            destination: .slot(1, topology: scopeTopology), defaults: defaults)
                        // A tampered output file must be refused at the boundary.
                        if let changedPick = pick(scope.members[0], named: "round-002.png", revision: revision),
                           case .succeeded(let changedURL, _, _) = changedPick.report.status {
                            try? Data("tampered".utf8).write(to: changedURL, options: .atomic)
                            scopeChangedReport = await BasketDelivery.addVerifiedOutputs(
                                selections: [changedPick], historyStore: receiptStore,
                                destination: .slot(1, topology: scopeTopology), defaults: defaults)
                        }
                        // An ordinary editor rewriting in place keeps volume and
                        // file number, so stable identity alone cannot refuse it.
                        // The review signet must; a fresh review of the edited
                        // content then parks exactly once without duplicating.
                        var inPlaceCandidate: DropRecipeRecentOutputSelection?
                        for member in scope.members {
                            for report in member.reports
                            where report.sourceName != "round-001.png" && report.sourceName != "round-002.png"
                                 && report.sourceName != "round-500.png" && report.sourceName.hasPrefix("round-") {
                                if case .succeeded = report.status {
                                    inPlaceCandidate = DropRecipeRecentOutputSelection(batch: member, report: report,
                                                                                       archiveRevision: revision)
                                    break
                                }
                            }
                            if inPlaceCandidate != nil { break }
                        }
                        if let inPlaceBase = inPlaceCandidate,
                           case .succeeded(let editURL, _, _) = inPlaceBase.report.status {
                            let reviewed = inPlaceBase.withCapturedSignet()
                            if let handle = try? FileHandle(forWritingTo: editURL) {
                                try? handle.truncate(atOffset: 0)
                                try? handle.write(contentsOf: Data("edited-in-place".utf8))
                                try? handle.close()
                            }
                            scopeInPlaceEditedReport = await BasketDelivery.addVerifiedOutputs(
                                selections: [reviewed], historyStore: receiptStore,
                                destination: .slot(1, topology: scopeTopology), defaults: defaults)
                            let reReviewed = inPlaceBase.withCapturedSignet()
                            scopeInPlaceReReviewedReport = await BasketDelivery.addVerifiedOutputs(
                                selections: [reReviewed], historyStore: receiptStore,
                                destination: .slot(1, topology: scopeTopology), defaults: defaults)
                        }
                    }
                }

                // Scoped "Review saved remainder" handoff: with the two-part
                // job proven in the archive, a durable draft carrying the
                // persisted root id resolves as this job's saved remainder —
                // read through a fresh session exactly like a relaunch — and
                // staging it still produces no output until a separate
                // explicit confirm. Foreign roots never resolve it.
                var remainderRecordCount = -1
                var remainderIsDraft = false
                var remainderPending = -1
                var remainderForeignEmpty = false
                var remainderForeignReason = "skipped"
                var remainderCanOpen = false
                var remainderStagedDraft = false
                var remainderStartedJobs = -1
                var remainderArchiveUnchanged = false
                var remainderDraftStillSaved = false
                var remainderSession: DropRecipeSession?
                var remainderAfterClearSameJob = false
                var remainderDraftIndex = -1
                if openedScope != nil,
                   case .absent = session.draftState,
                   let remainderDraft = try? await historyStore.storage.saveDraft(
                       recipe: rootBatch.recipe,
                       destinationIdentity: FileIdentity.current(for: roundDest),
                       inputs: DropRecipeInput.stage([roundSrc.appendingPathComponent("pinned-sibling.png")]),
                       limit: 1, jobID: rootID, jobPartIndex: 3, replacing: nil) {
                    remainderDraftIndex = remainderDraft.jobPartIndex ?? -1
                    let relaunch = DropRecipeSession(store: session.store, historyStore: historyStore,
                                                     revealOutputs: { _ in })
                    remainderSession = relaunch
                    await relaunch.ensureDraftLoaded()
                    let handoff = relaunch.jobRemainderHandoff(rootID: rootID)
                    remainderRecordCount = handoff.records.count
                    if case .draft(let proven) = handoff.records.first {
                        remainderIsDraft = proven == remainderDraft
                        remainderPending = proven.sources.count
                        remainderCanOpen = relaunch.canOpenDraft
                        let archiveBeforeHandoff = historyStore.batches.count
                        await relaunch.openDraft(proven)
                        remainderStagedDraft = relaunch.stagedBatch?.origin.draft == remainderDraft
                        remainderStartedJobs = relaunch.startedJobCount
                        remainderArchiveUnchanged = historyStore.batches.count == archiveBeforeHandoff
                        remainderDraftStillSaved = relaunch.draftState == .saved(remainderDraft)
                    }
                    let foreign = relaunch.jobRemainderHandoff(rootID: unrelated.id)
                    remainderForeignEmpty = foreign.records.isEmpty
                    switch foreign.unavailable {
                    case .checking?: remainderForeignReason = "checking"
                    case .none?: remainderForeignReason = "none"
                    case .unproven?: remainderForeignReason = "unproven"
                    case .otherJob?: remainderForeignReason = "otherJob"
                    case nil: remainderForeignReason = "nil"
                    }
                }

                var saveOutcomes: [String] = []
                if let request, let expectedJobText {
                    let savedText = root.appendingPathComponent("job-receipt.txt")
                    let written = await DropRecipeReceiptExporter.save(
                        request: request, historyStore: receiptStore, liveSnapshot: nil,
                        jobLiveSnapshots: nil, checkedAt: nil, format: .text) { savedText }
                    if case .written = written {
                        let bytes = try? String(contentsOf: savedText, encoding: .utf8)
                        saveOutcomes.append(bytes == expectedJobText ? "text_written_match" : "text_written_mismatch")
                    } else { saveOutcomes.append("text_\(written)") }
                    let savedCSV = root.appendingPathComponent("job-receipt.csv")
                    let writtenCSV = await DropRecipeReceiptExporter.save(
                        request: request, historyStore: receiptStore, liveSnapshot: nil,
                        jobLiveSnapshots: nil, checkedAt: nil, format: .csv) { savedCSV }
                    if case .written = writtenCSV {
                        let bytes = try? String(contentsOf: savedCSV, encoding: .utf8)
                        saveOutcomes.append(bytes == expectedJobCSV ? "csv_written_match" : "csv_written_mismatch")
                    } else { saveOutcomes.append("csv_\(writtenCSV)") }
                    let taken = root.appendingPathComponent("job-taken.txt")
                    try? "ORIGINAL".write(to: taken, atomically: true, encoding: .utf8)
                    let collision = await DropRecipeReceiptExporter.save(
                        request: request, historyStore: receiptStore, liveSnapshot: nil,
                        jobLiveSnapshots: nil, checkedAt: nil, format: .text) { taken }
                    saveOutcomes.append(collision == .collision ? "collision" : "collision_\(collision)")
                    let preserved = (try? String(contentsOf: taken, encoding: .utf8)) == "ORIGINAL"
                    saveOutcomes.append(preserved ? "collision_preserved" : "collision_overwritten")
                    let cancelled = await DropRecipeReceiptExporter.save(
                        request: request, historyStore: receiptStore, liveSnapshot: nil,
                        jobLiveSnapshots: nil, checkedAt: nil, format: .text) { nil }
                    saveOutcomes.append(cancelled == .cancelled ? "cancelled" : "cancelled_\(cancelled)")
                    let staleURL = root.appendingPathComponent("job-stale.txt")
                    let stale = await DropRecipeReceiptExporter.save(
                        request: request, historyStore: receiptStore, liveSnapshot: nil,
                        jobLiveSnapshots: nil, checkedAt: nil, format: .text) {
                            await receiptStore.clearAll()
                            return staleURL
                        }
                    saveOutcomes.append(stale == .stale ? "stale" : "stale_\(stale)")
                    saveOutcomes.append(FileManager.default.fileExists(atPath: staleURL.path) ? "stale_wrote" : "stale_clean")
                }

                // The stale-save probe cleared the fixture archive above. The
                // same pinned scope selections must now fail closed at the
                // Basket boundary — changed, never added, no fallback — and
                // the opened scope itself must invalidate rather than drift.
                var scopeStaleReport: BasketVerifiedOutputAdditionReport?
                var scopeInvalidAfterClear = false
                if !scopeSelections.isEmpty {
                    scopeStaleReport = await BasketDelivery.addVerifiedOutputs(
                        selections: scopeSelections, historyStore: receiptStore,
                        destination: .slot(1, topology: BasketSlotTopology.current(defaults: defaults)),
                        defaults: defaults)
                    scopeInvalidAfterClear = openedScope?.resolve(in: receiptStore.batches) == nil
                }
                // The cleared archive invalidates the opened scope, but the
                // durable draft remains bound to its proven job — it never
                // drifts to another job and the dead scope hides it anyway.
                if let remainderSession {
                    remainderAfterClearSameJob = remainderSession.jobRemainderHandoff(rootID: rootID).records.count == 1
                }
                let scopeSlot1Rows = BasketDelivery.persistedItems(slot: 1, in: defaults)
                let scopeSlot2Rows = BasketDelivery.persistedItems(slot: 2, in: defaults)
                let destAfterReceipt = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
                jobFields = [
                    "reloadedJobStatus": reloadedJob?.status ?? "none",
                    "reloadedJobUnapproved": reloadedJob?.counts.unapprovedReady ?? -1,
                    "reloadedPartStates": reloadedMembers?.map { $0.completionState.rawValue }.joined(separator: ",") ?? "",
                    "jobRootID": rootID.uuidString,
                    "jobPartCount": job.partCount,
                    "jobStatus": job.status,
                    "jobInputs": job.counts.inputCount ?? -1,
                    "jobCompleted": job.counts.completed,
                    "jobFailed": job.counts.failed,
                    "jobUnapprovedReady": job.counts.unapprovedReady ?? -1,
                    "jobCoverageProven": job.coverageProven,
                    "jobMissingParts": job.missingPartIndices.map {
                        $0.isEmpty ? "none" : $0.map(String.init).joined(separator: ",")
                    } ?? "unknown",
                    "jobRecordedReports": job.counts.recordedReports,
                    "part2JobIDIsRoot": partBatch.jobID == rootID,
                    "part1JobIDNil": rootBatch.jobID == nil,
                    "part2JobPartIndex": partBatch.jobPartIndex ?? -1,
                    "remainderDraftPartIndex": remainderDraftIndex,
                    "receiptFSChecksDuringRender": renderProbe,
                    "checkedScope": checkedText.contains("verification_scope=explicit_user_check") ? "explicit_user_check" : "none",
                    "unrelatedArchiveWriteOK": archiveWriteOK,
                    "reloadedArchiveCount": reloadedCount,
                    "reloadedJobMemberCount": reloadedMembers?.count ?? 0,
                    "unrelatedExcluded": reloadedMembers?.count == 2,
                    "scopeOpened": openedScope != nil,
                    "scopeMemberCount": openedScope?.members.count ?? 0,
                    "scopeRootIsJobRoot": openedScope?.rootID == rootID,
                    "scopeUnrelatedExcluded": openedScope.map { !$0.members.contains { $0.id == unrelated.id } } ?? false,
                    "scopeBrowseTotal": scopeBrowseTotal,
                    "scopeGlobalBrowseTotal": scopeGlobalBrowseTotal,
                    "scopeSameNameScoped": scopeSameNameScoped,
                    "scopeSameNameGlobal": scopeSameNameGlobal,
                    "scopeUnrelatedScoped": scopeUnrelatedScoped,
                    "scopeUnrelatedGlobal": scopeUnrelatedGlobal,
                    "scopeFSChecks": scopeFSChecks,
                    "scopeForeignRefused": scopeForeignRefused,
                    "scopeRootRemovedInvalidates": scopeRootRemovedInvalidates,
                    "scopeSelections": scopeSelections.count,
                    "scopeAddRequested": scopeAddReport?.requestedCount ?? -1,
                    "scopeAddAdded": scopeAddReport?.addedCount ?? -1,
                    "scopeAddAlreadyPresent": scopeAddReport?.alreadyPresentCount ?? -1,
                    "scopeAddMissing": scopeAddReport?.missingCount ?? -1,
                    "scopeAddChanged": scopeAddReport?.changedCount ?? -1,
                    "scopeAddSlot": scopeAddReport?.slot ?? -2,
                    "scopeDedupAdded": scopeDedupReport?.addedCount ?? -1,
                    "scopeDedupAlreadyPresent": scopeDedupReport?.alreadyPresentCount ?? -1,
                    "scopeChangedAdded": scopeChangedReport?.addedCount ?? -1,
                    "scopeChangedChanged": scopeChangedReport?.changedCount ?? -1,
                    "scopeStaleAdded": scopeStaleReport?.addedCount ?? -1,
                    "scopeStaleChanged": scopeStaleReport?.changedCount ?? -1,
                    "scopeInPlaceAdded": scopeInPlaceEditedReport?.addedCount ?? -1,
                    "scopeInPlaceChanged": scopeInPlaceEditedReport?.changedCount ?? -1,
                    "scopeInPlaceReAdded": scopeInPlaceReReviewedReport?.addedCount ?? -1,
                    "scopeInPlaceReAlreadyPresent": scopeInPlaceReReviewedReport?.alreadyPresentCount ?? -1,
                    "scopeInvalidAfterClear": scopeInvalidAfterClear,
                    "remainderRecordCount": remainderRecordCount,
                    "remainderIsDraft": remainderIsDraft,
                    "remainderPending": remainderPending,
                    "remainderForeignEmpty": remainderForeignEmpty,
                    "remainderForeignReason": remainderForeignReason,
                    "remainderCanOpen": remainderCanOpen,
                    "remainderStagedDraft": remainderStagedDraft,
                    "remainderStartedJobs": remainderStartedJobs,
                    "remainderArchiveUnchanged": remainderArchiveUnchanged,
                    "remainderDraftStillSaved": remainderDraftStillSaved,
                    "remainderAfterClearSameJob": remainderAfterClearSameJob,
                    "scopeSlot1Count": scopeSlot1Rows.count,
                    "scopeSlot1HasRound001": scopeSlot1Rows.contains { $0.path.hasSuffix("round-001-two.jpg") },
                    "scopeSlot2PinnedPreserved": scopeSlot2Rows.contains { $0.pinned },
                    "jobTextHas501": jobText.contains("completed=501"),
                    "jobTextHasMarkers": jobText.contains("droppy_job_receipt=1") && jobText.contains("job_status=complete"),
                    "saveOutcomes": saveOutcomes,
                    "destUnchangedByReceipt": destAfterReceipt == finalOutputs
                ]
            } else {
                jobFields = ["jobEvidence": "unresolved"]
            }
            var report: [String: Any] = [
                "draftPending": draft.sources.count, "finalReady": finalPreview.plan.readyCount,
                "outputsBeforeConfirm": outputsBeforeConfirm.count, "startedBeforeConfirm": startedBeforeConfirm,
                "unapprovedStartRefused": unapprovedStart,
                "loneRootFound": loneRootFound, "loneNoJobMembers": loneNoJobMembers,
                "loneHandoffRecords": loneHandoffRecords, "loneIsDraft": loneIsDraft,
                "loneCanOpen": loneCanOpen, "loneStagedDraft": loneStagedDraft,
                "loneStagedCount": loneStagedCount, "loneStartedJobs": loneStartedJobs,
                "loneArchiveUnchanged": loneArchiveUnchanged, "loneOutputsUnchanged": loneOutputsUnchanged,
                "loneDraftStillSaved": loneDraftStillSaved,
                "loneForeignEmpty": loneForeignEmpty, "loneForeignReason": loneForeignReason,
                "finalCompleted": finalSummary.succeededCount, "finalOutputCount": finalOutputs.count,
                "menuFSChecks": menuFSChecks, "startedJobs": session.startedJobCount,
                "addAdded": addResult.addedCount, "addAlreadyPresent": addResult.alreadyPresentCount,
                "addChanged": addResult.changedCount, "addSlot": addResult.slot,
                "slot2Count": slot2Rows.count, "slot2PinnedCount": slot2Rows.filter(\.pinned).count,
                "slot2Paths": slot2Rows.map(\.path), "slot1Count": slot1CountBeforeScopeAdds,
                "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == globalID
            ]
            report.merge(jobFields) { _, new in new }
            return writeRoundReport(report)
        }

        if phase.hasPrefix("filetray-draft-") {
            func writeFileTrayReport(_ fields: [String: Any], name: String) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("\(name).json"), options: .atomic)) != nil else { return 66 }
                return 0
            }
            func sha256Hex(_ url: URL) -> String? {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            }
            func openSavedFileTrayDraft() async -> DropRecipeSession.StagedBatch? {
                await session.ensureDraftLoaded()
                guard case .saved(let draft) = session.draftState else { return nil }
                await session.openDraft(draft)
                return session.stagedBatch
            }
            let boardName = NSPasteboard.Name("DropRecipeFileTrayProbe.\(ProcessInfo.processInfo.processIdentifier)")
            let clipboard = ClipboardService(startMonitoring: false, defaults: recipeStore.defaultsDomain,
                                             pasteboard: NSPasteboard(name: boardName),
                                             imagesDirectory: root.appendingPathComponent("ClipImages", isDirectory: true))

            if phase == "filetray-draft-save" {
                let files = ((try? FileManager.default.contentsOfDirectory(at: srcA, includingPropertiesForKeys: nil)) ?? [])
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                guard files.count == 3 else { return 62 }
                session.updateSelected { $0.destinationPath = dest.path }
                guard let recipe = session.selectedRecipe else { return 63 }
                clipboard.addFiles(files)
                let items = clipboard.items
                guard items.count == 3 else { return 64 }
                // Deliberately exercise a non-filesystem order: second, first,
                // then the unsupported text row. The draft must keep exactly this.
                let expected = [items[1], items[0], items[2]]
                let outcome = await session.reviewFileTrayItems(clipboard: clipboard, expectedItems: expected, recipe: recipe)
                guard case .staged = outcome, let preview = session.stagedBatch else { return 65 }
                let save = await session.saveStagedBatchAsDraft(reviewing: preview.id)
                guard case .saved(let draft) = save else { return 66 }
                let outputs = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
                return writeFileTrayReport([
                    "purpose": draft.purpose == .stagedSelection ? "stagedSelection" : "wrong",
                    "limit": draft.limit ?? -1,
                    "order": draft.sources.map { URL(fileURLWithPath: $0.path).lastPathComponent },
                    "ids": draft.sources.map(\.id.uuidString),
                    "identitiesStable": draft.sources.allSatisfy { FileIdentity.isStable($0.identity) },
                    "recipeMatches": draft.recipe == recipe,
                    "destinationMatches": draft.recipe?.destinationURL?.standardizedFileURL.path == dest.standardizedFileURL.path,
                    "stagedClosed": session.stagedBatch == nil,
                    "startedJobs": session.startedJobCount,
                    "outputsBeforeApproval": outputs
                ], name: phase)
            }

            if phase == "filetray-draft-resume" {
                guard let prior = try? JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("filetray-draft-save.json"))) as? [String: Any],
                      let preview = await openSavedFileTrayDraft(),
                      case .saved(let draft) = session.draftState else { return 67 }
                let outputsBefore = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
                let orderedNames = preview.inputs.map(\.url.lastPathComponent)
                let exact = orderedNames == prior["order"] as? [String]
                    && preview.inputs.map(\.id.uuidString) == prior["ids"] as? [String]
                    && preview.inputs.map(\.capturedIdentity) == draft.sources.map { Optional($0.identity) }
                let startedBefore = session.startedJobCount
                guard exact, startedBefore == 0, let run = session.startRun(reviewing: preview.id) else { return 68 }
                await run.value
                let summary = session.phase.finishedSummary
                let outputsAfter = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
                return writeFileTrayReport([
                    "exactOrderIdentity": true,
                    "originIsSavedDraft": preview.origin.draft == draft,
                    "recipeMatchesDraft": preview.approvedRecipe == draft.recipe,
                    "outputsBeforeApproval": outputsBefore,
                    "startedBeforeApproval": startedBefore,
                    "completed": summary?.succeededCount ?? -1,
                    "skipped": summary?.skippedCount ?? -1,
                    "cancelled": summary?.cancelledCount ?? -1,
                    "unconfirmed": summary?.unconfirmedCount ?? -1,
                    "notAttempted": summary?.notAttemptedCount ?? -1,
                    "resultKind": summary.map { String(describing: DropRecipeResultKind(summary: $0)) } ?? "missing",
                    "draftConsumed": session.draftState == .absent,
                    "outputsAfterApproval": outputsAfter
                ], name: phase)
            }

            if phase == "filetray-draft-kill-after-publish" {
                guard let preview = await openSavedFileTrayDraft(),
                      let run = session.startRun(reviewing: preview.id, afterPublishBeforeReceipt: { _, _ in
                          Darwin._exit(0)
                      }) else { return 69 }
                await run.value
                return 70
            }

            if phase == "filetray-draft-inspect" {
                await session.ensureDraftLoaded()
                await historyStore.ensureLoaded()
                guard let interrupted = historyStore.batches.first(where: { $0.completionState == .interrupted }) else { return 71 }
                let firstOutput = dest.appendingPathComponent(DropRecipePlanner.outputStem(for: interrupted.reports[0].sourceURL, suffix: interrupted.recipe.suffix) + "." + interrupted.recipe.outputFormat.fileExtension)
                let firstHashBefore = sha256Hex(firstOutput)
                let outputsBefore = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
                let preparation = session.prepareRunRemaining(for: interrupted)
                guard case .staged = preparation, let preview = session.stagedBatch else { return 72 }
                let linked = preview.jobID == interrupted.id && preview.jobPartIndex == 2
                let stagedNames = preview.inputs.map(\.url.lastPathComponent)
                let startedBefore = session.startedJobCount
                guard linked, startedBefore == 0, let run = session.startRun(reviewing: preview.id) else { return 73 }
                await run.value
                let summary = session.phase.finishedSummary
                let outputsAfter = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
                let reloaded = DropRecipeHistoryStore(fileURL: historyStore.fileURL)
                await reloaded.ensureLoaded()
                let rootRecord = reloaded.batches.first(where: { $0.id == interrupted.id })
                let members = rootRecord.flatMap { DropRecipeJobReceipt.members(for: $0, in: reloaded.batches) }
                return writeFileTrayReport([
                    "interruptedID": interrupted.id.uuidString,
                    "unconfirmedNames": interrupted.reports.filter { $0.status == .unconfirmed }.map(\.sourceName),
                    "notAttemptedNames": interrupted.reports.filter { $0.status == .notAttempted }.map(\.sourceName),
                    "outputsBeforeResume": outputsBefore,
                    "firstOutputHashBefore": firstHashBefore as Any,
                    "resumeJobLinked": linked,
                    "resumePartIndex": preview.jobPartIndex ?? -1,
                    "staged": stagedNames,
                    "startedBeforeApproval": startedBefore,
                    "completed": summary?.succeededCount ?? -1,
                    "summaryJobIDMatches": summary?.jobID == interrupted.id,
                    "summaryPartIndex": summary?.jobPartIndex ?? -1,
                    "memberCount": members?.count ?? -1,
                    "memberStates": members?.map(\.completionState.rawValue).joined(separator: ",") ?? "",
                    "jobStatus": members.map { DropRecipeJobReceipt(members: $0, recordSource: "probe").status } ?? "missing",
                    "outputsAfterResume": outputsAfter,
                    "firstOutputUnchanged": sha256Hex(firstOutput) != nil && sha256Hex(firstOutput) == firstHashBefore,
                    "draftConsumed": session.draftState == .absent
                ], name: phase)
            }
            return 61
        }

        if phase.hasPrefix("draft-") {
            func writeReport(_ fields: [String: Any]) -> Int32 {
                var report = fields
                report["pid"] = ProcessInfo.processInfo.processIdentifier
                report["active"] = NSApp.isActive
                guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                      (try? data.write(to: root.appendingPathComponent("\(phase).json"), options: .atomic)) != nil else { return 79 }
                return 0
            }
            if phase == "draft-save" || phase == "draft-kill-on-approval" || phase == "draft-kill-before-transfer"
                || phase == "draft-kill-after-transfer" || phase == "draft-kill-after-journal" || phase == "draft-kill-after-handoff" {
                let files = (try? FileManager.default.contentsOfDirectory(at: srcA, includingPropertiesForKeys: nil))?
                    .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
                session.updateSelected { $0.destinationPath = dest.path }
                session.stageFiles(files)
                guard let full = session.stagedBatch else { return 71 }
                let limit = phase == "draft-save" ? DropRecipeHistoryStore.maxReportsPerBatch : 1
                await session.previewPart(limit: limit, reviewing: full.id)?.value
                guard let preview = session.stagedBatch, let run = session.startRun(reviewing: preview.id) else { return 72 }
                await run.value
                guard let completed = session.phase.finishedSummary, completed.succeededCount == limit,
                      session.pendingPartCount > 0, session.draftState == nil,
                      !FileManager.default.fileExists(atPath: historyStore.storage.draftURL.path) else { return 73 }
                let t0 = ProcessInfo.processInfo.systemUptime
                await session.saveRemainingDraft(after: completed.id)
                let saveMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000
                guard case .saved(let saved) = session.draftState, session.isPendingPartSaved else { return 74 }
                if phase != "draft-save" {
                    await session.previewNextPart(after: completed.id)?.value
                    guard let next = session.stagedBatch else { return 75 }
                    let stop: @Sendable () -> Void = { Darwin._exit(0) }
                    let task = session.startRun(
                        reviewing: next.id,
                        afterArchiveCommit: phase == "draft-kill-after-handoff" ? stop : nil,
                        beforeTransferWrite: phase == "draft-kill-before-transfer" ? stop : nil,
                        afterTransferWrite: phase == "draft-kill-after-transfer" ? stop : nil,
                        afterDraftAdvance: phase == "draft-kill-on-approval" ? stop : nil,
                        afterJournalBegin: phase == "draft-kill-after-journal" ? stop : nil
                    )
                    guard let task else { return 75 }
                    await task.value
                    return 76
                }
                return writeReport(["saved": saved.sources.count, "completed": completed.succeededCount, "saveMs": saveMs])
            }
            let fsChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
            guard session.draftState == nil, !historyStore.isLoaded, session.startedJobCount == 0 else { return 77 }
            let t0 = ProcessInfo.processInfo.systemUptime
            await session.ensureDraftLoaded()
            var openedTransfer = false
            var transferPending = 0
            var transferOverlapsDraft = false
            var transferState = "absent"
            var transferBatchID: String?
            var draftPending = 0
            if case .saved(let draft) = session.draftState { draftPending = draft.sources.count }
            if case .some(.reviewable(let transfer, let overlaps)) = session.transferInspection {
                transferPending = transfer.sources.count
                if let id = transfer.batchID { transferBatchID = id.uuidString }
                transferOverlapsDraft = overlaps
                transferState = "reviewable"
                await session.openTransfer(transfer)
                openedTransfer = true
            } else if case .saved(let draft) = session.draftState {
                switch session.transferInspection {
                case .some(.owned(_, _)): transferState = "owned"
                case .some(.unverifiable(_, _)): transferState = "unverifiable"
                case .some(.unreadable): transferState = "unreadable"
                default: transferState = "absent"
                }
                await session.openDraft(draft)
            } else {
                switch session.transferInspection {
                case .some(.owned(_, _)): transferState = "owned"
                case .some(.unverifiable(_, _)): transferState = "unverifiable"
                case .some(.unreadable): transferState = "unreadable"
                default: transferState = "absent"
                }
            }
            let openMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000
            guard let preview = session.stagedBatch else { return 79 }
            if phase == "draft-kill-after-publish" {
                guard let task = session.startRun(reviewing: preview.id, afterPublishBeforeReceipt: { _, _ in
                    Darwin._exit(0)
                }) else { return 80 }
                await task.value
                return 81
            }
            let outputs = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []
            var result: [String: Any] = [
                "pending": draftPending, "transferPending": transferPending,
                "transferOverlapsDraft": transferOverlapsDraft, "transferState": transferState,
                "transferBatchID": transferBatchID as Any,
                "openedTransfer": openedTransfer,
                "staged": preview.inputs.map(\.url.lastPathComponent),
                "outputsBeforeApproval": outputs, "startedBeforeApproval": session.startedJobCount,
                "menuFSChecks": fsChecks, "openMs": openMs
            ]
            if phase == "draft-resume" || phase == "draft-approve-transfer" {
                guard let task = session.startRun(reviewing: preview.id) else { return 80 }
                await task.value
                result["completed"] = session.phase.finishedSummary?.succeededCount ?? -1
                if let finishedID = session.phase.finishedSummary?.id { result["completedBatchID"] = finishedID.uuidString }
                result["draftConsumed"] = session.draftState == .absent
                if case .saved(let draft) = session.draftState { result["draftRemainingAfterApproval"] = draft.sources.count }
                result["transferAfterApproval"] = session.transferInspection == .absent ? "absent" : "present"
            } else {
                await historyStore.ensureLoaded()
                result["recentCount"] = historyStore.batches.count
                result["interruptedNotAttempted"] = historyStore.batches.filter(\.isInterrupted).flatMap(\.reports)
                    .filter { $0.status == .notAttempted }.map(\.sourceName)
                result["completedSucceeded"] = historyStore.batches.filter { !$0.isInterrupted }.flatMap(\.reports)
                    .filter { if case .succeeded = $0.status { return true }; return false }.map(\.sourceName)
                result["unconfirmed"] = historyStore.batches.flatMap(\.reports)
                    .filter { $0.status == .unconfirmed }.map(\.sourceName)
                result["revealed"] = historyStore.batches.flatMap { session.revealBatchOutputs($0).verifiedURLs.map(\.lastPathComponent) }
            }
            return writeReport(result)
        }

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

            // Park the disposable destination before item 2, then restore
            // the same directory for the next process's explicit retry.
            let parkedDestination = root.appendingPathComponent("ParkedExport")
            guard let task = session.startRun(beforeEachItem: { item in
                if item.input.url.path == photoB.standardizedFileURL.path {
                    try? FileManager.default.moveItem(at: dest, to: parkedDestination)
                }
            }) else { return 10 }
            await task.value
            do {
                try FileManager.default.moveItem(at: parkedDestination, to: dest)
            } catch {
                return 13
            }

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

            async let draftLoad: Void = session.ensureDraftLoaded()
            async let historyLoad: Void = historyStore.ensureLoaded()
            _ = await (draftLoad, historyLoad)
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

            async let draftLoad: Void = session.ensureDraftLoaded()
            async let historyLoad: Void = historyStore.ensureLoaded()
            _ = await (draftLoad, historyLoad)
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
            let skipped = (try? FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent("Skipped"), includingPropertiesForKeys: nil
            ))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
            let deferred = (try? FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent("Deferred"), includingPropertiesForKeys: nil
            ))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
            let badImage = srcA.appendingPathComponent("failed.png")
            let failed = FileManager.default.fileExists(atPath: badImage.path) ? [badImage] : []
            session.updateSelected {
                $0.name = "Publish Boundary"
                $0.maxEdge = 1000
                $0.outputFormat = .jpeg
                $0.quality = 0.85
                $0.suffix = "-web"
                $0.destinationPath = dest.path
            }
            session.stageFiles(skipped + [alpha] + failed + [beta, gamma] + deferred)
            if !deferred.isEmpty, let batch = session.stagedBatch {
                await session.previewPart(limit: 3 + failed.count, reviewing: batch.id)?.value
            }
            let reportURL = root.appendingPathComponent("interrupt-publish.json")
            let pid = ProcessInfo.processInfo.processIdentifier
            guard let task = session.startRun(reviewing: session.stagedBatch?.id, afterPublishBeforeReceipt: { item, publishedURL in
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
            let stagedFilesOnLaunch = session.stagedInputs.count + session.pendingPartCount
            let outputsBeforeUserAction = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()) ?? []

            async let draftLoad: Void = session.ensureDraftLoaded()
            async let historyLoad: Void = historyStore.ensureLoaded()
            _ = await (draftLoad, historyLoad)
            guard let batch = historyStore.batches.first else { return 42 }

            // Reveal MUST return ONLY durably verified alpha-web.jpg, NEVER adopting beta-web.jpg!
            let revealCheck = session.revealBatchOutputs(batch)
            let retryNames: [String]
            if case .staged(let retry, _) = session.prepareRetryFailed(for: batch) {
                retryNames = retry.items.map(\.sourceName)
            } else {
                retryNames = []
            }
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

            let jobsBeforeApproval = session.startedJobCount
            guard let task = session.startRun() else { return 44 }
            await task.value
            guard case .finished(let remSummary) = session.phase else { return 45 }
            let archived = historyStore.batches.first { $0.id == batch.id }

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
                "loadedReports": batch.reports.map(\.sourceName),
                "loadedFailedCount": batch.failedCount,
                "loadedTotalCount": batch.totalCount,
                "summarizedSkipCount": batch.summarizedSkipCount,
                "unapprovedReadyCount": batch.unapprovedReadyCount ?? 0,
                "stagedFilesOnLaunch": stagedFilesOnLaunch,
                "revealVerifiedBeforeRemainder": revealCheck.verifiedURLs.map(\.lastPathComponent),
                "stagedRetrySources": retryNames,
                "stagedRemainderSources": stagedNames,
                "unconfirmedNames": unconfirmedNames,
                "jobsBeforeApproval": jobsBeforeApproval,
                "archivedUnconfirmedNames": archived?.unconfirmedReports.map(\.sourceName) ?? [],
                "archivedSummarizedSkipCount": archived?.summarizedSkipCount ?? -1,
                "archivedUnapprovedReadyCount": archived?.unapprovedReadyCount ?? 0,
                "remainderSucceededNames": remSummary.succeededURLs.map(\.lastPathComponent),
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 46 }
            try? data.write(to: root.appendingPathComponent("recover-publish.json"), options: .atomic)
            return 0
        }

        if phase == "interrupt-after-handoff" {
            session.updateSelected { $0.destinationPath = dest.path }
            session.stageFiles([srcA.appendingPathComponent("alpha.png")])
            let marker = root.appendingPathComponent("handoff.pid")
            let pid = ProcessInfo.processInfo.processIdentifier
            guard let task = session.startRun(afterArchiveCommit: {
                try? Data(String(pid).utf8).write(to: marker, options: .atomic)
                Darwin._exit(0)
            }) else { return 50 }
            await task.value
            return 51
        }

        if phase == "recover-after-handoff" {
            await historyStore.ensureLoaded()
            guard historyStore.batches.count == 1, let batch = historyStore.batches.first,
                  batch.completionState == .completed, batch.succeededCount == 1,
                  session.startedJobCount == 0, session.revealBatchOutputs(batch).verifiedURLs.count == 1 else { return 52 }
            await session.clearAllHistory()
            guard historyStore.batches.isEmpty, historyStore.persistenceError == nil else { return 53 }
            let reopened = DropRecipeHistoryStore(fileURL: historyStore.fileURL)
            await reopened.ensureLoaded()
            guard reopened.batches.isEmpty, reopened.loadWarning == nil else { return 54 }
            let pid = ProcessInfo.processInfo.processIdentifier
            do {
                try Data(String(pid).utf8).write(to: root.appendingPathComponent("handoff-recovered.pid"), options: .atomic)
            } catch { return 55 }
            return 0
        }

        return 99
    }
}

private final class FSProbeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
