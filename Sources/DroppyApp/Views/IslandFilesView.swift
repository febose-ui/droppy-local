import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Today's file references with an explicit, reversible route into Drop Recipes.
struct IslandFilesView: View {
    typealias ReviewHandler = (ClipboardService, [ClipboardItem], DropRecipe?) -> Task<DropRecipeSession.FileTrayReviewHandoff, Never>

    @ObservedObject var clipboard: ClipboardService
    let island: IslandState
    @ObservedObject var recipeStore: DropRecipeStore
    var onReviewInRecipes: ReviewHandler
    @State private var isDropTargeted = false
    @State var selectedID: ClipboardItem.ID?
    @State var selectionOrder: [UUID]
    @State var chosenRecipe: DropRecipe?
    @State var reviewFeedback: String?
    @State var reviewInProgress = false
    /// Passive, off-main-actor file status for the rows (never authorizes an
    /// action: Quick Look and Share still hand the live path to their own UI).
    @StateObject var availability: ClipAvailabilityStore
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.snapshotNow) private var snapshotNow

    static let tint = DroppyUI.activity
    static let actionTargetSize: CGFloat = 28
    static let trayTargetWidth: CGFloat = 58
    /// Snapshot-only selected row; unset in the running app.
    static var previewSelectedID: ClipboardItem.ID?

    init(
        clipboard: ClipboardService,
        island: IslandState,
        recipeStore: DropRecipeStore? = nil,
        initialSelectionOrder: [UUID] = [],
        initialChosenRecipe: DropRecipe? = nil,
        availability: ClipAvailabilityStore? = nil,
        onReviewInRecipes: ReviewHandler? = nil
    ) {
        self.clipboard = clipboard
        self.island = island
        self.recipeStore = recipeStore ?? .shared
        self.onReviewInRecipes = onReviewInRecipes ?? Self.defaultReviewHandler
        _availability = StateObject(wrappedValue: availability ?? ClipAvailabilityStore(
            probe: clipboard.fileProbe,
            currentItems: { [weak clipboard] in clipboard?.items ?? [] }
        ))
        _selectionOrder = State(initialValue: initialSelectionOrder)
        _chosenRecipe = State(initialValue: initialChosenRecipe)
    }

    static func defaultReviewHandler(
        clipboard: ClipboardService,
        items: [ClipboardItem],
        recipe: DropRecipe?
    ) -> Task<DropRecipeSession.FileTrayReviewHandoff, Never> {
        Task { @MainActor in
            let outcome = await DropRecipeSession.shared.reviewFileTrayItems(
                clipboard: clipboard,
                expectedItems: items,
                recipe: recipe
            )
            if case .staged = outcome {
                DropRecipesWindowController.shared.show(activate: false)
            }
            return outcome
        }
    }

    static func todaysFiles(from items: [ClipboardItem], now: Date = Date(), calendar: Calendar = .current) -> [ClipboardItem] {
        items.filter { DropRecipeSession.isFileTrayBacked($0) && calendar.isDate($0.date, inSameDayAs: now) }
    }

    static func displayName(for item: ClipboardItem) -> String {
        let first = previewedFileName(for: item)
        guard item.fileURLs.count > 1 else { return first }
        return L10n.f("%lld files · %@", item.fileURLs.count, first)
    }

    static func previewedFileName(for item: ClipboardItem) -> String {
        item.fileURLs.first?.lastPathComponent ?? (item.text as NSString).lastPathComponent
    }

    static func headerSubtitle(forCount count: Int) -> String {
        guard count > 0 else { return L10n.s("Today only") }
        if count == 1 { return L10n.f("%lld file · today only", count) }
        return L10n.f("%lld files · today only", count)
    }

    static func quickLookLabel(for item: ClipboardItem) -> String {
        L10n.f("Quick Look %@", previewedFileName(for: item))
    }

    static func rowAccessibilityLabel(for item: ClipboardItem, missing: Bool = false) -> String {
        let base = L10n.f("File %@, %@", displayName(for: item), item.timeFormatted)
        return missing ? base + ", " + L10n.s("Missing") : base
    }

    var files: [ClipboardItem] { clipboard.todaysFiles(now: snapshotNow ?? Date()) }
    var selectedFiles: [ClipboardItem] {
        guard !selectionOrder.isEmpty else { return [] }
        let current = files
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        return selectionOrder.compactMap { byID[$0] }
    }

    var body: some View {
        let snapshot = clipboard.todaysFilesSnapshot(now: snapshotNow ?? Date())
        let currentFiles = snapshot.items
        let fileIDs = snapshot.ids
        IslandPageTemplate(
            icon: "folder.fill",
            iconTint: Self.tint,
            title: L10n.s("Files"),
            subtitle: Self.headerSubtitle(forCount: currentFiles.count),
            trailingHeader: { trailingHeader(hasFiles: !currentFiles.isEmpty) },
            card: { content(currentFiles, fileIDs: fileIDs) }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: clipboard.acceptDrop)
        .overlay {
            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Self.tint, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    VStack(spacing: 5) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 14, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(L10n.s("Drops go to Clips"))
                            .font(DroppyUI.bodyFont(.semibold))
                    }
                    .foregroundStyle(Self.tint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.72), in: Capsule())
                }
                .padding(4)
                .allowsHitTesting(false)
            }
        }
        .onChange(of: fileIDs) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
            if !selectionOrder.isEmpty {
                let idSet = Set(ids)
                selectionOrder.removeAll { !idSet.contains($0) }
            }
        }
        .onChange(of: clipboard.itemsRevision) { _, _ in
            availability.reconcile(with: clipboard.items)
        }
        .onDisappear {
            availability.cancelAll()
        }
    }

    /// The selection bar docks below the list instead of pushing it down, so
    /// choosing a row never moves the rows already on screen.
    private var selectionTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    private var trayButton: some View {
        Button {
            BasketController.active?.presentFromNotch()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
                Text(L10n.s("Tray"))
                    .font(DroppyUI.captionFont(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Self.tint)
            .padding(.horizontal, 9)
            .frame(minWidth: Self.trayTargetWidth, minHeight: Self.actionTargetSize)
            .liquidGlassPill(in: Capsule(style: .continuous), tint: Self.tint, interactive: true, darkVeil: 0.16)
            .clipShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Open floating tray"))
        .accessibilityHint(L10n.s("Opens the separate floating tray"))
        .help(L10n.s("Open floating tray"))
    }

    @ViewBuilder private func trailingHeader(hasFiles: Bool) -> some View {
        HStack(spacing: 6) {
            if hasFiles { recipeMenu }
            trayButton
        }
    }

    private var recipeMenu: some View {
        let accent = DroppyUI.Palette.filesPurple
        let hasRecipe = chosenRecipe != nil
        return Menu {
            recipeMenuItems
        } label: {
            Image(systemName: "wand.and.sparkles")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: Self.actionTargetSize, height: Self.actionTargetSize)
                .liquidGlassPill(in: Circle(), tint: hasRecipe ? accent : nil, interactive: true, darkVeil: 0.18)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.s("Choose recipe"))
        .accessibilityLabel(L10n.s("Choose recipe"))
        .accessibilityValue(chosenRecipe?.name ?? "")
    }

    @ViewBuilder var recipeMenuItems: some View {
        if recipeStore.recipes.isEmpty {
            Button(L10n.s("No saved recipes yet")) {}
                .disabled(true)
        } else {
            ForEach(recipeStore.recipes) { recipe in
                Button {
                    chosenRecipe = recipe
                    reviewFeedback = nil
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(recipe.name)
                            if chosenRecipe?.id == recipe.id { Image(systemName: "checkmark") }
                        }
                        Text(recipe.destinationURL?.path ?? L10n.s("No destination folder"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func content(_ currentFiles: [ClipboardItem], fileIDs: [UUID]) -> some View {
        Group {
            if clipboard.historyUnavailable {
                ClipboardHistoryRecoveryState(retry: clipboard.reloadHistory)
            } else if currentFiles.isEmpty {
                EmptyState(
                    icon: "tray",
                    title: L10n.s("No files today"),
                    subtitle: L10n.s("Drop files here or on the notch for Clips.\nThe floating tray is separate from this list.")
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        let firstID = currentFiles.first?.id
                        LazyVStack(spacing: 0) {
                            ForEach(currentFiles) { item in
                                VStack(spacing: 0) {
                                    if item.id != firstID {
                                        NotchHairline()
                                            .padding(.leading, 56)
                                            .padding(.trailing, 10)
                                    }
                                    fileRow(item)
                                }
                                .transition(ListMotion.row)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .notchSurface(corner: 14)
                        .listMotion(value: fileIDs)

                        scopeStrip
                            .opacity(0.75)
                    }
                    .padding(.top, 2)
                    .padding(.bottom, 20)
                }
                .bottomScrollFade(18)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !selectionOrder.isEmpty, !selectedFiles.isEmpty {
                        selectionStrip
                            .padding(.top, 4)
                            .transition(selectionTransition)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var scopeStrip: some View {
        HStack(spacing: 8) {
            scopeLabel("doc.on.clipboard", L10n.s("Drop here for Clips"))
                .layoutPriority(1)
            Spacer(minLength: 6)
            scopeLabel("tray.and.arrow.down", L10n.s("Tray is separate"))
        }
        .padding(.horizontal, 2)
        .frame(height: 18)
        .accessibilityElement(children: .combine)
    }

    private func scopeLabel(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.captionFont(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(DroppyUI.textTertiary)
    }
}

/// Order and direction for the compact three-page horizontal swipe journey.
enum IslandSwipeOrder {
    static let tabs: [NotchHUDView.Tab] = [.shelf, .files, .clipboard]

    enum Direction { case forward, backward }

    static func target(from current: NotchHUDView.Tab, horizontalTranslation: CGFloat, threshold: CGFloat = 48) -> (tab: NotchHUDView.Tab, direction: Direction)? {
        guard abs(horizontalTranslation) >= threshold, let index = tabs.firstIndex(of: current) else { return nil }
        if horizontalTranslation < 0, index + 1 < tabs.count { return (tabs[index + 1], .forward) }
        if horizontalTranslation > 0, index > 0 { return (tabs[index - 1], .backward) }
        return nil
    }

    static func insertionEdge(_ direction: Direction) -> Edge {
        direction == .forward ? .trailing : .leading
    }

    static func removalEdge(_ direction: Direction) -> Edge {
        direction == .forward ? .leading : .trailing
    }
}
