import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - View

struct BasketView: View {
    @ObservedObject var model: BasketModel
    @ObservedObject var l10n = L10n.shared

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

struct BasketContent: View {
    @ObservedObject var model: BasketModel
    @ObservedObject var store: ShelfTrayStore
    /// The bar replaces the recipe row while a drag is live, so it can stay
    /// directly below the well without squeezing the well to nothing.
    @ObservedObject var drag = FileDragState.shared
    @State var isDropTargeted = false
    @State var selectedIDs: Set<UUID> = []
    @State var actionBusy = false
    @State var reviewFeedback: String?
    @State var checkingEvidence = false
    @State var reviewInProgress = false
    @State var chosenRecipe: DropRecipe?
    /// The folder header currently under the pointer during a file drop.
    @State var folderDropTarget: String?
    /// The receipt for the last drop. It stays until the pointer leaves and
    /// comes back, never on a timer.
    @State var dropResult: BasketDropResult?
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
    let well = RoundedRectangle(cornerRadius: 16, style: .continuous)
    let columns = Array(repeating: GridItem(.fixed(72), spacing: 6), count: 3)

    var body: some View {
        Group {
            if model.isTucked { tucked } else { full }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(model.presentationScale, anchor: .top)
        .opacity(model.presentationOpacity)
        .background {
            shape
                .fill(DroppyUI.Palette.canvasBlack)
                .overlay {
                    shape.fill(
                        LinearGradient(
                            colors: [.white.opacity(0.055), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                }
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        .white.opacity(isDropTargeted ? 0.48 : 0.22),
                        .white.opacity(isDropTargeted ? 0.26 : 0.08),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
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

    var tucked: some View {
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

    var full: some View {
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

    var basketDefaults: UserDefaults { store.defaultsDomain }

    var showsSlotIdentity: Bool {
        let multi = basketDefaults.object(forKey: SettingsKey.basketMulti) as? Bool ?? true
        return multi && model.slotStores.count > 1
    }

    var autoHideEnabled: Bool {
        basketDefaults.object(forKey: SettingsKey.basketAutoHide) as? Bool ?? false
    }

    var instantAppearEnabled: Bool {
        basketDefaults.object(forKey: SettingsKey.basketInstant) as? Bool ?? false
    }

    var slotTitle: String {
        showsSlotIdentity ? L10n.f("Basket %lld", model.slot + 1) : L10n.s("Basket")
    }

    var countText: String {
        let count = store.items.count
        guard count > 0 else { return "" }
        return L10n.f(count == 1 ? "%lld file" : "%lld files", count)
    }

    var summaryText: String {
        countText.isEmpty ? slotTitle : slotTitle + " · " + countText
    }

    var header: some View {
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
    var slotControl: some View {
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

    var slotLabel: some View {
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
    var slotMenuItems: some View {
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

    func slotMenuTitle(_ index: Int) -> String {
        let title = L10n.f("Basket %lld", index + 1)
        guard model.slotStores.indices.contains(index) else { return title }
        let count = model.slotStores[index].items.count
        guard count > 0 else { return title }
        return title + " · " + L10n.f(count == 1 ? "%lld file" : "%lld files", count)
    }

    var undoClearButton: some View {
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
    var autoHideGlyph: some View {
        Image(systemName: "timer")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
            .frame(width: 12, height: 20)
            .help(L10n.s("Auto-hide"))
            .accessibilityLabel(L10n.s("Auto-hide"))
            .accessibilityValue(L10n.s("On"))
    }

    var closeButton: some View {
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
    func dragAllChip(_ urls: [URL]) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "square.and.arrow.up")
                .accessibilityHidden(true)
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

    var clearAfterDropHelp: String {
        store.clearAfterDrop ? L10n.s("Clear after drop · On") : L10n.s("Clear after drop · Off")
    }

    var clearAfterDropToggle: some View {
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
