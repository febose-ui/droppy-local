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
    /// Passive, off-main-actor file status for the rows (never authorizes an
    /// action: Quick Look and Share still hand the live path to their own UI).
    @StateObject private var availability: ClipAvailabilityStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    private var files: [ClipboardItem] { Self.todaysFiles(from: clipboard.items) }
    private var selectedFiles: [ClipboardItem] {
        let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        return selectionOrder.compactMap { byID[$0] }
    }

    var body: some View {
        IslandPageTemplate(
            icon: "folder.fill",
            iconTint: Self.tint,
            title: L10n.s("Files"),
            subtitle: Self.headerSubtitle(forCount: files.count),
            trailingHeader: { trailingHeader },
            card: { content }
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
        .onChange(of: files.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
            let idSet = Set(ids)
            selectionOrder.removeAll { !idSet.contains($0) }
        }
        .onChange(of: clipboard.items) { _, items in
            availability.reconcile(with: items)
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
                Text(L10n.s("Tray"))
                    .font(DroppyUI.captionFont(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Self.tint)
            .padding(.horizontal, 9)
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

    @ViewBuilder private var trailingHeader: some View {
        HStack(spacing: 6) {
            if !files.isEmpty { recipeMenu }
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
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var content: some View {
        VStack(spacing: 6) {
            if !files.isEmpty { scopeStrip }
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
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 4) {
                            ForEach(files) { item in
                                fileRow(item)
                                    .transition(ListMotion.row)
                            }
                        }
                        .padding(2)
                        .padding(.bottom, 20)
                        .listMotion(value: files.map(\.id))
                    }
                    .bottomScrollFade(18)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !selectedFiles.isEmpty {
                            selectionStrip
                                .padding(.top, 4)
                                .transition(selectionTransition)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
            Text(text)
                .font(DroppyUI.captionFont(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(DroppyUI.textTertiary)
    }

    private var selectionStrip: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(L10n.f("%lld selected", selectedFiles.count))
                    .font(DroppyUI.captionFont(.semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 3)
                if chosenRecipe == nil, !recipeStore.recipes.isEmpty {
                    Menu {
                        recipeMenuItems
                    } label: {
                        Label(L10n.s("Choose recipe"), systemImage: "wand.and.sparkles")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.Palette.filesPurple)
                            .lineLimit(1)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                Button {
                    startReview(selectedFiles)
                } label: {
                    Text(L10n.s("Review in Drop Recipes"))
                        .font(DroppyUI.captionFont(.semibold))
                        .lineLimit(1)
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(reviewInProgress)
                .accessibilityHint(L10n.s("Opens a preview before anything runs"))
                Button(L10n.s("Clear")) {
                    withAnimation(ListMotion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
                        selectionOrder.removeAll()
                    }
                    reviewFeedback = nil
                }
                .buttonStyle(DroppyPressStyle())
                .font(DroppyUI.captionFont())
                .fixedSize()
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
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(DroppyUI.Palette.floatingChipSurface.opacity(0.96), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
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
        withAnimation(ListMotion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
            if let index = selectionOrder.firstIndex(of: item.id) {
                selectionOrder.remove(at: index)
            } else {
                selectionOrder.append(item.id)
            }
        }
        reviewFeedback = nil
    }

    private func fileRow(_ item: ClipboardItem) -> some View {
        let urls = item.fileURLs
        let url = urls.first ?? URL(fileURLWithPath: item.text)
        let batchSelected = selectionOrder.contains(item.id)
        let selected = batchSelected || selectedID == item.id || Self.previewSelectedID == item.id
        let missing = availability.status(for: item) == .missing
        let name = Self.displayName(for: item)
        return HStack(spacing: 8) {
            Button { toggleSelection(item) } label: {
                Image(systemName: batchSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(batchSelected ? Self.tint : DroppyUI.textTertiary)
                    .frame(width: 16, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.f(batchSelected ? "Deselect %@" : "Select %@", name))

            Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                .resizable()
                .frame(width: 22, height: 22)
                .padding(3)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(Color.primary.opacity(missing ? 0.6 : 1))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                HStack(spacing: 5) {
                    Text(item.timeFormatted)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .monospacedDigit()
                    if missing {
                        Label(L10n.s("Missing"), systemImage: "exclamationmark.triangle.fill")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.amber)
                            .labelStyle(.titleAndIcon)
                            .fixedSize()
                            .help(L10n.s("A file is missing. Check its location in Finder."))
                    }
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 4)
            quickLookButton(item, url: url)
            actionMenu(item, url: url, batchSelected: batchSelected)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .notchSurface(tint: selected ? Self.tint : nil, highlighted: selected, corner: 11)
        .modifier(HoverSheen(radius: 11, amount: 0.05))
        .overlay {
            if selected || missing {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? Self.tint.opacity(0.75) : DroppyUI.amber.opacity(0.35),
                                  lineWidth: selected ? 1 : 0.75)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Self.tint)
                    .frame(width: 3)
                    .padding(.vertical, 7)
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
            Button(L10n.f(batchSelected ? "Deselect %@" : "Select %@", name)) { toggleSelection(item) }
            Button(L10n.s("Quick Look")) {
                selectedID = item.id
                FilePreviewWindow.shared.show(url)
            }
            Button(L10n.s("Review in Drop Recipes")) {
                startReview(batchSelected ? selectedFiles : [item])
            }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.rowAccessibilityLabel(for: item, missing: missing))
        .accessibilityHint(missing
            ? L10n.s("A file is missing. Check its location in Finder.")
            : L10n.s("Opens Quick Look. Drag to copy this file."))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: L10n.s("Quick Look")) {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        }
    }

    private func actionMenu(_ item: ClipboardItem, url: URL, batchSelected: Bool) -> some View {
        Menu {
            Button(L10n.s("Quick Look")) {
                selectedID = item.id
                FilePreviewWindow.shared.show(url)
            }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Review in Drop Recipes")) {
                startReview(batchSelected ? selectedFiles : [item])
            }
            Divider()
            Button(L10n.f(batchSelected ? "Deselect %@" : "Select %@", Self.displayName(for: item))) {
                toggleSelection(item)
            }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(width: 20, height: Self.actionTargetSize)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.f("More options for %@", Self.displayName(for: item)))
        .help(L10n.s("More options for this clip"))
    }

    private func quickLookButton(_ item: ClipboardItem, url: URL) -> some View {
        Button {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        } label: {
            Image(systemName: "eye")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))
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
