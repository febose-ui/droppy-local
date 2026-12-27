import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// The island's shell: a black shape dropping out of the notch, pages that
/// cross-fade through a blur, and a floating page control beneath it. Every
/// page is the same height (`ShelfMetrics.pageHeight`).
struct ShelfPanel: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    /// Reduce Transparency flattens glass exactly as it flattens materials:
    /// the finish's glass path is only glass while the setting is off.
    private var effectiveGlass: Bool {
        finish.isGlass && !reduceTransparency && !snapshotReduceTransparency
    }
    let topInset: CGFloat
    let collapsedSize: CGSize
    var isOpen = true
    var island: IslandState?
    let accent: Color
    var navItems: [IslandNavItem] = []
    /// Drawn ahead of the shelf's pages when `navSections` is empty.
    var leadingNavItems: [IslandNavItem] = []
    /// Organised task bar groups separated by clean hairline dividers.
    var navSections: [[IslandNavItem]] = []
    var activeNav: String?
    /// Set while a school page is showing; nil shows the shelf's own pages.
    var schoolPage: AnyView?
    var showsShelfPages = true
    var finish: IslandFinish = .dynamic
    var onShowShelf: () -> Void = {}
    /// Opens a tab: a swipe between Music, Files and Clips asks for it.
    var onOpenTab: ((NotchHUDView.Tab) -> Void)?
    var store: DroppyStore?
    let onClipboard: () -> Void
    let onAudioControl: () -> Void
    var onInteraction: () -> Void = {}

    @State private var page: ShelfPage
    @State private var opened: Bool
    @State private var isDropTargeted = false
    @State private var swipeInsertion: Edge = .trailing
    @State private var swipeRemoval: Edge = .leading
    @State private var usesSwipeTransition = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pagerSelection
    @AppStorage(SettingsKey.shelfNavigation, store: .droppy) private var showNavigation = true
    @AppStorage(SettingsKey.shelfSize, store: .droppy) private var shelfSize = "Regular"

    init(
        topInset: CGFloat,
        collapsedSize: CGSize,
        isOpen: Bool = true,
        island: IslandState? = nil,
        accent: Color,
        navItems: [IslandNavItem] = [],
        leadingNavItems: [IslandNavItem] = [],
        navSections: [[IslandNavItem]] = [],
        activeNav: String? = nil,
        schoolPage: AnyView? = nil,
        showsShelfPages: Bool = true,
        finish: IslandFinish = .dynamic,
        onShowShelf: @escaping () -> Void = {},
        onOpenTab: ((NotchHUDView.Tab) -> Void)? = nil,
        store: DroppyStore? = nil,
        initialPage: ShelfPage = .nowPlaying,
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
        self.navSections = navSections
        self.activeNav = activeNav
        self.schoolPage = schoolPage
        self.showsShelfPages = showsShelfPages
        self.finish = finish
        self.onShowShelf = onShowShelf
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
        CGSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.pageHeight(topInset: topInset))
    }

    /// Shelf size scales the shelf's pages, up to what the window can hold.
    private var pageScale: CGFloat {
        isSchool ? 1 : min(scale, ShelfMetrics.windowWidth / shapeSize.width)
    }

    private var windowHeight: CGFloat {
        (shapeSize.height + ShelfMetrics.pagerGap + ShelfMetrics.pagerHeight + 4) * pageScale
    }

    private var pages: [ShelfPage] {
        showsShelfPages ? ShelfPage.allCases : []
    }

    private var activePage: ShelfPage { page }

    private var scale: CGFloat {
        switch shelfSize {
        case "Compact": 0.9
        case "Large": 1.1
        default: 1
        }
    }

    private var spring: Animation {
        IslandMotion.panelAnimation(baseResponse: SettingsKey.islandSpringResponse * 0.8, opening: true, reduceMotion: reduceMotion)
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
        .onDrop(of: activeNav == NotchHUDView.Tab.notes.rawValue ? NoteCapture.dropTypes : [.fileURL],
                isTargeted: $isDropTargeted, perform: acceptDrop)
        .background(Color.clear.preference(key: NotchContentHeightKey.self, value: windowHeight))
        .onAppear {
            guard !opened else { return }
            withAnimation(IslandMotion.panelAnimation(baseResponse: SettingsKey.islandSpringResponse, opening: true, reduceMotion: reduceMotion)) {
                opened = true
            }
        }
        .onChange(of: isOpen) { _, nowOpen in
            withAnimation(IslandMotion.panelAnimation(baseResponse: SettingsKey.islandSpringResponse, opening: nowOpen, reduceMotion: reduceMotion)) {
                opened = nowOpen
            }
        }
        .onChange(of: island?.destination) { _, destination in
            if case .shelf(let requested)? = destination { go(to: requested) }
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
            if effectiveGlass {
                GlassBackdrop(cornerRadius: ShelfMetrics.cornerRadius)
            } else if reduceTransparency || snapshotReduceTransparency {
                Rectangle().fill(DroppyUI.panel)
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
            LinearGradient(
                stops: finish.cachedBlackGradientStops(topInset: topInset, height: shapeSize.height),
                startPoint: .top,
                endPoint: .bottom
            )
            if finish.isGlass {
                // Deep obsidian optical floor so true Liquid Glass refracts cleanly without milky haze.
                DroppyUI.Palette.shelfGlassFloor.opacity(0.22)
                    .allowsHitTesting(false)
                // Tight specular lip under the notch melt + whisper lower edge reflection.
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.12),
                        .init(color: .white.opacity(0.06), location: 0.20),
                        .init(color: .clear, location: 0.36),
                        .init(color: .clear, location: 0.90),
                        .init(color: .white.opacity(0.035), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
            ZStack {
                if reduceMotion || !usesSwipeTransition {
                    currentPage
                        .id(activeNav ?? activePage.rawValue)
                        .transition(.opacity.animation(.easeOut(duration: reduceMotion ? 0.01 : 0.12)))
                } else {
                    currentPage
                        .id(activeNav ?? activePage.rawValue)
                        // Under Reduce Motion the page crossfades in place;
                        // a full-width slide is exactly the motion the setting exists for.
                        .transition(.asymmetric(
                            insertion: .move(edge: swipeInsertion).combined(with: .opacity),
                            removal: .move(edge: swipeRemoval).combined(with: .opacity)
                        ).animation(reduceMotion ? .easeOut(duration: 0.01) : .easeOut(duration: 0.16)))
                }
            }
            .frame(width: shapeSize.width, height: shapeSize.height)
            .opacity(opened ? 1 : 0)
            .allowsHitTesting(opened)
            .accessibilityHidden(!opened)
        }
        .frame(width: width, height: height)
        .clipShape(outline)
        .contextMenu {
            if SettingsKey.bool(SettingsKey.clipboardShelfMenu, default: false) {
                Button(L10n.s("Clipboard"), action: onClipboard)
            }
        }
        .overlay {
            if isDropTargeted {
                outline.stroke(accent.opacity(0.8), lineWidth: 1.5)
            } else if effectiveGlass {
                // Whisper-thin specular edge so the glass silhouette gleams without chalky outlines.
                outline.stroke(LiquidGlassRim.panel(), lineWidth: 0.5)
            } else {
                outline.stroke(LiquidGlassRim.panel(), lineWidth: 0.5)
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 28)
                .onEnded { value in
                    // The Music page is the shelf's, so it has no pager id of its own.
                    guard let tab = activeNav.flatMap(NotchHUDView.Tab.init(rawValue:)) ?? (isSchool ? nil : .shelf),
                          let swipe = IslandSwipeOrder.target(from: tab, horizontalTranslation: value.translation.width) else { return }
                    swipeInsertion = IslandSwipeOrder.insertionEdge(swipe.direction)
                    swipeRemoval = IslandSwipeOrder.removalEdge(swipe.direction)
                    usesSwipeTransition = true
                    onInteraction()
                    onOpenTab?(swipe.tab)
                }
        )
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
        case .nowPlaying:
            ShelfMusicPage(accent: accent)
                .frame(width: shapeSize.width, height: shapeSize.height, alignment: .top)
        }
    }

    private func go(to destination: ShelfPage) {
        usesSwipeTransition = false
        onInteraction()
        onShowShelf()
        withAnimation(spring) { page = destination }
    }

    /// The pager's own numbers: one row of equal buttons, one selection cap,
    /// one hairline divider. Kept together so the bar stays one system.
    private enum PagerStyle {
        static let rowInset: CGFloat = 3
        static let itemSpacing: CGFloat = 1
        static let iconSize: CGFloat = 11.5
        static let iconHeight: CGFloat = 14
        static let captionSize: CGFloat = 8.5
        static let minButtonWidth: CGFloat = 32
        static let selectionCorner: CGFloat = 11
        static let hoverCorner: CGFloat = 12
        static let dividerHeight: CGFloat = 14
        static let dividerInset: CGFloat = 2
        static let shapeCorner: CGFloat = 15
    }

    @ViewBuilder
    private var bottomControls: some View {
        if showNavigation {
            pager
                .allowsHitTesting(opened)
                .accessibilityHidden(!opened)
        }
    }

    /// The island's only navigation: the task-bar groups, separated by
    /// hairline dividers, sharing the bar's width when they all fit.
    private var pager: some View {
        // When every page fits, the buttons share the bar's width evenly, so
        // it never leaves a gap on one side; otherwise the row scrolls.
        ViewThatFits(in: .horizontal) {
            pagerRow(spread: true)
                .padding(.horizontal, PagerStyle.rowInset)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    pagerRow(spread: false)
                        .padding(.horizontal, PagerStyle.rowInset)
                }
                .onChange(of: activeNav) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
                .onAppear { if let activeNav { proxy.scrollTo(activeNav, anchor: .center) } }
            }
        }
        .frame(maxWidth: ShelfMetrics.schoolWidth)
        .frame(height: ShelfMetrics.pagerHeight)
        .background {
            ZStack {
                if effectiveGlass {
                    GlassBackdrop(cornerRadius: PagerStyle.shapeCorner)
                    pagerShape.fill(DroppyUI.Palette.shelfPagerSurface.opacity(0.38))
                    pagerShape.fill(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(0.14), location: 0),
                                .init(color: .clear, location: 0.24),
                                .init(color: .clear, location: 0.86),
                                .init(color: .white.opacity(0.035), location: 1),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                } else if reduceTransparency || snapshotReduceTransparency {
                    pagerShape.fill(DroppyUI.panel)
                } else {
                    pagerShape.fill(.ultraThinMaterial)
                    pagerShape.fill(DroppyUI.Palette.shelfPagerSurface.opacity(0.62))
                    pagerShape.fill(
                        LinearGradient(
                            colors: [.white.opacity(0.08), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .clipShape(pagerShape)
        }
        // The selected cap sits closer to the bar's edge than the bar's corner
        // is deep, so clip the row to the bar: a first or last selection can
        // never poke past the rounded ends.
        .clipShape(pagerShape)
        .overlay {
            pagerShape.strokeBorder(LiquidGlassRim.panel(), lineWidth: 0.5)
        }
        .environment(\.colorScheme, .dark)
    }

    private func pagerRow(spread: Bool) -> some View {
        HStack(spacing: PagerStyle.itemSpacing) {
            if !navSections.isEmpty {
                let nonEmpty = navSections.filter { !$0.isEmpty }
                ForEach(Array(nonEmpty.enumerated()), id: \.offset) { index, section in
                    if index > 0 { pagerDivider }
                    ForEach(section) { navButton($0, spread: spread) }
                }
            } else {
                ForEach(leadingNavItems) { navButton($0, spread: spread) }
                if !leadingNavItems.isEmpty, !pages.isEmpty || !navItems.isEmpty { pagerDivider }
                ForEach(pages) { item in
                    pagerButton(
                        id: item.rawValue, symbol: item.symbol, title: item.title, caption: item.caption,
                        isActive: !isSchool && activePage == item,
                        spread: spread
                    ) { go(to: item) }.id(item.rawValue)
                }
                if !pages.isEmpty, !navItems.isEmpty { pagerDivider }
                ForEach(navItems) { navButton($0, spread: spread) }
            }
        }
    }

    private var pagerDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.12))
            .frame(width: 1, height: PagerStyle.dividerHeight)
            .padding(.horizontal, PagerStyle.dividerInset)
            .accessibilityHidden(true)
    }

    private func navButton(_ item: IslandNavItem, spread: Bool = false) -> some View {
        pagerButton(id: item.id, symbol: item.symbol, title: item.title, caption: item.caption, isActive: activeNav == item.id, badge: item.badge, tint: item.tint, spread: spread) {
            usesSwipeTransition = false
            onInteraction()
            item.action()
        }.id(item.id)
    }

    private var pagerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: PagerStyle.shapeCorner, style: .continuous)
    }

    private func pagerButton(id: String, symbol: String, title: String, caption: String, isActive: Bool, badge: Bool = false, tint: Color = DroppyUI.accent, spread: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: PagerStyle.iconSize, weight: .semibold))
                    .frame(height: PagerStyle.iconHeight)
                    .overlay(alignment: .topTrailing) {
                        PagerBadgeDot(id: id, staticBadge: badge, store: store)
                    }
                    .foregroundStyle(isActive ? tint : .white.opacity(0.62))
                // Captions drop out at large Dynamic Type sizes: eight scaled
                // captions cannot fit the fixed-width pager. The icons carry the
                // meaning and the accessibility label keeps the caption regardless.
                if !DroppyUI.isLargeType(scale: DroppyUI.typeScale(for: dynamicTypeSize)) {
                    Text(caption)
                        .font(DroppyUI.font(PagerStyle.captionSize, isActive ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                        .foregroundStyle(isActive ? .white : .white.opacity(0.62))
                }
            }
            .padding(.horizontal, 2)
            .frame(minWidth: PagerStyle.minButtonWidth, maxWidth: spread ? .infinity : nil)
            .frame(height: ShelfMetrics.pagerHeight - 6)
            .background {
                if isActive {
                    let selectionShape = RoundedRectangle(cornerRadius: PagerStyle.selectionCorner, style: .continuous)
                    Color.clear
                        .liquidGlassPill(in: selectionShape, tint: tint, interactive: false, darkVeil: 0.14)
                        .matchedGeometryEffect(id: "pagerSelection", in: pagerSelection)
                }
            }
            .modifier(HoverSheen(radius: PagerStyle.hoverCorner, amount: isActive ? 0 : 0.05))
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(IslandAccessibility.pager(caption: caption, badge: badge))
        .accessibilityHint(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .help(title)
    }

    /// Files dropped anywhere on the open island go to Clips, which then shows;
    /// while Notes is showing, files, links and text become a note instead.
    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        if activeNav == NotchHUDView.Tab.notes.rawValue, let store {
            NoteCapture.load(providers) { draft in
                guard let draft else { return }
                withAnimation(DroppyUI.Motion.adaptive(.easeOut(duration: 0.15), reduceMotion: reduceMotion)) { _ = store.addNote(draft) }
            }
            onInteraction()
            return true
        }
        guard ClipboardService.shared.acceptDrop(providers) else { return false }
        onInteraction()
        onClipboard()
        return true
    }
}

