import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// The recording's shelf: a black shape dropping out of the notch, three pages
/// that cross-fade through a blur, and a floating page control beneath it.
struct ShelfPanel: View {
    let topInset: CGFloat
    let collapsedSize: CGSize
    var isOpen = true
    var island: IslandState?
    let accent: Color
    var navItems: [IslandNavItem] = []
    /// Drawn ahead of the shelf's pages: Agents comes first in the pager.
    var leadingNavItems: [IslandNavItem] = []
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
    @AppStorage("settings.shelf.navigation", store: .droppy) private var showNavigation = true
    @AppStorage("settings.shelf.fileTray", store: .droppy) private var showFileTray = true
    @AppStorage("settings.shelf.openAfterDrop", store: .droppy) private var openAfterDrop = true
    @AppStorage("settings.shelf.size", store: .droppy) private var shelfSize = "Regular"

    init(
        topInset: CGFloat,
        collapsedSize: CGSize,
        isOpen: Bool = true,
        island: IslandState? = nil,
        accent: Color,
        navItems: [IslandNavItem] = [],
        leadingNavItems: [IslandNavItem] = [],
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
        self.leadingNavItems = leadingNavItems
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

    /// The island's only navigation: Agents, the shelf's pages, then the school pages.
    private var pager: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(leadingNavItems) { navButton($0) }
                    if !leadingNavItems.isEmpty, !pages.isEmpty || !navItems.isEmpty {
                        Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 14).padding(.horizontal, 3)
                    }
                    ForEach(pages) { item in
                        pagerButton(
                            id: item.rawValue, symbol: item.symbol, title: item.title, caption: item.caption,
                            isActive: (!isSchool && activePage == item) || (highlightsNowPlaying && item == .nowPlaying)
                        ) { go(to: item) }.id(item.rawValue)
                    }
                    if !pages.isEmpty, !navItems.isEmpty {
                        Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 14).padding(.horizontal, 3)
                    }
                    ForEach(navItems) { navButton($0) }
                }
                .padding(.horizontal, 3)
            }
            .onChange(of: activeNav) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
            .onAppear { if let activeNav { proxy.scrollTo(activeNav, anchor: .center) } }
        }
        .frame(maxWidth: ShelfMetrics.schoolWidth)
        .frame(height: ShelfMetrics.pagerHeight)
        .background(Color.black.opacity(0.28), in: pagerShape)
        .background(.ultraThinMaterial, in: pagerShape)
        .overlay { pagerShape.strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        .environment(\.colorScheme, .dark)
    }

    private func navButton(_ item: IslandNavItem) -> some View {
        pagerButton(id: item.id, symbol: item.symbol, title: item.title, caption: item.caption, isActive: activeNav == item.id, badge: item.badge) {
            onInteraction()
            item.action()
        }.id(item.id)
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
