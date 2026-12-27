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
    @ObservedObject var l10n = L10n.shared
    let onOpenSettings: () -> Void
    let onClose: (() -> Void)?
    let initialSearchOpen: Bool
    let initialSearchQuery: String
    let initialSelectedOutputs: [DropRecipeRecentOutputSelection]
    let initialBasketFeedback: BasketVerifiedOutputAdditionReport?
    let initialExpandedBatchID: UUID?

    @State var selectedTab: Tab
    @State var isDropTargeted = false
    @State var selectedValidationIssues: [DropRecipe.ValidationIssue] = []
    @State var expandedBatchID: UUID?
    @State var liveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot] = [:]
    @State var receiptRequest: DropRecipeReceiptRequest?
    /// A Recent card's "View job results" asks the Find in Recent surface to
    /// open scoped to that batch's proven job; the surface consumes the id.
    @State var jobScopeRequest: UUID?
    /// A Recent card's Basket review request carries only the exact batch id;
    /// the search surface reconstructs durable row tokens from the archive.
    @State var basketReviewRequest: UUID?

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

    var visibleRecentBatches: [DropRecipeBatchRecord] {
        historyStore.batches
    }

    var recoveryActionsReady: Bool {
        session.draftState != nil && session.transferInspection != nil
            && !session.hasUnresolvedTransfer && session.draftState != .unreadable
    }

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency
    var displayPreferences = DroppyDisplayPreferences()

    var body: some View {
        let _ = displayPreferences.apply()
        let isDark = colorScheme == .dark
        let flat = reduceTransparency || snapshotReduceTransparency
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            Divider().opacity(0.25)
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 10) {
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
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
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
        .background {
            if isDark {
                LiquidGlassPanelSurface(
                    cornerRadius: 0,
                    tint: DroppyUI.mint,
                    veilOpacity: 0.46,
                    opaqueFill: Color(nsColor: .windowBackgroundColor)
                )
            } else if flat {
                Color(nsColor: .windowBackgroundColor)
            } else {
                ZStack {
                    GlassBackdrop(cornerRadius: 0)
                    Color(nsColor: .windowBackgroundColor).opacity(0.84)
                }
            }
        }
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
            let issues = await StructuredOffMain.immediate(priority: .userInitiated) {
                recipe.validationIssues()
            }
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
            let snapshot = await StructuredOffMain.immediate(priority: .userInitiated) {
                DropRecipeHistoryVerification.inspectBatch(batch)
            }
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
        let isDark = colorScheme == .dark
        return HStack(spacing: 10) {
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
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(action: onOpenSettings) {
                Label(L10n.s("Edit Recipes…"), systemImage: "slider.horizontal.3")
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 26)
                    .background {
                        if isDark {
                            Color.clear.liquidGlassPill(in: Capsule(style: .continuous), interactive: true, darkVeil: 0.26)
                        } else {
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 0.75)
                                }
                        }
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Open Drop Recipes in Settings"))
            .accessibilityLabel(L10n.s("Edit recipes in Settings"))
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private var tabBar: some View {
        let isDark = colorScheme == .dark
        return HStack(spacing: 2) {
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
        .padding(2)
        .background {
            if isDark {
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.34))
                    .overlay { Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5) }
            } else {
                Capsule(style: .continuous)
                    .fill(DropRecipeWorkflowUI.quietFill)
                    .overlay { Capsule(style: .continuous).strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 0.75) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    private func tabButton(_ tab: Tab, title: String, symbol: String, shortcut: KeyEquivalent) -> some View {
        let active = selectedTab == tab
        let isDark = colorScheme == .dark
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(DroppyUI.bodyFont(active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background {
                if active {
                    if isDark {
                        ZStack {
                            Color.clear.liquidGlassPill(in: Capsule(style: .continuous), tint: DroppyUI.mint, interactive: false, darkVeil: 0.16)
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        }
                    } else {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.82))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(DropRecipeWorkflowUI.accent.opacity(0.35), lineWidth: 0.75)
                            }
                            .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                    }
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .keyboardShortcut(shortcut, modifiers: .command)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Footer status

    private var footerBar: some View {
        let isDark = colorScheme == .dark
        return HStack(spacing: 8) {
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
                Button(action: onClose) {
                    Text(L10n.s("Close"))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 24)
                        .background {
                            if isDark {
                                Color.clear.liquidGlassPill(in: Capsule(style: .continuous), interactive: true, darkVeil: 0.26)
                            } else {
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 0.75)
                                    }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Close"))
            }
        }
        .padding(.horizontal, 14)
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

}
