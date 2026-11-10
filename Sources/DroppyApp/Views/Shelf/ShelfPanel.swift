import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

enum ShelfPage: String, CaseIterable, Identifiable {
    case nowPlaying, tray, widgets

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .nowPlaying: "house.fill"
        case .tray: "tray.fill"
        case .widgets: "square.grid.2x2.fill"
        }
    }

    var title: String {
        switch self {
        case .nowPlaying: "Home"
        case .tray: "File Tray"
        case .widgets: "Widgets"
        }
    }

    /// The pager's name for this page.
    var caption: String {
        switch self {
        case .nowPlaying: "Home"
        case .tray: "Tray"
        case .widgets: "Widgets"
        }
    }

    /// Black shape size. Tray is measured from the owner's recording; Home and
    /// Widgets are wider and taller to carry the school pages too.
    var size: CGSize {
        switch self {
        // Home adds Droppy's controls row under the scrubber.
        case .nowPlaying: CGSize(width: 432, height: 262)
        case .widgets: CGSize(width: 432, height: 226)
        case .tray: CGSize(width: 389, height: 153.5)
        }
    }
}

enum ShelfMetrics {
    static let windowWidth: CGFloat = 460
    static let pagerGap: CGFloat = 13
    static let pagerHeight: CGFloat = 40
    /// The Tray's, the page the notch opens on.
    static let windowHeight: CGFloat = ShelfPage.tray.size.height + pagerGap + pagerHeight + 4
    static let cornerRadius: CGFloat = 36
    /// School pages share the shelf's shape, just taller.
    /// Home: where its content starts, and where its controls row ends.
    static let homeTop: CGFloat = 40
    static let homeControlsBottom: CGFloat = homeTop + 48 + 10 + 14 + 6 + 32
    static let schoolWidth: CGFloat = 432
    static let schoolInset: CGFloat = 22
    static func schoolHeight(topInset: CGFloat) -> CGFloat {
        topInset + 8 + IslandPageMetrics.totalHeight + 22
    }
}

/// One entry in the island's only page control.
struct IslandNavItem: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let caption: String
    var badge = false
    let action: () -> Void
}

/// Files parked in the shelf, kept by path until their retention runs out.
@MainActor
final class ShelfTrayStore: ObservableObject {
    struct Item: Identifiable, Codable, Equatable {
        var id = UUID()
        var path: String
        var added = Date()
        /// The original, when `path` is a private copy (Protect originals).
        var source: String?

        var url: URL { URL(fileURLWithPath: path) }
        var name: String { url.lastPathComponent }
    }

    static let shared = ShelfTrayStore()

    @Published private(set) var items: [Item] = []

    private let defaults: UserDefaults
    private let key: String
    static let retentionKey = "settings.shelf.retention"

    private let copiesFolder: URL

    init(defaults: UserDefaults = .standard, copiesFolder: URL? = nil, key: String = "shelf.tray.v1", copiesFolderName: String = "TrayCopies") {
        self.defaults = defaults
        self.key = key
        self.copiesFolder = copiesFolder ?? Self.defaultCopiesFolder(for: defaults, named: copiesFolderName)
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([Item].self, from: data) {
            items = saved
        }
        prune()
        sweepOrphanedCopies()
    }

    /// Keyed like the preferences that list the copies. Launch sweeps anything
    /// unlisted, so a test run must never share a folder with the app.
    private static func defaultCopiesFolder(for defaults: UserDefaults, named name: String) -> URL {
        guard defaults === UserDefaults.standard else {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("DroppyTrayCopies-\(UUID().uuidString)", isDirectory: true)
        }
        return FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    /// How long a file stays, from the Shelf pane's File retention menu.
    var retention: TimeInterval? {
        switch defaults.string(forKey: Self.retentionKey) ?? "1 day" {
        case "1 hour": 3600
        case "1 week": 7 * 86400
        case "Forever": nil
        default: 86400
        }
    }

    func add(_ urls: [URL], now: Date = Date()) {
        if defaults.bool(forKey: SettingsKey.protectOriginals) {
            Task { await addCopies(of: urls, now: now) }
        } else {
            insert(urls.map { Item(path: $0.path, added: now) })
        }
    }

    /// Copied off the main thread: a dropped folder can be large.
    func addCopies(of urls: [URL], now: Date = Date()) async {
        let fresh = urls.filter { !knownSources.contains($0.path) }
        let folder = copiesFolder
        let copies: [Item] = await Task.detached(priority: .utility) {
            fresh.compactMap { url in
                let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let destination = directory.appendingPathComponent(url.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: destination)
                    return Item(path: destination.path, added: now, source: url.path)
                } catch {
                    return nil
                }
            }
        }.value
        insert(copies)
    }

