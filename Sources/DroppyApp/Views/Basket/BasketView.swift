import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - View

struct BasketView: View {
    @ObservedObject var model: BasketModel
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        BasketContent(model: model, store: model.store)
            .id(l10n.revision)
    }
}

/// What a drop actually changed, so the well can say it instead of silently
/// swallowing a repeat. Counts come from the same duplicate rule the store's
/// `insert` uses: a source path already present (as itself or as a private
/// copy's source) is a repeat, and a path repeated inside one drop counts once.
struct BasketDropResult: Equatable {
    var added: Int
    var duplicates: Int

    var isRepeatOnly: Bool { added == 0 }

    var summary: String {
        switch (added, duplicates) {
        case (0, 0):
            return L10n.s("Already here")
        case (0, _):
            return L10n.f("%lld already present", duplicates)
        case (_, 0):
            return L10n.f("%lld added", added)
        default:
            return L10n.f("%lld added", added) + " · " + L10n.f("%lld already present", duplicates)
        }
    }
}

private struct BasketContent: View {
    @ObservedObject var model: BasketModel
    @ObservedObject var store: ShelfTrayStore
    /// The bar replaces the recipe row while a drag is live, so it can stay
    /// directly below the well without squeezing the well to nothing.
    @ObservedObject private var drag = FileDragState.shared
    @State private var isDropTargeted = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var actionBusy = false
    @State private var reviewFeedback: String?
    @State private var checkingEvidence = false
    @State private var reviewInProgress = false
    @State private var chosenRecipe: DropRecipe?
    /// The folder header currently under the pointer during a file drop.
    @State private var folderDropTarget: String?
    /// The receipt for the last drop. It stays until the pointer leaves and
    /// comes back, never on a timer.
    @State private var dropResult: BasketDropResult?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
    private let well = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        Group {
            if model.isTucked { tucked } else { full }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(model.presentationScale, anchor: .top)
        .opacity(model.presentationOpacity)
        .background(Color.black, in: shape)
        .overlay { shape.strokeBorder(.white.opacity(isDropTargeted ? 0.4 : 0.1), lineWidth: 1) }
        .contentShape(shape)
        .onHover { inside in
            model.onPointer(inside)
            // The drop receipt is short-lived: it clears when the pointer
            // comes back, so it never becomes permanent furniture.
            if inside, dropResult != nil { dropResult = nil }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { acceptDrop($0) }
        .onChange(of: isDropTargeted) { _, targeted in
            if targeted {
                model.onPointer(true)
                dropResult = nil
            }
        }
        .onChange(of: store.items.isEmpty) { _, empty in
            if empty { model.onEmptied() }
        }
        .onChange(of: selectedIDs) { _, _ in
            // Acting on a row means the drop receipt has been read.
            if dropResult != nil { dropResult = nil }
        }
        // Explicit use only: the Basket appearing is the moment the user is
        // about to act on parked rows, so the bounded evidence comparison runs
        // here — never on a timer, never in idle/notch/menu/search paths.
        .task { await store.refreshParkedEvidence() }
        .environment(\.colorScheme, .dark)
    }

    private var tucked: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "basket.fill")
                .font(.system(size: 20))
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if autoHideEnabled {
                Image(systemName: "timer")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(6)
                    .accessibilityHidden(true)
            }
            Text(String(store.items.count))
                .font(DroppyUI.bodyFont(.bold))
                .foregroundStyle(.white)
                .frame(minWidth: 16, minHeight: 16)
                .background(DroppyUI.blue, in: Circle())
                .padding(6)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summaryText)
        .accessibilityValue(autoHideEnabled ? L10n.s("Auto-hide") : "")
    }

    private var full: some View {
        VStack(spacing: 8) {
            header
            if !selectedItems.isEmpty { selectionActions }
            dropWell
            if drag.isDragging {
                // The bar takes the recipe row's place while a drag is live:
                // it stays below the well, and the well keeps enough room to
                // receive the file on a full basket.
                QuickActionsBar()
            } else if !store.items.isEmpty {
                reviewInRecipesControl
            }
        }
        .padding(10)
    }

    // MARK: Header

    private var basketDefaults: UserDefaults { store.defaultsDomain }

    private var showsSlotIdentity: Bool {
        let multi = basketDefaults.object(forKey: SettingsKey.basketMulti) as? Bool ?? true
        return multi && model.slotStores.count > 1
    }

    private var autoHideEnabled: Bool {
        basketDefaults.object(forKey: SettingsKey.basketAutoHide) as? Bool ?? false
    }

    private var instantAppearEnabled: Bool {
        basketDefaults.object(forKey: SettingsKey.basketInstant) as? Bool ?? false
    }

    private var slotTitle: String {
        showsSlotIdentity ? L10n.f("Basket %lld", model.slot + 1) : L10n.s("Basket")
    }

    private var countText: String {
        let count = store.items.count
        guard count > 0 else { return "" }
        return L10n.f(count == 1 ? "%lld file" : "%lld files", count)
    }

    private var summaryText: String {
        countText.isEmpty ? slotTitle : slotTitle + " · " + countText
    }

    private var header: some View {
        let dragURLs = store.massDragURLs()
        return HStack(spacing: 4) {
            slotControl
            Spacer(minLength: 2)
            if store.canUndoClear { undoClearButton }
            if !store.items.isEmpty {
                // No chips on an empty slot: a drag or a toggle that does
                // nothing is not drawn at all.
                if !dragURLs.isEmpty { dragAllChip(dragURLs) }
                if autoHideEnabled { autoHideGlyph }
                clearAfterDropToggle
            }
            closeButton
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, 4)
        .frame(height: 22)
        .background { WindowDragHandle() }
    }

    /// The basket's identity and, when more than one is wired, the way to its
    /// siblings. The count badge and slot name keep one width whether the
    /// basket is empty or full, so the header does not jump.
    @ViewBuilder
    private var slotControl: some View {
        if showsSlotIdentity {
            Menu {
                slotMenuItems
            } label: {
                slotLabel
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(summaryText)
            .accessibilityLabel(slotTitle)
            .accessibilityValue(countText)
        } else {
            slotLabel
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(slotTitle)
                .accessibilityValue(countText)
        }
    }

    private var slotLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: "basket.fill")
                .font(.system(size: 11))
            if store.items.count > 0 {
                Text(String(store.items.count))
                    .font(.system(size: 9, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(DroppyUI.accent.opacity(0.24), in: Capsule())
                    .accessibilityHidden(true)
            }
            Text(slotTitle)
                .font(DroppyUI.emphasisFont(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .layoutPriority(1)
            if showsSlotIdentity {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(0.55)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var slotMenuItems: some View {
        ForEach(Array(model.slotStores.indices), id: \.self) { index in
            Button {
                model.onSelectSlot(index)
            } label: {
                if index == model.slot {
                    Label(slotMenuTitle(index), systemImage: "checkmark")
                } else {
                    Text(slotMenuTitle(index))
                }
            }
            .disabled(index == model.slot)
        }
    }

    private func slotMenuTitle(_ index: Int) -> String {
        let title = L10n.f("Basket %lld", index + 1)
        guard model.slotStores.indices.contains(index) else { return title }
        let count = model.slotStores[index].items.count
        guard count > 0 else { return title }
        return title + " · " + L10n.f(count == 1 ? "%lld file" : "%lld files", count)
    }

    private var undoClearButton: some View {
        Button {
            store.undoClear()
            LiveActivityCenter.shared.announce(L10n.s("Tray clear undone"), symbol: "arrow.uturn.backward", tint: DroppyUI.successHex)
        } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 20, height: 20)
                .background(.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .keyboardShortcut("z", modifiers: .command)
        .help(L10n.s("Undo clear · ⌘Z"))
        .accessibilityLabel(L10n.s("Undo clear · ⌘Z"))
    }

    /// Auto-hide explains why the basket shrinks when the pointer leaves; it
    /// is a plain status glyph, not a control.
    private var autoHideGlyph: some View {
        Image(systemName: "timer")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
            .frame(width: 12, height: 20)
            .help(L10n.s("Auto-hide"))
            .accessibilityLabel(L10n.s("Auto-hide"))
            .accessibilityValue(L10n.s("On"))
    }

    private var closeButton: some View {
        Button(action: model.onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 20)
                .background(.white.opacity(0.12), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .keyboardShortcut("w", modifiers: .command)
        .help(L10n.s("Clear and close · ⌘W"))
        .accessibilityLabel(L10n.s("Clear and close · ⌘W"))
    }

    /// One drag carrying every distinct, still-existing file in this slot.
    /// The source sits on the header chip, not the well: a file let go in the
    /// basket must still land in it, and the rest of the header still moves it.
    private func dragAllChip(_ urls: [URL]) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "square.and.arrow.up")
            Text(L10n.s("Drag all"))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .font(DroppyUI.bodyFont(.medium))
        .foregroundStyle(.white.opacity(0.72))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.white.opacity(0.10), in: Capsule())
        .contentShape(Capsule())
        .overlay {
            TrayDragSource(
                url: urls[0],
                additionalURLs: Array(urls.dropFirst()),
                onDragEnded: { operation in store.clearAfterDelivery(operation) },
                // Re-run the fresh per-item checks at gesture time: files
                // moved or replaced since the header rendered drop out of
                // the drag instead of dispatching a stale path.
                urlProvider: { store.massDragURLs() }
            ) {
                if SettingsKey.bool(SettingsKey.autoRemove, default: false) {
                    let paths = Set(urls.map(\.path))
                    for item in store.items where paths.contains(item.path) {
                        store.removeAfterDrag(item)
                    }
                }
            }
        }
        .help(L10n.f("Drag all %lld files out", urls.count))
        .accessibilityLabel(L10n.f("Drag all %lld files out", urls.count))
    }

    private var clearAfterDropHelp: String {
        store.clearAfterDrop ? L10n.s("Clear after drop · On") : L10n.s("Clear after drop · Off")
    }

    private var clearAfterDropToggle: some View {
        Button { store.clearAfterDrop.toggle() } label: {
            Image(systemName: store.clearAfterDrop ? "trash.circle.fill" : "trash.circle")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(store.clearAfterDrop ? 0.95 : 0.5))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(DroppyPressStyle())
        .help(clearAfterDropHelp)
        .accessibilityLabel(clearAfterDropHelp)
        .accessibilityAddTraits(store.clearAfterDrop ? [.isSelected] : [])
    }

    private func startReview(items: [ShelfTrayStore.Item], scope: DropRecipeSession.BasketReviewScope, label: String) {
        guard !reviewInProgress else { return }
        reviewInProgress = true
        guard let chosenRecipe else {
            reviewFeedback = label + ": " + L10n.s("Choose a recipe first.")
            reviewInProgress = false
            return
        }
        reviewFeedback = L10n.f("Preparing %@ with %@…", label, chosenRecipe.name)
        let task = model.onReviewInRecipes(items, BasketSlotTopology.current(defaults: store.defaultsDomain), scope, chosenRecipe)
        Task { @MainActor in
            let outcome = await task.value
            reviewFeedback = label + " · " + chosenRecipe.name + ": " + reviewFeedbackText(outcome)
            if outcome == .recipeChanged { self.chosenRecipe = nil }
            reviewInProgress = false
        }
    }

    private var reviewInRecipesControl: some View {
        VStack(alignment: .leading, spacing: 3) {
            Menu {
                let recipes = model.recipeStore?.recipes ?? []
                if recipes.isEmpty {
                    Button(L10n.s("No saved recipes yet")) {}
                        .disabled(true)
                } else {
                    ForEach(recipes) { recipe in
                        Button {
                            chosenRecipe = recipe
                        } label: {
                            HStack {
                                Text(recipe.name)
                                if chosenRecipe?.id == recipe.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3")
                    Text(chosenRecipe?.name ?? L10n.s("Choose recipe"))
                        .lineLimit(1)
                    Spacer()
                }
                .font(DroppyUI.bodyFont(.medium))
                .padding(.vertical, 3)
                .padding(.horizontal, 5)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.s("Choose recipe"))
            Button {
                startReview(items: store.items, scope: .basket, label: L10n.s("Whole Basket"))
            } label: {
                Label(L10n.s("Review in Drop Recipes"), systemImage: "wand.and.sparkles")
                    .font(DroppyUI.bodyFont(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(DroppyUI.mint.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DroppyUI.mint)
            .accessibilityLabel(L10n.s("Review in Drop Recipes"))
            .disabled(reviewInProgress)
            if reviewInProgress {
                Button(L10n.s("Cancel review")) {
                    model.onCancelReview()
                    reviewFeedback = L10n.s("Review cancelled.")
                    reviewInProgress = false
                }
                .font(DroppyUI.captionFont(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(DroppyUI.amber)
                .accessibilityLabel(L10n.s("Cancel review"))
            }
            if let reviewFeedback {
                Text(reviewFeedback)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func reviewFeedbackText(_ outcome: DropRecipeSession.BasketReviewHandoff) -> String {
        switch outcome {
        case .staged(let plan):
            var text = L10n.f("%lld staged · %lld skipped", plan.readyCount, plan.unsupportedCount)
            let reasons = Dictionary(grouping: plan.items.compactMap { item -> DropRecipeSkipReason? in
                if case .unsupported(let reason) = item.outcome { return reason }
                return nil
            }, by: { $0 })
            let detail = DropRecipeSkipReason.allCases.compactMap { reason in
                reasons[reason].map { "\(reason.message): \($0.count)" }
            }.joined(separator: " · ")
            if !detail.isEmpty { text += " · " + detail }
            return text
        case .busy: return L10n.s("Drop Recipes already has unfinished work. Review or clear it there first.")
        case .empty: return L10n.s("No files can be reviewed.")
        case .changed: return L10n.s("Basket changed. Review it again.")
        case .noRecipe: return L10n.s("No recipe is selected.")
        case .recipeChanged: return L10n.s("Recipe changed. Choose it again.")
        case .cancelled: return L10n.s("Review cancelled.")
        }
    }

    /// The drop area, its empty/files content and the last drop's receipt.
    /// It shares the window's target state, so the well lights up wherever
    /// the basket will accept the drop.
    private var dropWell: some View {
        ZStack {
            well.fill(isDropTargeted ? DroppyUI.accent.opacity(0.10) : Color.clear)
            well.stroke(
                isDropTargeted ? DroppyUI.accent.opacity(0.85) : .white.opacity(0.2),
                style: StrokeStyle(lineWidth: 1.5, dash: isDropTargeted ? [] : [7, 5])
            )
            if store.items.isEmpty { emptyState } else { files }
            if let dropResult {
                dropFeedbackChip(dropResult)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .clipShape(well)
        .contentShape(well)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isDropTargeted)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: dropResult)
        .contextMenu {
            // Reveal only files that still pass the same live checks the drag
            // sources use, so a moved or replaced row is never opened in Finder
            // as though it were the original.
            let urls = store.massDragURLs()
            if !urls.isEmpty {
                Button(L10n.s("Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.s("Basket"))
        .accessibilityValue(countText)
        .accessibilityHint(L10n.s("Drop files here"))
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "basket.fill")
                .font(.system(size: 21))
                .scaleEffect(isDropTargeted && !reduceMotion ? 1.08 : 1)
            Text(L10n.s("Drop files here"))
                .font(.system(size: 12, weight: .semibold))
            if instantAppearEnabled {
                Label(L10n.s("Instant appear"), systemImage: "bolt.fill")
                    .font(DroppyUI.captionFont(.medium))
                    .opacity(isDropTargeted ? 0.95 : 0.6)
            }
        }
        .foregroundStyle(.white.opacity(isDropTargeted ? 0.92 : 0.45))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isDropTargeted)
        // The well already announces the drop area and its count; this is
        // purely its visual.
        .accessibilityHidden(true)
    }

    private func dropFeedbackChip(_ result: BasketDropResult) -> some View {
        let tint = result.isRepeatOnly ? DroppyUI.amber : DroppyUI.mint
        return HStack(spacing: 4) {
            Image(systemName: result.isRepeatOnly ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
            Text(result.summary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .font(DroppyUI.captionFont(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.black.opacity(0.78), in: Capsule())
        .overlay { Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(result.summary)
    }

    /// The Basket's own drop path, matching `ShelfTrayStore.accept` (provider
    /// filter, validation events, one-store write, haptic) but able to say
    /// afterwards what changed. The store remains the only writer and applies
    /// its own de-duplication and protected-copy rules.
    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        ValidationRecorder.event("drop-accepted", fields: [
            "store": BasketSlots.storeKey(forSlot: model.slot),
            "providers": String(files.count),
        ])
        return files.loadFileURLs { urls in
            guard !urls.isEmpty else { return }
            for _ in urls { ValidationRecorder.event("drop-loaded") }
            // Count against the pre-add snapshot and within the drop itself,
            // so repeats are reported honestly and a path repeated in one
            // drag never reads as two additions.
            var seen = Set(store.items.filter { !$0.copyFailed }.map { $0.source ?? $0.path })
            var added = 0
            for url in urls where seen.insert(url.path).inserted { added += 1 }
            store.add(urls)
            DroppyHaptics.drop()
            let result = BasketDropResult(added: added, duplicates: urls.count - added)
            dropResult = result
            AccessibilityNotification.Announcement(result.summary).post()
        }
    }

    private var files: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sections) { section in
                    if let folder = section.folder {
                        folderHeader(folder, members: section.items.count)
                    }
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(section.items) { item in
                            TrayFileTile(item: item, tray: store, isSelected: selectedIDs.contains(item.id), onSelect: {
                                toggleSelection(item)
                            }, reviewInRecipes: {
                                startReview(items: [item], scope: .file(item.id, name: item.name), label: item.name)
                            })
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
        }
        .clipShape(well)
    }

    private var selectedItems: [ShelfTrayStore.Item] {
        store.items.filter { selectedIDs.contains($0.id) }
    }

    private var selectionHasMissing: Bool {
        selectedItems.contains { $0.isMissing() }
    }

    private var selectionActions: some View {
        HStack(spacing: 6) {
            Text(L10n.f("%lld selected", selectedItems.count))
                .font(DroppyUI.captionFont(.medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 2)
            trayAction("checkmark.shield", checkingEvidence ? L10n.s("Checking…") : L10n.s("Check selected files")) { checkSelected() }
                .disabled(actionBusy || checkingEvidence || !selectedItems.contains(where: { $0.outputSignet != nil }))
            trayAction("link", L10n.f("Copy local link · %@ · %@ · ⇧⌘S", LocalShareLink.limitsSummary, LocalShareLink.expirySummary)) { perform(.share) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("doc.zipper", L10n.s("Zip · ⇧⌘Z")) { perform(.zip) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("archivebox", L10n.s("Unzip · ⇧⌘U")) { perform(.unzip) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("folder.badge.plus", L10n.s("Pack · ⇧⌘P")) { perform(.pack) }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            Button(L10n.s("Clear")) { selectedIDs.removeAll() }
                .font(DroppyUI.captionFont(.semibold))
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(actionBusy)
        }
        .padding(.horizontal, 4)
    }

    /// The explicit drag-safety path: platform drag cannot await, so the user
    /// can ask for a bounded evidence check of the selected rows first. The
    /// result updates the same stale set the drag provider consults — honest
    /// at check time, never a guarantee about a later drag.
    private func checkSelected() {
        let rows = selectedItems.filter { $0.outputSignet != nil }
        guard !rows.isEmpty, !checkingEvidence else { return }
        checkingEvidence = true
        Task { @MainActor in
            defer { checkingEvidence = false }
            var drifted = 0
            for row in rows {
                if Task.isCancelled { return }
                if case .failure = await TrayShare.preflight(row, in: store) { drifted += 1 }
            }
            if drifted == 0 {
                LiveActivityCenter.shared.announce(
                    L10n.f("All %lld checked files match their review", rows.count),
                    symbol: "checkmark.circle.fill", tint: DroppyUI.successHex)
            } else {
                LiveActivityCenter.shared.announce(
                    L10n.f("%lld of %lld files changed since review", drifted, rows.count),
                    symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
            }
        }
    }

    private func trayAction(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 20)
                .background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    private enum TrayBatchAction { case share, zip, unzip, pack }

    private func toggleSelection(_ item: ShelfTrayStore.Item) {
        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
    }

    private func perform(_ action: TrayBatchAction) {
        let selected = selectedItems
        guard !selected.isEmpty, !actionBusy, !selected.contains(where: { $0.isMissing() }) else { return }
        actionBusy = true
        Task { @MainActor in
            defer { actionBusy = false }
            // Rows carrying reviewed evidence are preflighted before anything
            // reads their content: drifted rows are excluded and surface as
            // Changed, the unaffected rows still act, and the selection keeps
            // the excluded rows so the user can decide about them. Nothing is
            // silently dropped — the announcement carries exact counts.
            var usable: [ShelfTrayStore.Item] = []
            var excludedIDs: Set<UUID> = []
            for row in selected {
                if row.outputSignet != nil {
                    if case .success = await TrayShare.preflight(row, in: store) {
                        usable.append(row)
                    } else { excludedIDs.insert(row.id) }
                } else {
                    usable.append(row)
                }
            }
            let urls = usable.map(\.url)
            let excluded = excludedIDs.count
            if !urls.isEmpty, excluded > 0 {
                LiveActivityCenter.shared.announce(
                    L10n.f("%lld of %lld files used · %lld changed since review", urls.count, selected.count, excluded),
                    symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
            }
            guard !urls.isEmpty else {
                if excluded > 0 {
                    LiveActivityCenter.shared.announce(
                        L10n.s("Changed files were not used. Review them again first."),
                        symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
                }
                return
            }
            do {
                let outputs: [URL]
                let message: String
                switch action {
                case .share:
                    let result = await ShareLinks.zipAndCopyLocalLink(urls: urls)
                    guard let archive = result.archive else {
                        if case .failure(let failure) = result { throw NSError(domain: "DroppyShare", code: 1, userInfo: [NSLocalizedDescriptionKey: failure]) }
                        throw TransformError.exportFailed
                    }
                    outputs = [archive]
                    message = L10n.s("Local link copied")
                case .zip:
                    outputs = [try await TrayFileActions.zip(urls)]
                    message = L10n.s("Zip made")
                case .unzip:
                    outputs = try await TrayFileActions.unzip(urls)
                    message = L10n.s("Archive unpacked")
                case .pack:
                    outputs = [try TrayFileActions.packIntoFolder(urls)]
                    message = L10n.s("Packed into a folder")
                }
                store.add(outputs)
                // Excluded rows keep their selection: they still need the
                // user's decision. A clean run clears as it always did.
                selectedIDs = excludedIDs
                LiveActivityCenter.shared.announce(message, symbol: "checkmark.circle.fill", tint: DroppyUI.successHex)
            } catch {
                LiveActivityCenter.shared.announce(error.localizedDescription, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
            }
        }
    }

    private let columns = Array(repeating: GridItem(.fixed(72), spacing: 6), count: 3)

    private var sections: [TrayFolderGrouping.Section] {
        TrayFolderGrouping.sections(folders: store.folders, items: store.items)
    }

    /// A folder's group header: name, member count, keep/remove in the menu,
    /// and a drop target that files land inside the group.
    private func folderHeader(_ folder: ShelfTrayStore.Folder, members: Int) -> some View {
        let pinned = store.pinnedFolders.contains(folder.path)
        return HStack(spacing: 5) {
            Image(systemName: "folder.fill").font(.system(size: 10))
            Text(folder.name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(String(members))
                .font(DroppyUI.captionFont())
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize()
            Spacer()
            if pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(DroppyUI.amber)
            }
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.white.opacity(folderDropTarget == folder.id ? 0.14 : 0.04),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .contextMenu {
            Button(L10n.s("Review folder in Drop Recipes")) {
                let members = store.items(inFolder: folder.id)
                startReview(items: members, scope: .folder(id: folder.id, name: folder.name), label: folder.name)
            }
            Button(L10n.s("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path)])
            }
            Button(pinned ? L10n.s("Stop keeping folder") : L10n.s("Keep folder")) { store.togglePinnedFolder(folder.path) }
            Button(L10n.s("Remove folder"), role: .destructive) { store.removeFolder(folder.id) }
        }
        .onDrop(of: [.fileURL], isTargeted: folderDropBinding(for: folder.id)) { store.accept($0, intoFolder: folder.id) }
        .help(Text(L10n.s("Drop a file here to add it to the folder")))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(folder.name)
        .accessibilityValue(L10n.f(members == 1 ? "%lld file" : "%lld files", members)
                            + (pinned ? " · " + L10n.s("Pin") : ""))
        .accessibilityHint(L10n.s("Drop a file here to add it to the folder"))
    }

    private func folderDropBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { folderDropTarget == id },
            set: { folderDropTarget = $0 ? id : nil }
        )
    }
}

/// Drags the borderless window, without making its file tiles drag it too.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {}

    final class HandleView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
