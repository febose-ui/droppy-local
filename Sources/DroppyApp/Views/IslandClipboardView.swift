import SwiftUI
import ImageIO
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

    @State private var copiedID: UUID?
    @State private var filterInsertion: Edge = .trailing
    @State private var filterRemoval: Edge = .leading
    /// Card views Share… anchors to, found again by clip id when chosen.
    @State private var shareAnchors = ClipShare.Anchors()
    /// Passive off-main-actor availability cache for card/row/menu rendering.
    /// Never authorizes Copy, drag, Quick Look or Share (those re-verify live).
    @StateObject private var availability: ClipAvailabilityStore
    /// Bounded main-actor cache for source-app badges (`sourceBundleID`).
    @StateObject private var sourceIcons: ClipSourceIconCache
    /// Memoized AirDrop capability for passive menu construction (at most once
    /// per Clips mount; clicking Nearby share still re-verifies files live).
    @State private var nearbyCapability: ClipNearbyCapability
    @State private var isDropTargeted = false
    @FocusState private var searchFocused: Bool
    @AppStorage(SettingsKey.clipboardLayout, store: .droppy) private var layout = "New clipboard"
    @AppStorage(SettingsKey.clipboardShowFilters, store: .droppy) private var showFilters = false
    @AppStorage(SettingsKey.clipboardShowTitles, store: .droppy) private var showTitles = true
    @AppStorage(SettingsKey.clipboardShowSource, store: .droppy) private var showSource = true
    @AppStorage(SettingsKey.clipboardTags, store: .droppy) private var showTags = true
    @AppStorage(SettingsKey.clipboardAutoFocus, store: .droppy) private var autoFocus = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tint = DroppyUI.Palette.clipCyan
    private static let inverseInk = Color(nsColor: .windowBackgroundColor)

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
    private static let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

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
        .onChange(of: searchFocused) { _, focused in
            island.isEditingText = focused
            island.lastInteraction = Date()
        }
        .onChange(of: clipboard.items) { _, newItems in
            availability.reconcile(with: newItems)
        }
        .onAppear {
            sourceIcons.startObserving()
            guard autoFocus else { return }
            island.makeKey()
            searchFocused = true
        }
        .onDisappear {
            island.isEditingText = false
            availability.cancelAll()
            sourceIcons.stopObserving()
        }
        .animation(ListMotion.animation(.spring(response: SettingsKey.springResponse(forKey: SettingsKey.clipboardAnimationSpeed), dampingFraction: 0.85), reduceMotion: reduceMotion), value: filtered.map(\.id))
    }

    // MARK: Header

    private var headerControls: some View {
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

    private func headerButton(
        _ symbol: String, tint: Color, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(help)
        .help(help)
    }

    // MARK: Card

    private func cardContent(_ filtered: [ClipboardItem]) -> some View {
        VStack(spacing: 8) {
            searchField
            if showFiltersOverride ?? showFilters { filterPills }
            results(filtered)
                .id(clipboard.selectedFilter)
                .transition(filterTransition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// A filter switch slides the results in; Reduce Motion fades them instead.
    private var filterTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .move(edge: filterInsertion).combined(with: .opacity),
                removal: .move(edge: filterRemoval).combined(with: .opacity)
            )
    }

    @ViewBuilder
    private func results(_ filtered: [ClipboardItem]) -> some View {
        if clipboard.historyUnavailable {
            ClipboardHistoryRecoveryState(retry: clipboard.reloadHistory)
        } else if clipboard.items.isEmpty {
            emptyState
        } else if filtered.isEmpty {
            EmptyState(icon: "magnifyingglass", title: L10n.s("No matching clips"), subtitle: L10n.s("Try another search or filter"))
        } else if (layoutOverride ?? layout) == "New clipboard" {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: Self.gridColumns, spacing: 8) {
                    ForEach(filtered) { clipCard($0) }
                }
                .padding(2)
                .padding(.bottom, 20)
            }
            .bottomScrollFade(18)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    ForEach(filtered) { item in
                        clipRow(item)
                    }
                }
                .padding(.bottom, 16)
            }
            .bottomScrollFade(18)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9))
                .foregroundStyle(Color.secondary)
            TextField(L10n.s("Search clips"), text: $clipboard.searchQuery)
                .textFieldStyle(.plain)
                .font(DroppyUI.captionFont())
                .foregroundStyle(Color.primary)
                .focused($searchFocused)
                // Escape clears the search before it leaves the field; a
                // second Escape, with the field no longer focused, reaches the
                // island root and collapses it.
                .onKeyPress(.escape) {
                    switch Self.escapeAction(query: clipboard.searchQuery) {
                    case .clearQuery:
                        clipboard.searchQuery = ""
                    case .resignFocus:
                        searchFocused = false
                    }
                    return .handled
                }
                .accessibilityLabel(L10n.s("Search clips"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .notchSurface(tint: searchFocused ? Self.tint : nil, highlighted: searchFocused, corner: 9)
        .animation(ListMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion), value: searchFocused)
    }

    private var filterPills: some View {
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

    private var emptyState: some View {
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

    private var dropHint: some View {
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
    private func clipCard(_ item: ClipboardItem) -> some View {
        let status = availability.status(for: item)
        let fingerprint = ClipRowFingerprint(
            item: item,
            status: status,
            copied: copiedID == item.id,
            showTitles: showTitles,
            showTags: showTags,
            showSource: showSourceOverride ?? showSource,
            sourceRevision: sourceIcons.revision,
            canLocate: clipboard.canLocateOriginal(item),
            nearbyAvailable: false,
            savesToNotes: saveToNotes != nil,
            reduceMotion: reduceMotion
        )
        return ClipRowRender(fingerprint: fingerprint) {
            clipCardContent(item, status: status)
        }
    }

    private func clipCardContent(_ item: ClipboardItem, status: ClipFileAvailability) -> some View {
        let missing = status == .missing
        let copied = copiedID == item.id
        let kind = ClipKind.of(item)
        let swatch = kind.swatch
        // Chips sit on a picture or a colour as white pills, as Droppy's do.
        // An image clip waits for its passive availability check before loading
        // art so unverified or slow files aren't read synchronously in body.
        let onArt = (kind == .image && status == .available) || swatch != nil
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        // The artwork is decoded off the main thread at the size the card
        // draws it; a full-resolution screenshot decode used to run here in
        // the body (see ClipArtwork).
        let artPath = kind == .image && status == .available ? item.text : ""
        return ClipCardArt(path: artPath) { art in
            ZStack {
                cardPreview(item, kind: kind, missing: missing, image: art.image)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: 108)
            .background(swatch.map { Color(nsColor: $0) } ?? DroppyUI.Palette.deepCardSurface, in: shape)
            .overlay(alignment: .bottom) {
                cardFooter(item, kind: kind, missing: missing, copied: copied, pixelSize: art.pixelSize, swatch: swatch)
            }
            .overlay { groupDragOverlay(item, availability: status) }
            .overlay(alignment: .top) { cardHeader(item, kind: kind, onArt: onArt, availability: status) }
            .overlay {
                shape.strokeBorder(
                    copied ? Self.tint.opacity(0.9) : Color.white.opacity(item.isPinned ? 0.24 : 0.08),
                    lineWidth: copied ? 1.5 : 0.75
                )
            }
            .clipShape(shape)
            .modifier(HoverSheen(radius: 12, amount: 0.04))
            .background { shareAnchor(item) }
            .contentShape(shape)
            .onTapGesture { copy(item) }
            .onDrag { dragProvider(for: item) }
            .contextMenu { clipMenu(item, availability: status) }
            .help(item.text)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(cardAccessibilityLabel(item, kind: kind, status: status, copied: copied))
            .accessibilityHint(L10n.s("Copies this clip to the clipboard"))
            .accessibilityAction(named: L10n.s("Copy clip")) { copy(item) }
        }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
    }

    private func cardHeader(_ item: ClipboardItem, kind: ClipKind, onArt: Bool, availability status: ClipFileAvailability) -> some View {
        let ink: Color = onArt ? .black : Color.primary
        let fill: Color = onArt ? .white.opacity(0.92) : .clear
        return HStack(spacing: 3) {
            if showTitles || (showTags && item.tag != nil) {
                HStack(spacing: 3) {
                    if (showSourceOverride ?? showSource), let icon = sourceIcon(item) {
                        Image(nsImage: icon).resizable().frame(width: 11, height: 11)
                            .accessibilityHidden(true)
                    }
                    Text(showTags ? (item.tag ?? kind.label) : kind.label)
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(ink.opacity(onArt ? 1 : 0.85))
                    Text(L10n.f("\u{00B7} %@", ClipKind.ago(item.date)))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(ink.opacity(onArt ? 0.58 : 0.45))
                }
                .lineLimit(1)
                .padding(.horizontal, onArt ? 5 : 2)
                .frame(height: 17)
                .background(fill, in: Capsule())
            }
            Spacer(minLength: 0)
            if item.isStarred {
                Image(systemName: "star.fill").font(.system(size: 7.5)).foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)
            }
            if item.isPinned {
                Image(systemName: "pin.fill").font(.system(size: 7.5)).foregroundStyle(onArt ? .black.opacity(0.7) : Color.primary.opacity(0.75))
                    .accessibilityHidden(true)
            }
            Menu { clipMenu(item, availability: status) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(ink.opacity(onArt ? 0.8 : 0.55))
                    .frame(width: 18, height: 17)
                    .background(fill, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.f("More options for %@", ClipIntakePresentation.title(for: item)))
            .help(L10n.s("More options for this clip"))
        }
        .padding(.horizontal, 6)
        .padding(.top, 5)
    }

    /// A file card is announced by its file name and state, not just its kind;
    /// other cards keep the kind, age and pin/star facts.
    private func cardAccessibilityLabel(_ item: ClipboardItem, kind: ClipKind,
                                        status: ClipFileAvailability, copied: Bool) -> String {
        if item.type == .files || item.type == .images {
            return ClipIntakePresentation.accessibilityLabel(for: item, availability: status, copied: copied)
        }
        var label = IslandAccessibility.clip(kind: kind.label, ago: ClipKind.ago(item.date),
                                             pinned: item.isPinned, starred: item.isStarred)
        if copied { label += ", " + L10n.s("Copied") }
        return label
    }

    @ViewBuilder
    private func cardPreview(_ item: ClipboardItem, kind: ClipKind, missing: Bool, image: NSImage?) -> some View {
        if missing {
            VStack(alignment: .leading, spacing: 3) {
                Text(ClipIntakePresentation.title(for: item))
                    .font(DroppyUI.captionFont(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let context = ClipIntakePresentation.context(for: item, availability: .missing) {
                    Text(context)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.amber)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 28)
        } else {
            switch kind {
            case .image:
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, 6)
                }
            case .file:
                // Type-based icon from the filename extension only; never calls
                // NSWorkspace.icon(forFile:) on the path during render so slow
                // volumes, pending files, and replaced files aren't read on disk.
                Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                    .resizable()
                    .frame(width: 34, height: 34)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .link:
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Self.tint)
                    .frame(width: 30, height: 30)
                    .background(Self.tint.opacity(0.16), in: Circle())
                    .overlay { Circle().strokeBorder(Self.tint.opacity(0.28), lineWidth: 0.75) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .color(let hex):
                Text(hex)
                    .font(DroppyUI.font(DroppyUI.TextSize.emphasis, .bold, rounded: true))
                    .foregroundStyle(kind.swatchInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .text, .code:
                Text(item.previewText)
                    .font(kind == .code ? DroppyUI.mono(9) : DroppyUI.captionFont(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .padding(.top, 28)
                    .padding(.bottom, 20)
            }
        }
    }

    @ViewBuilder
    private func cardFooter(_ item: ClipboardItem, kind: ClipKind, missing: Bool, copied: Bool, pixelSize: (width: Int, height: Int)?, swatch: NSColor?) -> some View {
        let ink: Color = swatch != nil ? kind.swatchInk.opacity(0.7) : Color.primary.opacity(0.55)
        Group {
            if copied {
                footerPill(L10n.s("Copied"), strong: true)
            } else if missing {
                if clipboard.canLocateOriginal(item) {
                    Button { performLocateOriginal(item) } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 7.5, weight: .semibold))
                            Text(L10n.s("Locate Original…"))
                        }
                        .foregroundStyle(DroppyUI.amber)
                        .padding(.horizontal, 6)
                        .frame(height: 15)
                        .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Locate Original…"))
                } else {
                    Text(L10n.s("Missing"))
                        .foregroundStyle(DroppyUI.amber)
                        .padding(.horizontal, 6)
                        .frame(height: 15)
                        .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                        .help(L10n.s("A file is missing. Check its location in Finder."))
                }
            } else if kind == .image {
                if let size = pixelSize {
                    footerPill(L10n.f("%lld \u{00D7} %lld", size.width, size.height), strong: false)
                } else {
                    HStack(spacing: 6) {
                        Text(ClipIntakePresentation.title(for: item))
                            .truncationMode(.middle)
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 4)
                        if let context = ClipIntakePresentation.shortContext(for: item) {
                            Text(context)
                                .truncationMode(.middle)
                                .foregroundStyle(Color.secondary)
                                .layoutPriority(-1)
                        }
                    }
                    .foregroundStyle(ink)
                }
            } else if kind == .file {
                HStack(spacing: 6) {
                    Text(ClipIntakePresentation.title(for: item))
                        .truncationMode(.middle)
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 4)
                    if let context = ClipIntakePresentation.shortContext(for: item) {
                        Text(context)
                            .truncationMode(.middle)
                            .foregroundStyle(Color.secondary)
                            .layoutPriority(-1)
                    }
                }
                .foregroundStyle(ink)
            } else {
                Text(kind.footnote(for: item.text))
                    .truncationMode(.middle)
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: kind == .link ? .leading : .center)
            }
        }
        .font(DroppyUI.captionFont(.medium))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    private func footerPill(_ text: String, strong: Bool) -> some View {
        Text(text)
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(strong ? .white : Color.primary)
            .padding(.horizontal, 6)
            .frame(height: 15)
            .background(strong ? AnyShapeStyle(Self.tint) : AnyShapeStyle(Color.primary.opacity(0.12)), in: Capsule())
    }

    private func sourceIcon(_ item: ClipboardItem) -> NSImage? {
        sourceIcons.icon(forBundleID: item.sourceBundleID)
    }

    @ViewBuilder
    private func clipMenu(_ item: ClipboardItem, availability status: ClipFileAvailability) -> some View {
        if let link = MeetingLinks.meetingURL(in: item.text), let provider = MeetingLinks.provider(for: link) {
            Button(L10n.f("Join %@ meeting", provider)) { MeetingLinks.join(link) }
            Divider()
        }
        if item.type == .files || item.type == .images, status == .missing, clipboard.canLocateOriginal(item) {
            Button { performLocateOriginal(item) } label: {
                Label(L10n.s("Locate Original…"), systemImage: "magnifyingglass")
            }
            Divider()
        }
        // Passive availability decides whether to show file menu items without
        // blocking render on disk reads; every button still looks the clip up
        // by id and re-verifies every file live on disk when chosen.
        if item.type == .files || item.type == .images, status != .missing {
            let urls = item.fileURLs
            if urls.count > 1 {
                Menu(L10n.s("Quick Look")) {
                    ForEach(urls.indices, id: \.self) { index in
                        Button(urls[index].lastPathComponent) {
                            withVerifiedFiles(item) { if index < $0.count { FilePreviewWindow.shared.show($0[index]) } }
                        }
                    }
                }
            } else {
                Button(L10n.s("Quick Look")) { withVerifiedFiles(item) { FilePreviewWindow.shared.show($0[0]) } }
            }
            Button { share(item) } label: { Label(L10n.s("Share…"), systemImage: "square.and.arrow.up") }
            Button(L10n.s("Share with Droppy…")) { withVerifiedFiles(item) { SharePanelController.shared.show(urls: $0) } }
            if !urls.isEmpty, nearbyCapability.isAvailable {
                Button(L10n.s("Nearby share")) { performNearbyShare(item) }
            }
            Divider()
        }
        if let saveToNotes, item.type != .images {
            Button(L10n.s("Save to Notes")) { saveToNotes(item) }
        }
        Button(item.isPinned ? L10n.s("Unpin") : L10n.s("Pin")) { clipboard.togglePin(item) }
        Button(item.isStarred ? L10n.s("Remove from Favorites") : L10n.s("Add to Favorites")) { clipboard.toggleStar(item) }
        if showTags {
            Menu(L10n.s("Tag")) {
                ForEach(ClipboardService.tags, id: \.self) { tag in
                    Button(tag) { clipboard.setTag(tag, on: item) }
                }
                if item.tag != nil {
                    Divider()
                    Button(L10n.s("Remove Tag")) { clipboard.setTag(nil, on: item) }
                }
            }
        }
        Divider()
        Button(L10n.s("Remove"), role: .destructive) { clipboard.removeItem(item) }
    }

    // MARK: Rows

    private func clipRow(_ item: ClipboardItem) -> some View {
        let status = availability.status(for: item)
        let fingerprint = ClipRowFingerprint(
            item: item,
            status: status,
            copied: copiedID == item.id,
            showTitles: showTitles,
            showTags: showTags,
            showSource: showSourceOverride ?? showSource,
            sourceRevision: sourceIcons.revision,
            canLocate: clipboard.canLocateOriginal(item),
            nearbyAvailable: false,
            savesToNotes: saveToNotes != nil,
            reduceMotion: reduceMotion
        )
        return ClipRowRender(fingerprint: fingerprint) {
            clipRowContent(item, status: status)
        }
    }

    private func clipRowContent(_ item: ClipboardItem, status: ClipFileAvailability) -> some View {
        let missing = status == .missing
        let copied = copiedID == item.id
        let title = ClipIntakePresentation.title(for: item)
        let context = ClipIntakePresentation.context(for: item, availability: status)

        return HStack(spacing: 8) {
            Image(systemName: iconName(for: item))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(item.isPinned ? Self.tint : Color.secondary)
                .frame(width: 16, height: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(item.type == .code ? DroppyUI.mono(9) : DroppyUI.captionFont(.semibold))
                        .foregroundStyle(missing ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if missing {
                        TagPill(text: L10n.s("Missing"), tint: DroppyUI.amber)
                            .help(L10n.s("A file is missing. Check its location in Finder."))
                    }
                }
                if let context {
                    Text(context)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(missing ? DroppyUI.amber : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(context)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { groupDragOverlay(item, availability: status) }

            if missing {
                if clipboard.canLocateOriginal(item) {
                    Button { performLocateOriginal(item) } label: {
                        Label(L10n.s("Locate…"), systemImage: "magnifyingglass")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DroppyUI.amber.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Locate Original…"))
                    .accessibilityLabel(L10n.s("Locate Original…"))
                    .accessibilityHint(L10n.s("Choose the moved original file explicitly."))
                }
            }
            if showTags, let tag = item.tag {
                TagPill(text: tag, tint: Self.tint)
            }
            if (showSourceOverride ?? showSource), let icon = sourceIcon(item) {
                Image(nsImage: icon).resizable().frame(width: 13, height: 13)
                    .accessibilityHidden(true)
            }

            Text(copied ? L10n.s("Copied") : item.timeFormatted)
                .font(DroppyUI.captionFont(copied ? .bold : .medium))
                .foregroundStyle(copied ? Self.tint : Color.secondary)
                .monospacedDigit()

            rowButton(
                item.isPinned ? "pin.fill" : "pin",
                tint: item.isPinned ? Self.tint : Color.secondary,
                help: item.isPinned ? L10n.s("Unpin") : L10n.s("Pin")
            ) {
                clipboard.togglePin(item)
            }

            Menu { clipMenu(item, availability: status) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(L10n.f("More options for %@", title))
            .help(L10n.s("More options for this clip"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .modifier(HoverRowStyle(base: item.isPinned ? 0.07 : 0.035, radius: 9))
        .overlay {
            if missing {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(DroppyUI.amber.opacity(0.35), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
        .background { shareAnchor(item) }
        .contentShape(Rectangle())
        .onTapGesture { copy(item) }
        .onDrag { dragProvider(for: item) }
        .contextMenu { clipMenu(item, availability: status) }
        .help(item.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ClipIntakePresentation.accessibilityLabel(for: item, availability: status, copied: copied))
        .accessibilityHint(L10n.s("Copies this clip to the clipboard"))
        .accessibilityAction(named: L10n.s("Copy clip")) { copy(item) }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
    }

    private func rowButton(_ symbol: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(help)
        .help(help)
    }

    private func iconName(for item: ClipboardItem) -> String {
        switch item.type {
        case .images: return "photo"
        case .files: return "doc"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .all: return item.text.hasPrefix("http") ? "link" : "text.alignleft"
        }
    }

    @ViewBuilder private func groupDragOverlay(_ item: ClipboardItem, availability status: ClipFileAvailability) -> some View {
        if item.fileURLs.count > 1, status != .missing {
            // Checked live when the drag starts: cached or pending state never
            // authorizes a drag; a member moved or replaced cancels the drag.
            TrayDragSource(url: item.fileURLs[0], additionalURLs: Array(item.fileURLs.dropFirst()), onClick: { copy(item) },
                           urlProvider: { verifiedGroupURLsForDrag(item) }) {}
        }
    }

    private func verifiedGroupURLsForDrag(_ item: ClipboardItem) -> [URL] {
        guard let live = clipboard.items.first(where: { $0.id == item.id }) else { return [] }
        guard let urls = live.verifiedFileURLs(using: clipboard.fileProbe) else {
            availability.markMissingIfCurrent(live)
            return []
        }
        return urls
    }

    private func dragProvider(for item: ClipboardItem) -> NSItemProvider {
        // Groups use the native multi-item drag surface, never a one-file fallback.
        if item.fileURLs.count > 1 { return NSItemProvider() }
        switch item.type {
        case .files, .images:
            // Asked live when the drag starts, so cached passive availability
            // never authorizes dragging a file replaced since render.
            guard let live = clipboard.items.first(where: { $0.id == item.id }) else { return NSItemProvider() }
            guard let url = live.verifiedFileURLs(using: clipboard.fileProbe)?.first else {
                availability.markMissingIfCurrent(live)
                return NSItemProvider()
            }
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        case .all, .code:
            return NSItemProvider(object: item.text as NSString)
        }
    }

    // MARK: Actions

    /// Copies the clip and flashes "Copied" on its row. A missing file can't be copied.
    private func copy(_ item: ClipboardItem) {
        let live = clipboard.items.first(where: { $0.id == item.id }) ?? item
        guard !clipboard.isMissing(live), clipboard.copyToClipboard(live) else {
            availability.markMissingIfCurrent(live)
            LiveActivityCenter.shared.announce(L10n.s("A file is missing. Check its location in Finder."), symbol: "doc.badge.ellipsis", tint: DroppyUI.amberHex)
            return
        }
        withAnimation(ListMotion.animation(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) { copiedID = item.id }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard copiedID == item.id else { return }
            withAnimation(ListMotion.animation(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) { copiedID = nil }
        }
    }

    /// Runs a file action only if the clip is still in Clips and its files
    /// are still the ones copied, checked now rather than when the menu opened.
    private func withVerifiedFiles(_ item: ClipboardItem, _ action: ([URL]) -> Void) {
        switch ClipShare.resolve(item, in: clipboard) {
        case .success(let urls): action(urls)
        case .failure(let reason):
            if reason == .missing, let live = clipboard.items.first(where: { $0.id == item.id }) {
                availability.markMissingIfCurrent(live)
            }
            emitFeedback(reason)
        }
    }

    /// Nearby share menu action: verifies every file live on disk first, hands
    /// off to AirDrop, and surfaces actionable feedback if the OS refuses
    /// without marking a valid clip Missing or claiming transfer success.
    func performNearbyShare(_ item: ClipboardItem) {
        switch ClipShare.shareNearby(item, in: clipboard, perform: { nearbyCapability.share($0) }) {
        case .presented:
            // OS accepted the handoff; do not claim transfer success.
            break
        case .blocked(let reason):
            if reason == .missing, let live = clipboard.items.first(where: { $0.id == item.id }) {
                availability.markMissingIfCurrent(live)
            }
            emitFeedback(reason)
        }
    }

    /// User-initiated Locate Original repair for a missing modern single-file clip.
    @discardableResult
    func performLocateOriginal(_ item: ClipboardItem) -> ClipLocateOriginal.Outcome {
        let outcome = ClipLocateOriginal.run(item: item, in: clipboard,
                                             pick: pickOriginal ?? ClipLocateOriginal.pickFile(for:))
        switch outcome {
        case .cancelled:
            break
        case .repaired(let updated, let fb):
            availability.reconcile(with: clipboard.items)
            _ = availability.scheduleCheckIfNeeded(for: updated)
            emitFeedback(title: fb.title, symbol: fb.symbol, tint: fb.tint)
        case .refused(_, let fb):
            emitFeedback(title: fb.title, symbol: fb.symbol, tint: fb.tint)
        }
        return outcome
    }

    private func emitFeedback(_ reason: ClipShare.Blocked) {
        let msg = ClipShare.feedback(for: reason)
        emitFeedback(title: msg.title, symbol: msg.symbol, tint: msg.tint)
    }

    private func emitFeedback(title: String, symbol: String, tint: String) {
        if let announceFeedback {
            announceFeedback(title, symbol, tint)
        } else {
            LiveActivityCenter.shared.announce(title, symbol: symbol, tint: tint)
        }
    }

    /// Share…: the system picker for the clip's current, verified files,
    /// anchored to its card; otherwise the usual missing-file message.
    private func share(_ item: ClipboardItem) {
        if case .blocked(let reason) = ClipShare.share(item, in: clipboard, anchor: shareAnchors.view(for: item.id)) {
            if reason == .missing, let live = clipboard.items.first(where: { $0.id == item.id }) {
                availability.markMissingIfCurrent(live)
            }
            emitFeedback(reason)
        }
    }

    @ViewBuilder private func shareAnchor(_ item: ClipboardItem) -> some View {
        if item.type == .files || item.type == .images {
            ClipShare.Anchor(clipID: item.id, anchors: shareAnchors)
        }
    }

    /// Files dropped anywhere on the page become clips. Other kinds of drop are refused.
    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        clipboard.acceptDrop(providers)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.prompt = L10n.s("Add to Clips")
        // The island sits above modal panels, so lift the picker over it.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        clipboard.addFiles(panel.urls)
    }
}

/// The card's artwork, decoded off the main thread at the size the card draws
/// it. `NSImage(contentsOfFile:)` in the card body decoded whole screenshots
/// (tens of megabytes per card) during rendering; ImageIO's thumbnailer never
/// decodes the full bitmap, and the source's true pixel size is read without
/// decoding at all so the footer still describes the original.
enum ClipArtwork {
    /// A grid card is about 140pt wide; this covers 3x with headroom.
    /// Decoding larger thumbnails defeats the bounded cache: a handful of
    /// 1280px cards already exceeds the memory budget, so ordinary scrolling
    /// evicts and decodes the same files again.
    static let cardPixels = 448

    struct Art {
        let image: NSImage?
        let pixelSize: (width: Int, height: Int)?
    }

    static func loadSync(path: String) -> Art {
        guard !path.isEmpty else { return Art(image: nil, pixelSize: nil) }
        let loaded = ImageDownsampler.imageAndPixelSize(atPath: path, maxPixels: cardPixels)
        return Art(image: loaded.image, pixelSize: loaded.pixelSize)
    }

    static func load(path: String) async -> Art {
        guard !path.isEmpty else { return Art(image: nil, pixelSize: nil) }
        return await Task.detached(priority: .utility) {
            loadSync(path: path)
        }.value
    }

    /// ImageIO properties only; no pixel decode. Runs off the main thread.
    static func pixelSize(atPath path: String) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }
}

/// Owns one card's artwork state so the decode never runs in a SwiftUI body.
/// A path change (a different clip at the same grid slot) restarts the load;
/// a cancelled load (the card scrolled away or moved) publishes nothing.
struct ClipCardArt<Content: View>: View {
    let path: String
    @State var art: ClipArtwork.Art
    let content: (ClipArtwork.Art) -> Content

    init(path: String, content: @escaping (ClipArtwork.Art) -> Content) {
        self.path = path
        self.content = content
        _art = State(initialValue: Self.seededArt(path: path))
    }

    static func seededArt(path: String) -> ClipArtwork.Art {
        ClipArtworkMemo.art(for: path) ?? ClipArtwork.Art(image: nil, pixelSize: nil)
    }

    var body: some View {
        content(art)
            .task(id: path) {
                let loaded = await ClipThumbnailStore.shared.load(path: path)
                guard !Task.isCancelled else { return }
                ClipArtworkMemo.remember(loaded, for: path)
                art = loaded
            }
    }
}
