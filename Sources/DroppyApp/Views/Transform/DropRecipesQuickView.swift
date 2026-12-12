import AppKit
import CryptoKit
import SwiftUI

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
