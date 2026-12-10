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

/// Recoverable encrypted-history failure shown wherever file clips are read.
/// It gives one direct retry and one route to the encryption controls; the
/// saved ciphertext is left untouched unless recovery succeeds.
struct ClipboardHistoryRecoveryState: View {
    let retry: () -> Void

    var body: some View {
        EmptyState(
            icon: "lock.trianglebadge.exclamationmark",
            title: L10n.s("Clips are locked"),
            subtitle: L10n.s("The saved history can't be decrypted with the Keychain key available now. Nothing was overwritten."),
            actionTitle: L10n.s("Retry"),
            action: retry,
            secondaryActionTitle: L10n.s("Open Clipboard Settings"),
            secondaryAction: {
                NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.clipboard)
            }
        )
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
    /// Test/snapshot override for the type-filter row so a render can show it
    /// without writing the owner's `settings.clipboard.showFilters`.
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
    @FocusState var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage(SettingsKey.clipboardLayout, store: .droppy) var layout = "New clipboard"
    @AppStorage(SettingsKey.clipboardShowFilters, store: .droppy) var showFilters = false
    @AppStorage(SettingsKey.clipboardShowTitles, store: .droppy) var showTitles = true
    @AppStorage(SettingsKey.clipboardShowSource, store: .droppy) var showSource = true
    @AppStorage(SettingsKey.clipboardTags, store: .droppy) var showTags = true
    @AppStorage(SettingsKey.clipboardAutoFocus, store: .droppy) var autoFocus = false

    static let tint = DroppyUI.Palette.clipCyan
    static let inverseInk = Color(nsColor: .windowBackgroundColor)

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

    var showFiltersEnabled: Bool { showFiltersOverride ?? showFilters }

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
        IslandPageTemplate(            icon: "doc.on.clipboard.fill",
            iconTint: Self.tint,
            title: L10n.s("Clips"),
            subtitle: clipboard.isPaused
                ? L10n.s("Paused \u{00B7} new copies are not recorded")
                : L10n.f("%lld items \u{00B7} Kept across restarts", clipboard.items.count),
            trailingHeader: { headerControls },
            card: {
                cardContent
                    .id(clipboard.selectedFilter)
                    .transition(.asymmetric(
                        insertion: .move(edge: filterInsertion).combined(with: .opacity),
                        removal: .move(edge: filterRemoval).combined(with: .opacity)
                    ))
            }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: acceptDrop)
        .background {
            // ⌘F focuses the search field while Clips shows, like the Notes
            // page's ⌘F. The key equivalent reaches an island that is already
            // key (search autofocus, a click, or the hotkey).
            Button("") {
                island.makeKey()
                searchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0.001)
            .accessibilityHidden(true)
            .focusable(false)
        }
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
            availability.reconcile(with: clipboard.items)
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
        .animation(ListMotion.animation(.spring(response: SettingsKey.springResponse(forKey: SettingsKey.clipboardAnimationSpeed), dampingFraction: 0.85), reduceMotion: reduceMotion), value: clipboard.filteredItemIDs)
    }



}

/// The card's artwork, decoded off the main thread at the size the card draws
/// it. `NSImage(contentsOfFile:)` in the card body decoded whole screenshots
/// (tens of megabytes per card) during rendering; ImageIO's thumbnailer never
/// decodes the full bitmap, and the source's true pixel size is read without
/// decoding at all so the footer still describes the original.
enum ClipArtwork {
    /// A grid card is about 140pt wide; this covers 3x with headroom.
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

    init(path: String, @ViewBuilder content: @escaping (ClipArtwork.Art) -> Content) {
        self.path = path
        self.content = content
        _art = State(initialValue: Self.seededArt(path: path))
    }

    /// The art a recreated card can draw before the store answers. Pure memory
    /// read; the actor load still revalidates the file stamp afterwards.
    static func seededArt(path: String) -> ClipArtwork.Art {
        ClipArtworkMemo.art(for: path) ?? ClipArtwork.Art(image: nil, pixelSize: nil)
    }

    var body: some View {
        content(art)
            .task(id: path) {
                let loaded = await ClipThumbnailStore.shared.load(path: path)
                guard !Task.isCancelled else { return }
                // Cache hits return the same `NSImage` instance, so identity
                // comparison keeps an unchanged seed from redrawing the card.
                if art.image !== loaded.image {
                    art = loaded
                }
                ClipArtworkMemo.remember(loaded, for: path)
            }
    }
}