    /// Reads dropped files from a drag; false when it holds none.
    @discardableResult
    func accept(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                Task { @MainActor in self?.add([url]) }
            }
        }
        return true
    }

    private var knownSources: Set<String> {
        Set(items.map { $0.source ?? $0.path })
    }

    private func insert(_ new: [Item]) {
        let known = knownSources
        let fresh = new.filter { !known.contains($0.source ?? $0.path) }
        guard !fresh.isEmpty else { return }
        items.insert(contentsOf: fresh, at: 0)
        save()
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        deleteCopy(of: item)
        save()
    }

    /// Off the list but still on disk: the app it was dropped on may not have
    /// finished reading the file. The next launch sweeps the copy up.
    func removeAfterDrag(_ item: Item) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.forEach(deleteCopy)
        items.removeAll()
        save()
    }

    private func deleteCopy(of item: Item) {
        guard item.source != nil else { return }
        try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent())
    }

    private func sweepOrphanedCopies() {
        let folder = copiesFolder
        let inUse = Set(items.filter { $0.source != nil }.map { $0.url.deletingLastPathComponent().lastPathComponent })
        Task.detached(priority: .background) {
            let existing = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for entry in existing where !inUse.contains(entry.lastPathComponent) {
                try? FileManager.default.removeItem(at: entry)
            }
        }
    }

    func prune(now: Date = Date()) {
        let kept = items.filter { item in
            guard FileManager.default.fileExists(atPath: item.path) else { return false }
            guard let retention else { return true }
            return now.timeIntervalSince(item.added) < retention
        }
        guard kept != items else { return }
        items.filter { !kept.contains($0) }.forEach(deleteCopy)
        items = kept
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

/// The recording's shelf: a black shape dropping out of the notch, three pages
/// that cross-fade through a blur, and a floating page control beneath it.
struct ShelfPanel: View {
    let topInset: CGFloat
    let collapsedSize: CGSize
    var isOpen = true
    var island: IslandState?
    let accent: Color
    var navItems: [IslandNavItem] = []
    var activeNav: String?
    /// Set while a school page is showing; nil shows the shelf's own pages.
    var schoolPage: AnyView?
    var showsShelfPages = true
    var highlightsNowPlaying = false
    var finish: IslandFinish = .dynamic
    var onShowShelf: () -> Void = {}
    var onOpenMusic: () -> Void = {}
    var onOpenTab: ((NotchHUDView.Tab) -> Void)?
    var store: DroppyStore?
    let onClipboard: () -> Void
    let onAudioControl: () -> Void
    var onInteraction: () -> Void = {}

    @State private var page: ShelfPage
    @State private var opened: Bool
    @State private var isDropTargeted = false
    @ObservedObject private var tray = ShelfTrayStore.shared
    @ObservedObject private var drag = FileDragState.shared
    @ObservedObject private var homeQueue = HomeQueueState.shared
    @Namespace private var pagerSelection
    @AppStorage("settings.shelf.navigation") private var showNavigation = true
    @AppStorage("settings.shelf.fileTray") private var showFileTray = true
    @AppStorage("settings.shelf.openAfterDrop") private var openAfterDrop = true
    @AppStorage("settings.shelf.size") private var shelfSize = "Regular"

    init(
        topInset: CGFloat,
        collapsedSize: CGSize,
        isOpen: Bool = true,
        island: IslandState? = nil,
        accent: Color,
        navItems: [IslandNavItem] = [],
        activeNav: String? = nil,
        schoolPage: AnyView? = nil,
        showsShelfPages: Bool = true,
        highlightsNowPlaying: Bool = false,
        finish: IslandFinish = .dynamic,
        onShowShelf: @escaping () -> Void = {},
        onOpenMusic: @escaping () -> Void = {},
        onOpenTab: ((NotchHUDView.Tab) -> Void)? = nil,
        store: DroppyStore? = nil,
        initialPage: ShelfPage = .tray,
        startsOpen: Bool = false,
        onClipboard: @escaping () -> Void,
        onAudioControl: @escaping () -> Void,
        onInteraction: @escaping () -> Void = {}
    ) {
        self.topInset = topInset
        self.collapsedSize = collapsedSize
        self.isOpen = isOpen
        self.island = island
        self.accent = accent
        self.navItems = navItems
        self.activeNav = activeNav
        self.schoolPage = schoolPage
        self.showsShelfPages = showsShelfPages
        self.highlightsNowPlaying = highlightsNowPlaying
        self.finish = finish
        self.onShowShelf = onShowShelf
        self.onOpenMusic = onOpenMusic
        self.onOpenTab = onOpenTab
        self.store = store
        self.onClipboard = onClipboard
        self.onAudioControl = onAudioControl
        self.onInteraction = onInteraction
        if case .shelf(let requested)? = island?.destination {
            _page = State(initialValue: requested)
        } else {
            _page = State(initialValue: initialPage)
        }
        _opened = State(initialValue: startsOpen)
    }

    private var isSchool: Bool { schoolPage != nil }

    private var shapeSize: CGSize {
        if isSchool {
            return CGSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.schoolHeight(topInset: topInset))
        }
        if activePage == .nowPlaying {
            return CGSize(width: activePage.size.width, height: homeQueue.homeHeight)
        }
        return activePage.size
    }

    /// Shelf size scales the shelf's pages, up to what the window can hold.
    private var pageScale: CGFloat {
        isSchool ? 1 : min(scale, ShelfMetrics.windowWidth / shapeSize.width)
    }

    private var windowHeight: CGFloat {
        (shapeSize.height + ShelfMetrics.pagerGap + ShelfMetrics.pagerHeight + 4) * pageScale
    }

    private var pages: [ShelfPage] {
        guard showsShelfPages else { return [] }
        return showFileTray ? ShelfPage.allCases : [.nowPlaying, .widgets]
    }

    /// With the tray switched off, a page left on it falls back to the grid.
    private var activePage: ShelfPage {
        page == .tray && !showFileTray ? .widgets : page
    }

    private var scale: CGFloat {
        switch shelfSize {
        case "Compact": 0.9
        case "Large": 1.1
        default: 1
        }
    }

    private var spring: Animation {
        .spring(response: SettingsKey.islandSpringResponse * 0.8, dampingFraction: 0.86)
    }

    var body: some View {
        let size = shapeSize
        VStack(spacing: ShelfMetrics.pagerGap) {
            shape(width: opened ? size.width : collapsedSize.width, height: opened ? size.height : collapsedSize.height)
            bottomControls
                .opacity(opened ? 1 : 0)
                // Stays actual size: the labelled pager is nearly as wide as the window.
                .scaleEffect((opened ? 1 : 0.9) / pageScale, anchor: .top)
        }
        .scaleEffect(pageScale, anchor: .top)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: windowHeight, alignment: .top)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: acceptDrop)
        .background {
            GeometryReader { _ in
                Color.clear.preference(key: NotchContentHeightKey.self, value: windowHeight)
            }
        }
        .onAppear {
            tray.prune()
            guard !opened else { return }
            withAnimation(.spring(response: SettingsKey.islandSpringResponse, dampingFraction: 0.82)) {
                opened = true
            }
        }
        .onChange(of: isOpen) { _, nowOpen in
            withAnimation(.spring(response: SettingsKey.islandSpringResponse, dampingFraction: 0.86)) {
                opened = nowOpen
            }
        }
        .onChange(of: island?.destination) { _, destination in
            if case .shelf(let requested)? = destination { go(to: requested) }
        }
        .onReceive(island?.swipes.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { step in
            swipe(step)
        }
    }

    private func shape(width: CGFloat, height: CGFloat) -> some View {
        let outline = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: ShelfMetrics.cornerRadius,
            bottomTrailingRadius: ShelfMetrics.cornerRadius,
            topTrailingRadius: 0,
            style: .continuous
        )
        return ZStack {
            // Black at the notch, with the finish deciding how soon it gives
            // way to glass (`IslandFinish.blackStops`).
            if finish.isGlass {
                GlassBackdrop()
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
            LinearGradient(
                stops: finish.blackStops(topInset: topInset, height: shapeSize.height).map {
                    .init(color: .black.opacity($0.opacity), location: $0.location)
                },
                startPoint: .top,
                endPoint: .bottom
            )
            if finish.isGlass {
                // The lip catches a little light, so the glass reads as a surface.
                LinearGradient(
                    stops: IslandFinish.easedStops(from: 0.45, to: 1, lip: 0).map {
                        .init(color: .white.opacity(0.05 * (1 - $0.opacity)), location: $0.location)
                    },
                    startPoint: .top, endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
            ZStack {
                currentPage
                    .id(activeNav ?? activePage.rawValue)
                    .transition(.blurReplace.animation(.easeOut(duration: 0.18)))
            }
            .frame(width: shapeSize.width, height: shapeSize.height)
            .opacity(opened ? 1 : 0)
        }
        .frame(width: width, height: height)
        .clipShape(outline)
        .contextMenu {
            if SettingsKey.bool(SettingsKey.clipboardShelfMenu, default: false) {
                Button("Clipboard", action: onClipboard)
            }
        }
        .overlay { outline.stroke(.white.opacity(isDropTargeted ? 0.4 : 0.1), lineWidth: 1) }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var currentPage: some View {
        if let schoolPage {
            schoolPage
                .padding(.top, topInset + 8)
                .padding(.horizontal, ShelfMetrics.schoolInset)
                .padding(.bottom, 22)
                .frame(width: shapeSize.width, height: shapeSize.height, alignment: .top)
        } else {
            pageContent(activePage)
        }
    }

    @ViewBuilder
    private func pageContent(_ page: ShelfPage) -> some View {
        switch page {
        case .nowPlaying: ShelfHomePage(accent: accent, store: store, onOpenMusic: onOpenMusic) { onOpenTab?($0) }
        case .tray: ShelfTrayPage(tray: tray)
        case .widgets:
            ShelfWidgetsPage(
                showsTray: showFileTray,
                onTray: { go(to: .tray) },
                onNowPlaying: { go(to: .nowPlaying) },
                onClipboard: onClipboard,
                onAudioControl: onAudioControl,
                onOpen: onOpenTab
            )
        }
    }

    /// A tray too full to fit keeps horizontal scrolling for itself.
    private func swipe(_ step: Int) {
        if isSchool || (activePage == .tray && tray.items.count > 4) { return }
        guard let index = pages.firstIndex(of: activePage) else { return }
        let target = index + step
        guard pages.indices.contains(target) else { return }
        go(to: pages[target])
    }

    private func go(to destination: ShelfPage) {
        onInteraction()
        onShowShelf()
        withAnimation(spring) { page = destination }
    }

    /// During a file drag the tiles take the pager's place, clear of the tray,
    /// so a file let go on the tray can't set off an action by accident.
    @ViewBuilder
    private var bottomControls: some View {
        if drag.isDragging, !isSchool, activePage == .tray {
            QuickActionsBar()
        } else if showNavigation {
            pager
        }
    }

    /// The island's only navigation: the shelf's pages, then the school pages.
    private var pager: some View {
        HStack(spacing: 2) {
            ForEach(pages) { item in
                pagerButton(
                    id: item.rawValue, symbol: item.symbol, title: item.title, caption: item.caption,
                    isActive: (!isSchool && activePage == item) || (highlightsNowPlaying && item == .nowPlaying)
                ) { go(to: item) }
            }
            if !pages.isEmpty, !navItems.isEmpty {
                Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 14).padding(.horizontal, 3)
            }
            ForEach(navItems) { item in
                pagerButton(id: item.id, symbol: item.symbol, title: item.title, caption: item.caption, isActive: activeNav == item.id, badge: item.badge) {
                    onInteraction()
                    item.action()
                }
            }
        }
        .padding(.horizontal, 3)
        .frame(height: ShelfMetrics.pagerHeight)
        .background(Color.black.opacity(0.28), in: pagerShape)
        .background(.ultraThinMaterial, in: pagerShape)
        .overlay { pagerShape.strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        .environment(\.colorScheme, .dark)
    }

    private var pagerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
    }

    private func pagerButton(id: String, symbol: String, title: String, caption: String, isActive: Bool, badge: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(height: 14)
                    .overlay(alignment: .topTrailing) {
                        if badge {
                            Circle().fill(DroppyUI.amber).frame(width: 5, height: 5).offset(x: 4, y: -1)
                        }
                    }
                Text(caption)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isActive ? .white : .white.opacity(0.6))
            .padding(.horizontal, 4)
            .frame(minWidth: 34)
            .frame(height: ShelfMetrics.pagerHeight - 6)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.16))
                        .matchedGeometryEffect(id: "pagerSelection", in: pagerSelection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(title)
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard tray.accept(providers) else { return false }
        if openAfterDrop, showFileTray { go(to: .tray) }
        return true
    }
}

