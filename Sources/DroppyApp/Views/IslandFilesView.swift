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
        onReviewInRecipes: ReviewHandler? = nil
    ) {
        self.clipboard = clipboard
        self.island = island
        self.recipeStore = recipeStore ?? .shared
        self.onReviewInRecipes = onReviewInRecipes ?? Self.defaultReviewHandler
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
        ClipboardService.todaysFileClips(items, now: now, calendar: calendar)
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

    static func rowAccessibilityLabel(for item: ClipboardItem) -> String {
        L10n.f("File %@, %@", displayName(for: item), item.timeFormatted)
    }

    private var files: [ClipboardItem] { clipboard.todaysFiles() }
    private func selectedFiles(in files: [ClipboardItem]) -> [ClipboardItem] {
        guard !selectionOrder.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        return selectionOrder.compactMap { byID[$0] }
    }

    var body: some View {
        let currentFiles = files
        let selectedSet = Set(selectionOrder)
        let chosenSelection = selectedFiles(in: currentFiles)
        return IslandPageTemplate(
            icon: "folder.fill",
            iconTint: Self.tint,
            title: L10n.s("Files"),
            subtitle: Self.headerSubtitle(forCount: currentFiles.count),
            trailingHeader: { trailingHeader(hasFiles: !currentFiles.isEmpty) },
            card: { content(files: currentFiles, selectedSet: selectedSet, chosenSelection: chosenSelection) }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: clipboard.acceptDrop)
        .overlay {
            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Self.tint, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    VStack(spacing: 5) {
                        Image(systemName: "doc.on.clipboard")
                            .font(DroppyUI.titleFont(.semibold))
                        Text(L10n.s("Drops go to Clips"))
                            .font(DroppyUI.bodyFont(.semibold))
                    }
                    .foregroundStyle(Self.tint)
                    .padding(.horizontal, DroppyUI.Space.l)
                    .padding(.vertical, DroppyUI.Space.sm)
                    .background(Color.black.opacity(0.72), in: Capsule())
                }
                .padding(DroppyUI.Space.xs)
                .allowsHitTesting(false)
            }
        }
        .onChange(of: currentFiles.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
            let idSet = Set(ids)
            selectionOrder.removeAll { !idSet.contains($0) }
        }
    }

    private func content(files: [ClipboardItem], selectedSet: Set<UUID>, chosenSelection: [ClipboardItem]) -> some View {
        VStack(spacing: 6) {
            scopeStrip
            Group {
                if clipboard.historyUnavailable {
                    ClipboardHistoryRecoveryState(retry: clipboard.reloadHistory)
                } else if files.isEmpty {
                    EmptyState(
                        icon: "tray",
                        title: L10n.s("No files today"),
                        subtitle: L10n.s("Drop files here or on the notch for Clips.\nThe floating tray is separate from this list.")
                    )
                } else {
                    VStack(spacing: 5) {
                        if !chosenSelection.isEmpty { selectionStrip(chosenSelection: chosenSelection) }
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 4) {
                                ForEach(files) { fileRow($0, batchSelected: selectedSet.contains($0.id), chosenSelection: chosenSelection) }
                            }
                            .padding(DroppyUI.Space.xxs)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
