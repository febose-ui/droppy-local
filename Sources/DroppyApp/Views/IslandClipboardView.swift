import SwiftUI
import UniformTypeIdentifiers

/// Pure display text for file intake rows and cards. It only formats data already
/// stored on the clip: no path probing, move inference, or identity relaxation.
enum ClipIntakePresentation {
    static func title(for item: ClipboardItem) -> String {
        let urls = item.fileURLs
        guard urls.count > 1 else { return item.previewText }
        return L10n.f("%@ + %lld more", urls[0].lastPathComponent, urls.count - 1)
    }

    static func context(for item: ClipboardItem, availability status: ClipFileAvailability) -> String? {
        guard item.type == .files || item.type == .images else { return nil }
        if item.detail == ClipboardService.copiedImageDetail {
            return L10n.s("Cached copy · not the live original")
        }
        let urls = item.fileURLs
        guard !urls.isEmpty else { return nil }
        if urls.count > 1 {
            var uniqueParents: [String] = []
            for url in urls {
                let parent = url.deletingLastPathComponent().lastPathComponent
                if !parent.isEmpty, !uniqueParents.contains(parent) { uniqueParents.append(parent) }
            }
            if uniqueParents.count == 1 {
                return L10n.f("%lld files · %@", urls.count, uniqueParents[0])
            }
            return L10n.f("%lld files · multiple folders", urls.count)
        }

        let parent = urls[0].deletingLastPathComponent().lastPathComponent
        if let ids = item.fileIDs, ids.count == 1, FileIdentity.isStable(ids[0]) {
            switch status {
            case .available:
                return L10n.f("%@ · verified original", parent)
            case .missing:
                return L10n.f("%@ · original unavailable", parent)
            case .pending:
                return L10n.f("%@ · recorded original", parent)
            }
        }
        if status == .missing {
            return L10n.f("%@ · legacy path unavailable", parent)
        }
        return L10n.f("%@ · legacy path record", parent)
    }

    /// Compact context for card footers, where provenance detail would crowd out
    /// the filename. Missing/unavailable state remains in the status pill.
    static func shortContext(for item: ClipboardItem) -> String? {
        guard item.type == .files || item.type == .images else { return nil }
        if item.detail == ClipboardService.copiedImageDetail { return L10n.s("Cached copy") }
        let urls = item.fileURLs
        guard !urls.isEmpty else { return nil }
        // Multi-file state is already explicit in the card title ("name + N more");
        // a squeezed folder label there only added noise. Rows keep the full detail.
        if urls.count > 1 { return nil }
        var uniqueParents: [String] = []
        for url in urls {
            let parent = url.deletingLastPathComponent().lastPathComponent
            if !parent.isEmpty, !uniqueParents.contains(parent) { uniqueParents.append(parent) }
        }
        if uniqueParents.count == 1 { return uniqueParents[0] }
        return L10n.s("Multiple folders")
    }

    static func accessibilityLabel(for item: ClipboardItem, availability status: ClipFileAvailability,
                                   copied: Bool) -> String {
        var parts = [title(for: item)]
        if let context = context(for: item, availability: status) { parts.append(context) }
        if status == .missing { parts.append(L10n.s("Missing")) }
        if copied { parts.append(L10n.s("Copied")) }
        return parts.joined(separator: ", ")
    }
}


/// Adaptive geometry for the card-grid Clips layout. Default type keeps the
/// compact three-column mosaic; larger type trades columns for a readable
/// measure, then grows the fixed card height so scaled text is truncated by
/// design rather than clipped flush against the card edge.
enum ClipboardCardLayout {
    static func columnCount(scale: CGFloat) -> Int {
        if scale >= 1.30 { return 1 }
        if scale >= 1.20 { return 2 }
        return 3
    }