// MARK: - Pages

/// Whether Home is showing Playing Next, and how many tracks it lists. Kept
/// apart from the player so the panel resizes without observing every poll.
@MainActor
final class HomeQueueState: ObservableObject {
    static let shared = HomeQueueState()
    @Published var isOpen = false
    @Published var rows = 0

    static let rowHeight: CGFloat = 42
    static let maxRows = 4

    /// Home's height: the day strip when closed, the queue (or one line saying
    /// why there isn't one) when open.
    var homeHeight: CGFloat {
        guard isOpen else { return ShelfPage.nowPlaying.size.height }
        let list = rows > 0 ? 22 + CGFloat(min(rows, Self.maxRows)) * Self.rowHeight : 46
        return ShelfMetrics.homeControlsBottom + 23 + list + 24
    }
}

/// The first page, laid out like Droppy's Now Playing: artwork and waveform,
/// the scrubber, then queue, transport and output on one row. Under it sits the
/// day (lesson, homework, focus), or Playing Next while the queue is open.
private struct ShelfHomePage: View {
    let accent: Color
    let store: DroppyStore?
    var onOpenMusic: () -> Void = {}
    var onOpen: (NotchHUDView.Tab) -> Void = { _ in }
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var queue = HomeQueueState.shared
    @State private var output = AudioOutput.currentDevice()
    @State private var outputs: [AudioOutput.Device] = []

