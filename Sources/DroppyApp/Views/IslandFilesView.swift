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
    @State private var selectedID: ClipboardItem.ID?
    @State private var selectionOrder: [UUID]
    @State private var chosenRecipe: DropRecipe?
    @State private var reviewFeedback: String?
    @State private var reviewInProgress = false

    private static let tint = DroppyUI.activity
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

    private var trayButton: some View {
        Button {
            BasketController.active?.presentFromNotch()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(DroppyUI.captionFont(.semibold))
                Text(L10n.s("Tray"))
                    .font(DroppyUI.captionFont(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Self.tint)
            .padding(.horizontal, DroppyUI.Space.sm)
            .frame(minWidth: Self.trayTargetWidth, minHeight: Self.actionTargetSize)
            .background(Self.tint.opacity(0.13), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Self.tint.opacity(0.28), lineWidth: 0.7)
            }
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
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(accent)
                .frame(width: Self.actionTargetSize, height: Self.actionTargetSize)
                .background(hasRecipe ? accent.opacity(0.18) : Color.white.opacity(0.065), in: Circle())
                .overlay {
                    Circle().strokeBorder(hasRecipe ? accent.opacity(0.45) : Color.white.opacity(0.1), lineWidth: 0.7)
                }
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

    @ViewBuilder private var recipeMenuItems: some View {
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
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(.secondary)
                    }
                }
            }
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

    private var scopeStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                scopeLabel("calendar", L10n.s("Today only"))
                Spacer(minLength: 6)
                scopeLabel("doc.on.clipboard", L10n.s("Drop here for Clips"))
                scopeLabel("tray.and.arrow.down", L10n.s("Tray is separate"))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    scopeLabel("calendar", L10n.s("Today only"))
                    Spacer(minLength: 6)
                    scopeLabel("doc.on.clipboard", L10n.s("Drop here for Clips"))
                }
                scopeLabel("tray.and.arrow.down", L10n.s("Tray is separate"))
            }
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.typeScale > 1 ? 3 : 0)
        .frame(minHeight: 22 * DroppyUI.typeScale)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func scopeLabel(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(DroppyUI.captionFont(.semibold))
            Text(text)
                .font(DroppyUI.captionFont(.medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(DroppyUI.textTertiary)
    }

    private func selectionCountText(_ count: Int) -> some View {
        Text(L10n.f("%lld selected", count))
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(DroppyUI.textSecondary)
    }

    private var chooseRecipeMenu: some View {
        Menu {
            recipeMenuItems
        } label: {
            Label(L10n.s("Choose recipe"), systemImage: "wand.and.sparkles")
                .font(DroppyUI.captionFont(.semibold))
                .foregroundStyle(DroppyUI.Palette.filesPurple)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func reviewSelectionButton(_ chosenSelection: [ClipboardItem]) -> some View {
        Button {
            startReview(chosenSelection)
        } label: {
            Text(L10n.s("Review in Drop Recipes"))
                .font(DroppyUI.captionFont(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(reviewInProgress)
        .accessibilityHint(L10n.s("Opens a preview before anything runs"))
    }

    private var clearSelectionButton: some View {
        Button(L10n.s("Clear")) {
            selectionOrder.removeAll()
            reviewFeedback = nil
        }
        .buttonStyle(DroppyPressStyle())
        .font(DroppyUI.captionFont())
    }

    private func selectionStrip(chosenSelection: [ClipboardItem]) -> some View {
        VStack(spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    selectionCountText(chosenSelection.count)
                    Spacer(minLength: 3)
                    if chosenRecipe == nil, !recipeStore.recipes.isEmpty {
                        chooseRecipeMenu
                    }
                    reviewSelectionButton(chosenSelection)
                    clearSelectionButton
                }
                // Large type can make the four-action row wider than the
                // island. Keep the count and its escape hatch together, then
                // give the recipe actions their own row instead of clipping
                // Clear at the trailing edge.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        selectionCountText(chosenSelection.count)
                        Spacer(minLength: 3)
                        clearSelectionButton
                    }
                    HStack(spacing: 8) {
                        if chosenRecipe == nil, !recipeStore.recipes.isEmpty {
                            chooseRecipeMenu
                        }
                        Spacer(minLength: 4)
                        reviewSelectionButton(chosenSelection)
                    }
                }
            }
            if let recipe = chosenRecipe {
                Text(L10n.f("Recipe: %@ · %@", recipe.name, recipe.destinationURL?.path ?? L10n.s("No destination folder")))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let reviewFeedback {
                Text(reviewFeedback)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.Space.xs)
        .background(Color(white: 0.115), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, DroppyUI.Space.xxs)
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

    private func fileRow(_ item: ClipboardItem, batchSelected: Bool, chosenSelection: [ClipboardItem]) -> some View {
        let urls = item.fileURLs
        let url = urls.first ?? URL(fileURLWithPath: item.text)
        let selected = batchSelected || selectedID == item.id || Self.previewSelectedID == item.id
        return HStack(spacing: 8) {
            Button { toggleSelection(item) } label: {
                Image(systemName: batchSelected ? "checkmark.circle.fill" : "circle")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(batchSelected ? Self.tint : DroppyUI.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.f(batchSelected ? "Deselect %@" : "Select %@", Self.displayName(for: item)))

            Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                .resizable()
                .frame(width: 22, height: 22)
                .padding(DroppyUI.Space.xxs)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.displayName(for: item))
                    .font(DroppyUI.bodyFont(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.timeFormatted)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            quickLookButton(item, url: url)
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.Space.s)
        .modifier(HoverRowStyle(base: selected ? 0.105 : 0.05, hover: selected ? 0.13 : 0.085, radius: 10))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Self.tint.opacity(0.72), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Self.tint)
                    .frame(width: 3)
                    .padding(.vertical, DroppyUI.Space.sm)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        }
        .onDrag {
            selectedID = item.id
            return NSItemProvider(object: url as NSURL)
        }
        .contextMenu {
            Button(L10n.f(batchSelected ? "Deselect %@" : "Select %@", Self.displayName(for: item))) { toggleSelection(item) }
            Button(L10n.s("Quick Look")) {
                selectedID = item.id
                FilePreviewWindow.shared.show(url)
            }
            Button(L10n.s("Review in Drop Recipes")) {
                startReview(batchSelected ? chosenSelection : [item])
            }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.rowAccessibilityLabel(for: item))
        .accessibilityHint(L10n.s("Opens Quick Look. Drag to copy this file."))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: L10n.s("Quick Look")) {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        }
    }

    private func quickLookButton(_ item: ClipboardItem, url: URL) -> some View {
        Button {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        } label: {
            Image(systemName: "eye")
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.whiteForeground(0.78))
                .frame(width: Self.actionTargetSize, height: Self.actionTargetSize)
                .background(Color.white.opacity(0.065), in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 0.7)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Self.quickLookLabel(for: item))
        .help(L10n.s("Quick Look"))
    }
}