    static func gridColumns(scale: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: columnCount(scale: scale))
    }

    static func cardHeight(scale: CGFloat) -> CGFloat {
        if scale >= 1.55 { return 148 }
        if scale >= 1.30 { return 136 }
        if scale >= 1.20 { return 122 }
        return 108
    }
}

/// The Clips tab: copy history and files on one card. Drop files anywhere on the
/// page or pick them with +. Tap a clip to copy it again, and drag a file clip out
/// to another app. Files are kept by path; one that has since moved shows as Missing.
struct IslandClipboardView: View {
    @ObservedObject var clipboard: ClipboardService
    let island: IslandState
    var onBack: (() -> Void)?
    /// Adds "Save to Notes" to each entry's menu.
    var saveToNotes: ((ClipboardItem) -> Void)?
    /// Test-only layout override so tests can exercise both card and list
    /// layouts without touching `UserDefaults.droppy`.
    var layoutOverride: String?
    /// Test-only override for the Source app icon setting so tests never touch
    /// `UserDefaults.droppy`.
    var showSourceOverride: Bool?
    /// Snapshot-only override for the type-filter row.
    var showFiltersOverride: Bool?
    /// Injectable announcement sink (defaults to `LiveActivityCenter.shared.announce`).
    var announceFeedback: (@MainActor (String, String, String) -> Void)?
    /// Injectable single-file picker for Locate Original (defaults to `NSOpenPanel`).
    var pickOriginal: (@MainActor (ClipboardItem) -> URL?)?