    var body: some View {
        VStack(spacing: 0) {
            playerRow
            progressRow.padding(.top, 10)
            controlRow.padding(.top, 6)
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5).padding(.top, 12).padding(.bottom, 10)
            if queue.isOpen {
                PlayingNextList(player: player)
                    .transition(.opacity)
            } else if let store {
                HomeDayStrip(store: store, onOpen: onOpen)
                    .padding(.top, 2)
                    .transition(.opacity)
            }
        }
        .padding(.top, ShelfMetrics.homeTop)
        .padding(.horizontal, ShelfMetrics.schoolInset)
        .frame(width: ShelfPage.nowPlaying.size.width, height: queue.homeHeight, alignment: .top)
        .onChange(of: player.trackName) { _, _ in
            if queue.isOpen { player.refreshQueue() }
        }
        .onChange(of: player.upNext.count, initial: true) { _, count in
            if queue.rows != count {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { queue.rows = count }
            }
        }
    }

    private var playerRow: some View {
        HStack(spacing: 12) {
            Button(action: onOpenMusic) {
                ArtworkTile(cornerRadius: 10)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(DroppyPressStyle())
            .help("Volume and output")

            VStack(alignment: .leading, spacing: 1) {
                Text(player.trackName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.artistName)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HomeWaveform(isPlaying: player.isPlaying, tint: player.artworkTint ?? accent)
                .frame(width: 26, height: 16)
                .padding(.bottom, 16)
        }
    }

    private var progressRow: some View {
        HStack(spacing: 8) {
            Text(islandClock(player.elapsed))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(.white.opacity(0.85))
                        .frame(width: max(5, proxy.size.width * player.progress))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    player.seek(toFraction: value.location.x / max(1, proxy.size.width))
                })
            }
            .frame(height: 5)
            Text("-" + islandClock(max(0, player.duration - player.elapsed)))
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.55))
    }

    /// Queue on the left, output on the right, transport dead centre between.
    private var controlRow: some View {
        ZStack {
            HStack(spacing: 18) {
                control("backward.fill", size: 17) { player.previous() }
                control(player.isPlaying ? "pause.fill" : "play.fill", size: 23) { player.playPause() }
                    .contentTransition(.symbolEffect(.replace))
                control("forward.fill", size: 17) { player.next() }
            }
            HStack {
                queueButton
                Spacer()
                outputMenu
            }
        }
        .frame(height: 32)
    }

    private var queueButton: some View {
        Button {
            let opening = !queue.isOpen
            if opening { player.refreshQueue() }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { queue.isOpen = opening }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(queue.isOpen ? 1 : 0.6))
                .frame(width: 34, height: 32)
                .background {
                    if queue.isOpen {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.16))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .help("Playing Next")
    }

    private var outputMenu: some View {
        Menu {
            ForEach(outputs) { device in
                Button {
                    if AudioOutput.setDefault(device.id) { output = device }
                } label: {
                    Label(device.name, systemImage: device.id == output?.id ? "checkmark" : device.symbol)
                }
            }
            Divider()
            Button("Volume…", action: onOpenMusic)
        } label: {
            Image(systemName: output?.symbol ?? "laptopcomputer")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 34, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(output.map { "Playing on \($0.name)" } ?? "Sound output")
        .onAppear {
            outputs = AudioOutput.devices()
            output = AudioOutput.currentDevice()
        }
    }

    private func control(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundStyle(.white)
                .frame(width: 38, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

/// The small equaliser beside the title. It moves while music plays and rests
/// as short bars when paused, tinted from the artwork.
private struct HomeWaveform: View {
    let isPlaying: Bool
    let tint: Color
    private let weights: [CGFloat] = [0.5, 0.85, 0.6, 1.0, 0.7, 0.4]

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !isPlaying)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(weights.indices, id: \.self) { index in
                    let phase = isPlaying ? sin(time * 7 + Double(index) * 1.7) * 0.5 + 0.5 : 0.12
                    Capsule()
                        .fill(tint)
                        .frame(width: 2.5, height: 3 + 12 * weights[index] * CGFloat(phase))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .opacity(isPlaying ? 1 : 0.55)
    }
}

/// What plays after this track. Clicking one plays it now.
private struct PlayingNextList: View {
    @ObservedObject var player: NowPlayingService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if player.upNext.isEmpty {
                Text(player.upNextNote ?? "Looking for what's next…")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .center)
            } else {
                Text("Playing Next")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(height: 16)
                    .padding(.bottom, 6)
                ForEach(player.upNext.prefix(HomeQueueState.maxRows)) { track in
                    row(track)
                }
            }
        }
    }

    private func row(_ track: QueuedTrack) -> some View {
        Button { player.play(track) } label: {
            HStack(spacing: 10) {
                Group {
                    if let image = player.upNextArtwork[track.id] {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color.white.opacity(0.08)
                            Image(systemName: "music.note")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    Text(track.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: HomeQueueState.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HoverRowStyle(base: 0))
        .padding(.horizontal, -6)
        .help("Play \(track.name)")
    }
}

/// Lesson, homework and focus on Home. Each one opens its full page.
private struct HomeDayStrip: View {
    @ObservedObject var store: DroppyStore
    let onOpen: (NotchHUDView.Tab) -> Void
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(alignment: .top, spacing: 14) {
                lesson(at: context.date)
                homework
                HomeFocusBlock { onOpen(.focus) }
            }
        }
    }

    private func lesson(at now: Date) -> some View {
        let next = calendar.islandSchedule(on: now).first { !$0.isAllDay && $0.end > now }
        return HomeBlock(
            label: next.map { $0.start <= now ? "Now" : "Next" } ?? "Today",
            tint: next == nil ? nil : Color(hex: 0x3B82F6),
            value: next?.title ?? "No more lessons",
            detail: next.map { "\(islandShortTime($0.start)) – \(islandShortTime($0.end))" } ?? "See your day"
        ) { onOpen(.today) }
    }

    private var homework: some View {
        let pending = store.pendingHomework(calendar.homework)
        return HomeBlock(
            label: "Homework",
            tint: pending.isEmpty ? nil : DroppyUI.amber,
            value: pending.isEmpty ? "All done" : "\(pending.count) to do",
            detail: pending.first?.homeworkDisplayTitle ?? "Nothing due"
        ) { onOpen(.homework) }
    }
}

/// Apart from the strip so the focus tick only redraws this.
private struct HomeFocusBlock: View {
    let action: () -> Void
    @ObservedObject private var pomodoro = PomodoroTimer.shared

    var body: some View {
        HomeBlock(
            label: "Focus",
            tint: pomodoro.isRunning ? DroppyUI.mint : nil,
            value: pomodoro.isRunning ? islandClock(pomodoro.remaining) : "Ready",
            detail: pomodoro.isRunning ? "In session" : "Start a session",
            action: action
        )
    }
}

private struct HomeBlock: View {
    let label: String
    let tint: Color?
    let value: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint ?? .white.opacity(0.55))
                Text(value)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

private struct ShelfTrayPage: View {
    @ObservedObject var tray: ShelfTrayStore

    private let dashed = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        ZStack(alignment: .topLeading) {
            dashed
                .stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .frame(width: 356, height: 94.5)
                .overlay {
                    if tray.items.isEmpty { emptyState } else { files }
                }
                .offset(x: 16.5, y: 42.5)
        }
        .frame(width: ShelfPage.tray.size.width, height: ShelfPage.tray.size.height, alignment: .topLeading)
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "tray.fill")
                .font(.system(size: 21))
            Text("Tray")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.45))
    }

    private var files: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tray.items) { TrayFileTile(item: $0, tray: tray) }
            }
            .padding(.horizontal, 12)
        }
        .frame(width: 350, height: 90)
        .clipShape(dashed)
    }
}