/// Isolated dock badge observers so background AgentMonitor / AgentHub /
/// CLIProxyStore / CalendarService updates only redraw a 5pt dot instead of
/// the entire NotchHUDView hierarchy.
private struct PagerBadgeDot: View {
    let id: String
    let staticBadge: Bool
    let store: DroppyStore?

    var body: some View {
        switch id {
        case NotchHUDView.Tab.agents.rawValue:
            AgentsPagerBadgeDot()
        case NotchHUDView.Tab.usage.rawValue:
            UsagePagerBadgeDot()
        case NotchHUDView.Tab.homework.rawValue:
            if let store {
                HomeworkPagerBadgeDot(store: store)
            } else if staticBadge {
                PagerBadgeMark()
            }
        default:
            if staticBadge { PagerBadgeMark() }
        }
    }
}

private struct HomeworkPagerBadgeDot: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        let pending = store.pendingHomework(store.allHomework(from: calendar))
        if HomeworkBoard.hasTonight(pending, now: Date()) {
            PagerBadgeMark()
        }
    }
}

/// One amber dot, in one size and position, beside a pager icon.
private struct PagerBadgeMark: View {
    var body: some View {
        Circle()
            .fill(DroppyUI.amber)
            .frame(width: 5, height: 5)
            .offset(x: 4, y: -1)
            .accessibilityHidden(true)
    }
}

private struct AgentsPagerBadgeDot: View {
    @ObservedObject private var hub = AgentHub.shared
    @ObservedObject private var monitor = AgentMonitor.shared

    var body: some View {
        if !hub.pending.isEmpty || monitor.sessions.contains(where: { $0.waitingFor != nil }) {
            PagerBadgeMark()
        }
    }
}

private struct UsagePagerBadgeDot: View {
    @ObservedObject private var cliProxy = CLIProxyStore.shared

    var body: some View {
        if cliProxy.snapshot?.hasLowQuota ?? false {
            PagerBadgeMark()
        }
    }
}

/// The light a glass edge catches: brightest along the top shoulders and the
/// bottom lip, faint down the sides.
enum GlassRim {
    static let gradient = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.30), location: 0),
            .init(color: .white.opacity(0.07), location: 0.35),
            .init(color: .white.opacity(0.07), location: 0.7),
            .init(color: .white.opacity(0.24), location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Pages
