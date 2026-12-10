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
    /// Drawn ahead of the shelf's pages: Agents comes first in the pager.
    var leadingNavItems: [IslandNavItem] = []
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
        .background {
            GeometryReader { _ in
                Color.clear.preference(key: NotchContentHeightKey.self, value: windowHeight)
            }
        }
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
                stops: finish.blackStops(topInset: topInset, height: shapeSize.height).map {
                    .init(color: .black.opacity($0.opacity), location: $0.location)
                },
                startPoint: .top,
                endPoint: .bottom
            )
            if effectiveGlass {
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
                if reduceMotion {
                    currentPage
                        .id(activeNav ?? activePage.rawValue)
                        .transition(.opacity)
                } else {
                    currentPage
                        .id(activeNav ?? activePage.rawValue)
                        // Under Reduce Motion the page crossfades in place;
                        // a full-width slide is exactly the motion the setting exists for.
                        .transition(.asymmetric(
                            insertion: reduceMotion ? .opacity : .move(edge: swipeInsertion).combined(with: .opacity),
                            removal: reduceMotion ? .opacity : .move(edge: swipeRemoval).combined(with: .opacity)
                        ).animation(.easeOut(duration: 0.2)))
                }
            }
            .frame(width: shapeSize.width, height: shapeSize.height)
            .opacity(opened ? 1 : 0)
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
                outline.stroke(accent.opacity(0.7), lineWidth: 1.5)
            } else if effectiveGlass {
                // Glass catches light on its lower edge and shoulders; a flat
                // hairline would read as a sticker.
                outline.stroke(GlassRim.gradient, lineWidth: 1)
            } else {
                outline.stroke(.white.opacity(0.1), lineWidth: 1)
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
        onInteraction()
        onShowShelf()
        withAnimation(spring) { page = destination }
    }

    @ViewBuilder
    private var bottomControls: some View {
        if showNavigation { pager }
    }

    /// The island's only navigation: Agents, the shelf's pages, then the school pages.
    private var pager: some View {
        // When every page fits, the buttons share the bar's width evenly, so
        // it never leaves a gap on one side; otherwise the row scrolls.
        ViewThatFits(in: .horizontal) {
            pagerRow(spread: true)
                .padding(.horizontal, 3)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    pagerRow(spread: false)
                        .padding(.horizontal, 3)
                }
                .onChange(of: activeNav) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
                .onAppear { if let activeNav { proxy.scrollTo(activeNav, anchor: .center) } }
            }
        }
        .frame(maxWidth: ShelfMetrics.schoolWidth)
        .frame(height: ShelfMetrics.pagerHeight)
        .background(Color.black.opacity(effectiveGlass ? 0.18 : 0.32), in: pagerShape)
        .background {
            if effectiveGlass {
                GlassBackdrop(cornerRadius: 15).clipShape(pagerShape)
            } else if reduceTransparency || snapshotReduceTransparency {
                pagerShape.fill(DroppyUI.panel)
            } else {
                pagerShape.fill(.ultraThinMaterial)
            }
        }
        .overlay { pagerShape.strokeBorder(effectiveGlass ? AnyShapeStyle(GlassRim.gradient) : AnyShapeStyle(Color.white.opacity(0.14)), lineWidth: 1) }
        .overlay(alignment: .top) {
            pagerShape.fill(LinearGradient(colors: [.white.opacity(0.1), .clear], startPoint: .top, endPoint: .bottom))
                .frame(height: 1)
                .clipShape(pagerShape)
        }
        .environment(\.colorScheme, .dark)
    }

    private func pagerRow(spread: Bool) -> some View {
        HStack(spacing: 2) {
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

    private var pagerDivider: some View {
        Rectangle().fill(.white.opacity(DroppyUI.increasedContrast ? 0.5 : 0.16)).frame(width: 1, height: 14).padding(.horizontal, 3)
    }

    private func navButton(_ item: IslandNavItem, spread: Bool = false) -> some View {
        pagerButton(id: item.id, symbol: item.symbol, title: item.title, caption: item.caption, isActive: activeNav == item.id, badge: item.badge, tint: item.tint, spread: spread) {
            onInteraction()
            item.action()
        }.id(item.id)
    }

    private var pagerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
    }

    private func pagerButton(id: String, symbol: String, title: String, caption: String, isActive: Bool, badge: Bool = false, tint: Color = DroppyUI.accent, spread: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .frame(height: 14)
                    .overlay(alignment: .topTrailing) {
                        if badge {
                            Circle().fill(DroppyUI.amber).frame(width: 5, height: 5).offset(x: 4, y: -1)
                        }
                    }
                    .foregroundStyle(isActive ? tint : .white.opacity(DroppyUI.increasedContrast ? 0.9 : 0.62))
                // Captions drop out at large Dynamic Type sizes: eight
                // scaled captions cannot fit the fixed-width pager, the
                // icons carry the meaning and the accessibility label keeps
                // the caption regardless. The window cannot grow, so this is
                // the adaptation the layout allows.
                if DroppyUI.typeScale(for: dynamicTypeSize) < 1.2 {
                    Text(caption)
                        .font(DroppyUI.captionFont(.medium))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(isActive ? .white : .white.opacity(DroppyUI.increasedContrast ? 0.9 : 0.6))
                }
            }
            .padding(.horizontal, DroppyUI.Space.xs)
            .frame(minWidth: 34, maxWidth: spread ? .infinity : nil)
            .frame(height: ShelfMetrics.pagerHeight - 6)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.12)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(tint.opacity(DroppyUI.increasedContrast ? 0.75 : 0.3), lineWidth: DroppyUI.increasedContrast ? 1.4 : 0.8)
                        }
                        .shadow(color: tint.opacity(0.25), radius: 6, y: 1)
                        .matchedGeometryEffect(id: "pagerSelection", in: pagerSelection)
                }
            }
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