struct TrayFileTile: View {
    let item: ShelfTrayStore.Item
    @ObservedObject var tray: ShelfTrayStore
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 44, height: 44)
            Text(item.name)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 66)
        }
        .frame(width: 72, height: 78)
        .overlay {
            TrayDragSource(url: item.url) {
                if SettingsKey.bool(SettingsKey.autoRemove, default: false) { tray.removeAfterDrag(item) }
            }
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button { tray.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(DroppyPressStyle())
                .help("Remove from tray")
            }
        }
        .onHover { hovering = $0 }
        .help(item.path)
    }
}

/// An AppKit drag rather than `.onDrag`, which can't say whether the file
/// actually landed somewhere. Auto-remove needs to know.
struct TrayDragSource: NSViewRepresentable {
    /// Drags started here, so the Basket doesn't answer the app's own.
    @MainActor static var activeDrags = 0

    let url: URL
    let onDelivered: () -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }

    func updateNSView(_ view: SourceView, context: Context) {
        view.url = url
        view.onDelivered = onDelivered
    }

    final class SourceView: NSView, NSDraggingSource {
        var url: URL?
        var onDelivered: (() -> Void)?
        private var mouseDown: NSEvent?
        /// The island can collapse mid-drag; stay alive to hear how it ended.
        private var keepAlive: SourceView?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { mouseDown = event }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDown, let url,
                  hypot(event.locationInWindow.x - start.locationInWindow.x,
                        event.locationInWindow.y - start.locationInWindow.y) > 3 else { return }
            mouseDown = nil
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(
                NSRect(x: (bounds.width - 44) / 2, y: bounds.height - 48, width: 44, height: 44),
                contents: NSWorkspace.shared.icon(forFile: url.path)
            )
            keepAlive = self
            TrayDragSource.activeDrags += 1
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .generic]
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if operation != [] { onDelivered?() }
            TrayDragSource.activeDrags -= 1
            keepAlive = nil
        }
    }
}