    @State var copiedID: UUID?
    @State var filterInsertion: Edge = .trailing
    @State var filterRemoval: Edge = .leading
    /// Card views Share… anchors to, found again by clip id when chosen.
    @State var shareAnchors = ClipShare.Anchors()
    /// Passive off-main-actor availability cache for card/row/menu rendering.
    /// Never authorizes Copy, drag, Quick Look or Share (those re-verify live).
    @StateObject var availability: ClipAvailabilityStore
    /// Bounded main-actor cache for source-app badges (`sourceBundleID`).
    @StateObject var sourceIcons: ClipSourceIconCache
    /// Memoized AirDrop capability for passive menu construction (at most once
    /// per Clips mount; clicking Nearby share still re-verifies files live).
    @State var nearbyCapability: ClipNearbyCapability
    @State var isDropTargeted = false
    @FocusState var focus: ClipFocus?
    @State var selectedClipID: ClipboardItem.ID?
    @AppStorage(SettingsKey.clipboardLayout, store: .droppy) var layout = "New clipboard"
    @AppStorage(SettingsKey.clipboardShowFilters, store: .droppy) var showFilters = false
    @AppStorage(SettingsKey.clipboardShowTitles, store: .droppy) var showTitles = true
    @AppStorage(SettingsKey.clipboardShowSource, store: .droppy) var showSource = true
    @AppStorage(SettingsKey.clipboardTags, store: .droppy) var showTags = true
    @AppStorage(SettingsKey.clipboardAutoFocus, store: .droppy) var autoFocus = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.snapshotReduceTransparency) var snapshotReduceTransparency

    static let tint = DroppyUI.Palette.clipCyan
    static let inverseInk = Color(nsColor: .windowBackgroundColor)

    enum ClipFocus: Hashable {
        case search
        case results
    }

    /// What Escape in the Clips search field should do: clear a live search
    /// first, then (on the next press) give up focus so the island root can
    /// treat the following Escape as "close".
    enum ClipSearchEscape: Equatable {
        case clearQuery
        case resignFocus
    }

    static func escapeAction(query: String) -> ClipSearchEscape {
        query.isEmpty ? .resignFocus : .clearQuery
    }

    init(clipboard: ClipboardService, island: IslandState, onBack: (() -> Void)? = nil, saveToNotes: ((ClipboardItem) -> Void)? = nil, availability: ClipAvailabilityStore? = nil, sourceIcons: ClipSourceIconCache? = nil, nearbyCapability: ClipNearbyCapability? = nil, layoutOverride: String? = nil, showSourceOverride: Bool? = nil, showFiltersOverride: Bool? = nil, announceFeedback: (@MainActor (String, String, String) -> Void)? = nil, pickOriginal: (@MainActor (ClipboardItem) -> URL?)? = nil) {
        _clipboard = ObservedObject(wrappedValue: clipboard)
        _availability = StateObject(wrappedValue: availability ?? ClipAvailabilityStore(
            probe: clipboard.fileProbe,
            currentItems: { [weak clipboard] in clipboard?.items ?? [] }
        ))
        _sourceIcons = StateObject(wrappedValue: sourceIcons ?? ClipSourceIconCache())
        _nearbyCapability = State(initialValue: nearbyCapability ?? ClipNearbyCapability())
        self.island = island
        self.onBack = onBack
        self.saveToNotes = saveToNotes
        self.layoutOverride = layoutOverride
        self.showSourceOverride = showSourceOverride
        self.showFiltersOverride = showFiltersOverride
        self.announceFeedback = announceFeedback
        self.pickOriginal = pickOriginal
    }

    var body: some View {
        let filtered = clipboard.filteredItems
        let filteredRevision = clipboard.filteredRevision
        return IslandPageTemplate(
            icon: "doc.on.clipboard.fill",
            iconTint: Self.tint,
            title: L10n.s("Clips"),
            subtitle: clipboard.isPaused
                ? L10n.s("Paused \u{00B7} new copies are not recorded")
                : L10n.f("%lld items \u{00B7} Kept across restarts", clipboard.items.count),
            trailingHeader: { headerControls },
            card: {
                cardContent(filtered)
            }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: acceptDrop)
        .overlay {
            if isDropTargeted { dropHint }
        }
        .onChange(of: focus) { _, focused in
            island.isEditingText = focused == .search
            island.lastInteraction = Date()
        }
        .onChange(of: filteredRevision) { _, _ in
            if let selectedClipID, !clipboard.filteredItems.contains(where: { $0.id == selectedClipID }) {
                self.selectedClipID = nil
            }
        }
        .onChange(of: clipboard.itemsRevision) { _, _ in
            availability.reconcile(with: clipboard.items)
        }
        .onAppear {
            sourceIcons.startObserving()
            guard autoFocus else { return }
            island.makeKey()
            focus = .search
        }
        .onDisappear {
            island.isEditingText = false
            availability.cancelAll()
            sourceIcons.stopObserving()
        }
        .animation(ListMotion.animation(.spring(response: SettingsKey.springResponse(forKey: SettingsKey.clipboardAnimationSpeed), dampingFraction: 0.85), reduceMotion: reduceMotion), value: filteredRevision)
    }

    // MARK: Header

    var headerControls: some View {
        HStack(spacing: 6) {
            if let onBack {
                headerButton("chevron.left", tint: Color.primary.opacity(0.8), help: L10n.s("Back")) { onBack() }
            }
            headerButton("plus", tint: Self.tint, help: L10n.s("Add files to Clips"), action: chooseFiles)
            headerButton(
                clipboard.isPaused ? "play.fill" : "pause.fill",
                tint: clipboard.isPaused ? DroppyUI.amber : Color.secondary,
                help: clipboard.isPaused ? L10n.s("Resume clipboard history") : L10n.s("Pause clipboard tracking")
            ) {
                clipboard.isPaused.toggle()
            }
            if clipboard.canUndoClear {
                headerButton("arrow.uturn.backward", tint: DroppyUI.mint, help: L10n.s("Undo clear")) {
                    clipboard.undoClear()
                    LiveActivityCenter.shared.announce(L10n.s("Clipboard clear undone"), symbol: "arrow.uturn.backward", tint: DroppyUI.successHex)
                }
            }
            headerButton("trash", tint: Color.secondary, help: L10n.s("Clear history (pinned clips stay)")) {
                clipboard.clearAll()
                if clipboard.canUndoClear {
                    LiveActivityCenter.shared.announce(L10n.s("Clipboard cleared · undo available"), symbol: "arrow.uturn.backward", tint: DroppyUI.amberHex)
                }
            }
        }
    }

    func headerButton(
        _ symbol: String, tint: Color, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .liquidGlassPill(
                    in: Circle(),
                    tint: symbol == "plus" ? Self.tint : nil,
                    interactive: true,
                    darkVeil: 0.18
                )
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(help)
        .help(help)
    }

    // MARK: Card

    func cardContent(_ filtered: [ClipboardItem]) -> some View {
        VStack(spacing: 8) {
            searchField(filtered: filtered)
            if showFiltersOverride ?? showFilters { filterPills }
            results(filtered)
                .id(clipboard.selectedFilter)
                .transition(filterTransition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// A filter switch slides the results in; Reduce Motion fades them instead.
    var filterTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .move(edge: filterInsertion).combined(with: .opacity),
                removal: .move(edge: filterRemoval).combined(with: .opacity)
            )
    }

    @ViewBuilder
    func results(_ filtered: [ClipboardItem]) -> some View {
        if clipboard.historyUnavailable {
            ClipboardHistoryRecoveryState(retry: clipboard.reloadHistory)
        } else if clipboard.items.isEmpty {
            emptyState
        } else if filtered.isEmpty {
            EmptyState(icon: "magnifyingglass", title: L10n.s("No matching clips"), subtitle: L10n.s("Try another search or filter"))
        } else if (layoutOverride ?? layout) == "New clipboard" {
            let columns = ClipboardCardLayout.columnCount(scale: DroppyUI.typeScale)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: ClipboardCardLayout.gridColumns(scale: DroppyUI.typeScale), spacing: 8) {
                        ForEach(filtered) { item in
                            clipCard(item)
                                .id(item.id)
                        }
                    }
                    .padding(2)
                    .padding(.bottom, 20)
                }
                .bottomScrollFade(18)
                .onChange(of: selectedClipID) { _, id in
                    guard let id else { return }
                    withAnimation(ListMotion.animation(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) {
                        proxy.scrollTo(id)
                    }
                }
                .focusable()
                .focused($focus, equals: .results)
                .onKeyPress(phases: .down) { press in
                    handleClipListKey(press, filtered: filtered, columns: columns)
                }
            }
        } else {
            let firstID = filtered.first?.id
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { item in
                            VStack(spacing: 0) {
                                if item.id != firstID {
                                    NotchHairline()
                                        .padding(.leading, 32)
                                        .padding(.trailing, 10)
                                }
                                clipRow(item)
                            }
                            .id(item.id)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .notchSurface(corner: 14)
                    .padding(.top, 2)
                    .padding(.bottom, 16)
                }
                .bottomScrollFade(18)
                .onChange(of: selectedClipID) { _, id in
                    guard let id else { return }
                    withAnimation(ListMotion.animation(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) {
                        proxy.scrollTo(id)
                    }
                }
                .focusable()
                .focused($focus, equals: .results)
                .onKeyPress(phases: .down) { press in
                    handleClipListKey(press, filtered: filtered, columns: 1)
                }
            }
        }
    }

    func searchField(filtered: [ClipboardItem]) -> some View {
        let searchFocused = focus == .search
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9))
                .foregroundStyle(Color.secondary)
            TextField(L10n.s("Search clips"), text: $clipboard.searchQuery)
                .textFieldStyle(.plain)
                .font(DroppyUI.captionFont())
                .frame(height: DroppyUI.scaled(12))
                .foregroundStyle(Color.primary)
                .focused($focus, equals: .search)
                // Escape clears the search before it leaves the field; a
                // second Escape, with the field no longer focused, reaches the
                // island root and collapses it.
                .onKeyPress(.escape) {
                    switch Self.escapeAction(query: clipboard.searchQuery) {
                    case .clearQuery:
                        clipboard.searchQuery = ""
                    case .resignFocus:
                        focus = nil
                    }
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard !filtered.isEmpty else { return .ignored }
                    if selectedClipID == nil || !filtered.contains(where: { $0.id == selectedClipID }) {
                        selectedClipID = filtered.first?.id
                    }
                    focus = .results
                    return .handled
                }
                .accessibilityLabel(L10n.s("Search clips"))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(searchFocused ? 0.38 : 0.28))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            searchFocused ? LiquidGlassRim.pill(tint: Self.tint) : LiquidGlassRim.card(),
                            lineWidth: 0.6
                        )
                }
        }
        .animation(ListMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion), value: searchFocused)
    }

    var filterPills: some View {
        HStack(spacing: 6) {
            ForEach(ClipboardItemType.allCases, id: \.self) { type in
                let isSelected = clipboard.selectedFilter == type
                Button {
                    let oldIndex = ClipboardItemType.allCases.firstIndex(of: clipboard.selectedFilter) ?? 0
                    let newIndex = ClipboardItemType.allCases.firstIndex(of: type) ?? 0
                    filterInsertion = newIndex >= oldIndex ? .trailing : .leading
                    filterRemoval = newIndex >= oldIndex ? .leading : .trailing
                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                        clipboard.selectedFilter = type
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(type.rawValue.capitalized)
                            .font(DroppyUI.captionFont(isSelected ? .bold : .medium))
                        Text("\(clipboard.count(for: type))")
                            .font(DroppyUI.captionFont(.bold))
                            .foregroundStyle(isSelected ? Self.inverseInk.opacity(0.7) : Color.secondary)
                    }
                    .foregroundStyle(isSelected ? Self.inverseInk : Color.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(isSelected ? Color.primary : Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer()
        }
    }

    /// ↑/↓ move by one visual row in the grid (one clip in the list), ←/→
    /// move sideways where a grid has sideways neighbours, Return/Space copy
    /// the selected clip, and Escape first clears selection then returns to
    /// the search field. The scroll view owns focus; the selected row/card
    /// carries the visible ring so the large hit target remains one stop.
    func handleClipListKey(_ press: KeyPress, filtered: [ClipboardItem], columns: Int) -> KeyPress.Result {
        guard focus == .results else { return .ignored }
        island.lastInteraction = Date()
        switch press.key {
        case .return, .space:
            guard let selectedClipID, let item = filtered.first(where: { $0.id == selectedClipID }) else { return .ignored }
            copy(item)
        case .escape:
            if selectedClipID != nil {
                selectedClipID = nil
            } else {
                focus = .search
            }
        default:
            let ids = clipboard.filteredItemIDs
            guard let target = ClipKeyboardNavigation.targetID(ids: ids, selected: selectedClipID, key: press.key, columns: columns) else {
                return .ignored
            }
            selectedClipID = target
        }
        return .handled
    }

    var emptyState: some View {
        EmptyState(
            icon: "tray.and.arrow.down",
            title: L10n.s("Nothing here yet"),
            subtitle: L10n.s("Copy text or an image, or drop files on this page"),
            actionTitle: L10n.s("Choose files…"),
            action: chooseFiles,
            accent: Self.tint,
            actionHint: L10n.s("Opens a file picker and adds the selected files to Clips.")
        )
    }

    var dropHint: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Self.tint, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .background(
                Color(nsColor: .windowBackgroundColor).opacity(0.72),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(L10n.s("Drop to add to Clips"))
                        .font(DroppyUI.bodyFont(.semibold))
                }
                .foregroundStyle(Self.tint)
            }
            .padding(4)
            .allowsHitTesting(false)
    }

    // MARK: Cards

    /// The "New clipboard" layout, after Droppy's cards: what it is and how long
    /// ago along the top, the clip itself in the middle, one fact at the foot.
}
