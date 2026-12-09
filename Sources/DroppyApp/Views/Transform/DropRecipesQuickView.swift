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
        onOpenSettings: @escaping () -> Void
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
    }

    var visibleRecentBatches: [DropRecipeBatchRecord] {
        historyStore.batches
    }

    var recoveryActionsReady: Bool {
        session.draftState != nil && session.transferInspection != nil
            && !session.hasUnresolvedTransfer && session.draftState != .unreadable
    }

    var body: some View {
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

    var expandedInspectionKey: String {
        "\(selectedTab.rawValue)-\(expandedBatchID?.uuidString ?? "none")-\(visibleRecentBatches.count)"
    }

    var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(DroppyUI.font(16, .semibold))
                .foregroundStyle(DroppyUI.mint)
                .frame(width: 34, height: 34)
                .background(DroppyUI.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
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
        .padding(.bottom, DroppyUI.Space.m)
    }

    var tabBar: some View {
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
        .padding(.bottom, DroppyUI.Space.m)
    }

    func tabButton(_ tab: Tab, title: String, symbol: String, shortcut: KeyEquivalent) -> some View {
        let active = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(DroppyUI.bodyFont(.semibold))
                Text(title)
                    .font(DroppyUI.bodyFont(active ? .semibold : .medium))
            }
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.vertical, 5)
            .background(
                active ? DropRecipeWorkflowUI.accent.opacity(0.18) : DropRecipeWorkflowUI.quietFill,
                in: RoundedRectangle(cornerRadius: DropRecipeWorkflowUI.controlRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: DropRecipeWorkflowUI.controlRadius, style: .continuous)
                    .strokeBorder(active ? DropRecipeWorkflowUI.accent.opacity(0.45) : DropRecipeWorkflowUI.cardStroke, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut, modifiers: .command)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