/// Every part of the island as an app icon: the shelf's and the school pages.
private struct ShelfWidgetsPage: View {
    let showsTray: Bool
    let onTray: () -> Void
    let onNowPlaying: () -> Void
    let onClipboard: () -> Void
    let onAudioControl: () -> Void
    var onOpen: ((NotchHUDView.Tab) -> Void)?

    private let columns = Array(repeating: GridItem(.fixed(72), spacing: 6), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            if showsTray {
                tile("File Tray", symbol: "folder.fill", colors: ["#6BC5FF", "#1B7BE8"], action: onTray)
            }
            tile("Now Playing", symbol: "waveform", colors: ["#C81E2E", "#7F0D18"], action: onNowPlaying)
            tile("Clipboard", symbol: "doc.plaintext.fill", colors: ["#262626", "#141414"], glyph: Color(hex: "#38BDF8"), action: onClipboard)
            tile("Audio Control", symbol: "slider.vertical.3", colors: ["#E9731B", "#A63C07"], action: onAudioControl)
            if let onOpen {
                tile("Schedule", symbol: NotchHUDView.Tab.today.icon, colors: ["#FBBF24", "#D97706"]) { onOpen(.today) }
                tile("Homework", symbol: NotchHUDView.Tab.homework.icon, colors: ["#34D399", "#0F766E"]) { onOpen(.homework) }
                tile("Focus", symbol: NotchHUDView.Tab.focus.icon, colors: ["#F472B6", "#BE185D"]) { onOpen(.focus) }
                tile("Notes", symbol: NotchHUDView.Tab.notes.icon, colors: ["#FACC15", "#A16207"]) { onOpen(.notes) }
                tile("Stats", symbol: NotchHUDView.Tab.stats.icon, colors: ["#A78BFA", "#6D28D9"]) { onOpen(.stats) }
                tile("Agents", symbol: NotchHUDView.Tab.agents.icon, colors: ["#22D3EE", "#0E7490"]) { onOpen(.agents) }
            }
        }
        .padding(.top, 42)
        .frame(width: ShelfPage.widgets.size.width, height: ShelfPage.widgets.size.height, alignment: .top)
    }

    private func tile(_ title: String, symbol: String, colors: [String], glyph: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: colors.map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom))
                    .frame(width: 54, height: 54)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(glyph)
                    }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize()
            }
            .frame(width: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

/// Opens one shelf page in a plain window, with nothing else running, so it
/// can be captured: `DROPPY_SHELF_REVIEW=widgets .build/release/DroppyApp`.
@MainActor
enum ShelfReview {
    static func runIfRequested() -> Bool {
        guard let name = ProcessInfo.processInfo.environment["DROPPY_SHELF_REVIEW"],
              let page = ShelfPage(rawValue: name) else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // With DROPPY_SHELF_FINISH=<IslandFinish rawValue> the window is clear
        // and sits on the desktop, so a capture shows the glass over the
        // wallpaper. Without it the backing is a flat grey, as before.
        let finish = ProcessInfo.processInfo.environment["DROPPY_SHELF_FINISH"].flatMap(IslandFinish.init(rawValue:))
        let height = max(ShelfMetrics.windowHeight, page.size.height + ShelfMetrics.pagerGap + ShelfMetrics.pagerHeight + 4)
        let panel = ShelfPanel(
            topInset: 32,
            collapsedSize: CGSize(width: 200, height: 32),
            accent: .blue,
            finish: finish ?? .dynamic,
            initialPage: page,
            startsOpen: true,
            onClipboard: {},
            onAudioControl: {}
        )
        .frame(width: ShelfMetrics.windowWidth, height: height)
        .background(finish == nil ? Color(hex: "#1A1A1A") : Color.clear)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: ShelfMetrics.windowWidth, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        if finish != nil {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            if let screen = NSScreen.main {
                window.setFrameOrigin(NSPoint(x: screen.frame.midX - ShelfMetrics.windowWidth / 2, y: screen.frame.midY))
            }
        }
        window.contentView = NSHostingView(rootView: panel)
        // DROPPY_SHELF_FRONT=1 shows it above other windows without taking
        // focus and prints its rectangle for `screencapture -R`, the only
        // capture that includes what the glass blurs.
        if finish != nil, ProcessInfo.processInfo.environment["DROPPY_SHELF_FRONT"] == "1", let screen = NSScreen.main {
            window.level = .floating
            window.orderFrontRegardless()
            let frame = window.frame
            print("rect \(Int(frame.minX)),\(Int(screen.frame.maxY - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))")
            fflush(stdout)
        } else {
            window.orderBack(nil)
        }
        withExtendedLifetime(window) { app.run() }
        return true
    }
}
