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
    @State private var selectionOrder: [UUID]
    @State private var chosenRecipe: DropRecipe?
    @State private var reviewFeedback: String?
    @State private var reviewInProgress = false

    init(
        clipboard: ClipboardService,
        island: IslandState,
        recipeStore: DropRecipeStore,
        initialSelectionOrder: [UUID] = [],
        initialChosenRecipe: DropRecipe? = nil,
        onReviewInRecipes: ReviewHandler? = nil
    ) {
        self.clipboard = clipboard
        self.island = island
        self.recipeStore = recipeStore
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
        items.filter { DropRecipeSession.isFileTrayBacked($0) && calendar.isDate($0.date, inSameDayAs: now) }
    }

    private var files: [ClipboardItem] { Self.todaysFiles(from: clipboard.items) }
    private var selectedFiles: [ClipboardItem] {
        let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        return selectionOrder.compactMap { byID[$0] }
    }

    var body: some View {
        IslandPageTemplate(
            icon: "folder.fill",
            iconTint: Color(hex: "#64D2FF"),
            title: L10n.s("Files"),
            subtitle: files.isEmpty ? L10n.s("Nothing dropped today") : L10n.f(files.count == 1 ? "%lld file today" : "%lld files today", files.count),
            trailingHeader: { trailingHeader },
            card: { content }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: clipboard.acceptDrop)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(hex: "#64D2FF"), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var trailingHeader: some View {
        HStack(spacing: 5) {
            if !files.isEmpty { recipeMenu }
            Button { BasketController.active?.presentFromNotch() } label: {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(hex: "#64D2FF"))
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Open floating tray"))
        }
    }

    private var recipeMenu: some View {
        Menu {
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
        } label: {
            Image(systemName: "wand.and.sparkles")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Color(hex: "#BF5AF2"))
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L10n.s("Choose recipe"))
        .accessibilityLabel(L10n.s("Choose recipe"))
        .accessibilityValue(chosenRecipe?.name ?? "")
    }

    private var content: some View {
        Group {
            if files.isEmpty {
                EmptyState(icon: "tray", title: L10n.s("No files today"), subtitle: L10n.s("Drop files here or on the notch"))
            } else {
                VStack(spacing: 5) {
                    if !selectedFiles.isEmpty { selectionStrip }
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 4) { ForEach(files) { fileRow($0) } }
                            .padding(2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var selectionStrip: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(L10n.f("%lld selected", selectedFiles.count))
                    .font(DroppyUI.font(9, .semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
                Spacer(minLength: 3)
                Button {
                    startReview(selectedFiles)
                } label: {
                    Text(L10n.s("Review in Drop Recipes"))
                        .font(DroppyUI.font(9, .semibold))
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(reviewInProgress)
                .accessibilityHint(L10n.s("Opens a preview before anything runs"))
                Button(L10n.s("Clear")) {
                    selectionOrder.removeAll()
                    reviewFeedback = nil
                }
                .buttonStyle(DroppyPressStyle())
                .font(DroppyUI.font(9))
            }
            if let recipe = chosenRecipe {
                Text(L10n.f("Recipe: %@ · %@", recipe.name, recipe.destinationURL?.path ?? L10n.s("No destination folder")))
                    .font(DroppyUI.font(8))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let reviewFeedback {
                Text(reviewFeedback)
                    .font(DroppyUI.font(8))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(white: 0.115), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 2)
    }

    private func startReview(_ items: [ClipboardItem]) {
        guard !reviewInProgress, !items.isEmpty else { return }
        guard let recipe = chosenRecipe else {
            reviewFeedback = L10n.s("Choose a recipe first.")
            return
        }
        reviewInProgress = true
        reviewFeedback = L10n.f("Preparing %@ with %@…", items.count == 1 ? items[0].previewText : L10n.f("%lld files", items.count), recipe.name)
        let work = onReviewInRecipes(clipboard, items, recipe)
        Task { @MainActor in
            let outcome = await work.value
            reviewInProgress = false
            reviewFeedback = feedback(for: outcome)
            if case .recipeChanged = outcome { chosenRecipe = nil }
        }
    }

    private func feedback(for outcome: DropRecipeSession.FileTrayReviewHandoff) -> String {
        switch outcome {
        case .staged(let plan):
            if plan.canRun {
                return L10n.f("Preview ready: %lld ready · %lld skipped", plan.readyCount, plan.unsupportedCount)
            }
            return L10n.f("Preview blocked: %lld ready · %lld skipped", plan.readyCount, plan.unsupportedCount)
        case .busy: return L10n.s("Drop Recipes already has unfinished work. Review or clear it there first.")
        case .empty: return L10n.s("Nothing selected for review.")
        case .changed: return L10n.s("Files changed before the preview could be prepared.")
        case .noRecipe: return L10n.s("No recipe is selected.")
        case .recipeChanged: return L10n.s("The chosen recipe changed. Choose it again.")
        case .cancelled: return L10n.s("Review cancelled.")
        }
    }

    private func toggleSelection(_ item: ClipboardItem) {
        if let index = selectionOrder.firstIndex(of: item.id) {
            selectionOrder.remove(at: index)
        } else {
            selectionOrder.append(item.id)
        }
        reviewFeedback = nil
    }

    private func fileRow(_ item: ClipboardItem) -> some View {
        let urls = item.fileURLs
        let url = urls.first ?? URL(fileURLWithPath: item.text)
        let selected = selectionOrder.contains(item.id)
        return HStack(spacing: 7) {
            Button { toggleSelection(item) } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? Color(hex: "#64D2FF") : DroppyUI.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.f(selected ? "Deselect %@" : "Select %@", item.previewText))
            Button { FilePreviewWindow.shared.show(url) } label: {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(urls.count > 1 ? item.previewText : url.lastPathComponent)
                            .font(DroppyUI.font(10, .semibold))
                            .lineLimit(1)
                        Text(item.timeFormatted)
                            .font(DroppyUI.font(8))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(DroppyPressStyle())
            Button { FilePreviewWindow.shared.show(url) } label: {
                Image(systemName: "eye").font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Quick Look"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(white: selected ? 0.17 : 0.105), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: url as NSURL) }
        .contextMenu {
            Button(L10n.f(selected ? "Deselect %@" : "Select %@", item.previewText)) { toggleSelection(item) }
            Button(L10n.s("Quick Look")) { FilePreviewWindow.shared.show(url) }
            Button(L10n.s("Review in Drop Recipes")) {
                startReview(selected ? selectedFiles : [item])
            }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        }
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
