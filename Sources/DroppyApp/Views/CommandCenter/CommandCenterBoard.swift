import AppKit
import SwiftUI

/// Review-only override for Reduce Transparency. Production leaves this unset
/// and reads the real accessibility environment; the isolated glass fixture can
/// inject `true` without changing the owner's system accessibility settings.
struct CommandCenterReduceTransparencyOverrideKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    var commandCenterReduceTransparencyOverride: Bool? {
        get { self[CommandCenterReduceTransparencyOverrideKey.self] }
        set { self[CommandCenterReduceTransparencyOverrideKey.self] = newValue }
    }
}

struct CommandCenterContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The board's own keyboard-focus ring, applied inside a control's label so
/// `isFocused` describes that control. The system focus effect is deliberately
/// left enabled underneath: if a macOS build does not publish the environment
/// value into a custom label, full-keyboard-access users still get a ring.
struct CommandCenterFocusRing: ViewModifier {
    var tint: Color
    var radius: CGFloat = 8

    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(tint.opacity(isFocused ? 0.9 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }
}

/// The menu-bar tile board: a layout switcher, a page pager and the tiles for
/// the selected page. Everything is driven by the persisted
/// `CommandCenterConfiguration`, including page order and tile placement.
@MainActor
struct CommandCenterBoard: View {
    @ObservedObject var store: DroppyStore
    var onBoardHeightChange: ((CGFloat) -> Void)? = nil
    @StateObject private var model: CommandCenterModel
    @State private var selectedPage: CommandCenterPage
    /// The scroll content's measured height, including the pinned chrome
    /// inset. The metric heights are the fallback and the cap; the viewport
    /// itself follows the real tile content, which varies by page and layout.
    @State private var measuredContentHeight: CGFloat = 0

    init(store: DroppyStore, onBoardHeightChange: ((CGFloat) -> Void)? = nil,
         model: CommandCenterModel? = nil, initialPage: CommandCenterPage = .playback) {
        _store = ObservedObject(wrappedValue: store)
        self.onBoardHeightChange = onBoardHeightChange
        _model = StateObject(wrappedValue: model ?? CommandCenterModel())
        _selectedPage = State(initialValue: initialPage)
    }
    @AppStorage(SettingsKey.commandCenterGlass, store: .droppy) private var glassEnabled = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency
    @Environment(\.commandCenterReduceTransparencyOverride) private var reduceTransparencyOverride
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var typeScale: CGFloat {
        DroppyUI.typeScale(for: dynamicTypeSize)
    }

    private var visibleTiles: [CommandTileID] {
        model.configuration.tiles(on: selectedPage)
    }

    private var boardHeight: CGFloat {
        let inset = CommandCenterMetrics.pinnedChromeInset(scale: typeScale)
        let cap = CommandCenterMetrics.maximumTileAreaHeight(scale: typeScale, page: selectedPage,
                                                             layout: model.configuration.layout) + inset
        guard measuredContentHeight > 0 else {
            return CommandCenterMetrics.boardHeight(tileCount: visibleTiles.count, layout: model.configuration.layout,
                                                   scale: typeScale, page: selectedPage)
        }
        return min(measuredContentHeight, cap)
    }

    var body: some View {
        tileArea
            .onAppear {
                normalizeSelection()
                onBoardHeightChange?(boardHeight)
            }
            .onChange(of: boardHeight) { _, height in
                onBoardHeightChange?(height)
            }
            .onChange(of: model.configuration.pageOrder) { _, _ in
                normalizeSelection()
            }
    }

    /// A saved board can reorder pages, so the page this view starts on (or was
    /// left on) may no longer exist. Land on the first saved page instead of
    /// showing an empty board until the owner notices the pager.
    private func normalizeSelection() {
        guard !model.configuration.pageOrder.contains(selectedPage),
              let first = model.configuration.pageOrder.first else { return }
        selectedPage = first
    }

    private var layoutAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: CommandCenterMetrics.layoutAnimationDuration)
    }

    private var usesTranslucentChrome: Bool { chromeSurface != .solid }

    private var chromeSurface: CommandCenterChromeSurface {
        .current(
            glassEnabled: glassEnabled,
            reduceTransparency: reduceTransparencyOverride ?? (reduceTransparency || snapshotReduceTransparency)
        )
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text(L10n.s("COMMAND CENTER"))
                .font(DroppyUI.captionFont(.semibold))
                .tracking(1.1)
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                ForEach(CommandCenterLayout.allCases) { layout in
                    let selected = model.configuration.layout == layout
                    Button {
                        withAnimation(layoutAnimation) { model.setLayout(layout) }
                    } label: {
                        Image(systemName: layout.symbol)
                            .font(DroppyUI.bodyFont(.semibold))
                            .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                            .frame(width: 30, height: 24)
                            .background(selected ? store.accentColor.opacity(0.22) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .modifier(CommandCenterFocusRing(tint: store.accentColor, radius: 7))
                            .modifier(HoverSheen(radius: 7, amount: 0.06))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(layout.name)
                    .accessibilityLabel(layout.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(L10n.s("How entries are arranged."))
                }
            }
            .padding(1)
            .background(usesTranslucentChrome ? Color.white.opacity(0.055) : DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 9))

            arrangeMenu
        }
    }

    /// All arrangement controls live behind one menu so the popup stays short.
    private var arrangeMenu: some View {
        Menu {
            Section(L10n.s("Pages")) {
                ForEach(model.configuration.pageOrder, id: \.self) { page in
                    let index = model.configuration.pageOrder.firstIndex(of: page) ?? 0
                    Menu(page.name) {
                        Button(L10n.s("Move left")) { model.movePage(page, by: -1) }
                            .disabled(index == 0)
                        Button(L10n.s("Move right")) { model.movePage(page, by: 1) }
                            .disabled(index == model.configuration.pageOrder.count - 1)
                    }
                }
            }
            Section(L10n.s("Tiles")) {
                ForEach(CommandTileID.allCases) { tile in
                    let placed = model.configuration.page(for: tile)
                    Menu(tile.name) {
                        ForEach(model.configuration.pageOrder, id: \.self) { page in
                            if let placed {
                                // Moving a tile to the page it already lives on
                                // would be a silent no-op; keep it visible but
                                // disabled, so the current home is the one
                                // destination that cannot be chosen.
                                Button(L10n.f("Move to %@", page.name)) { model.move(tile, to: page) }
                                    .disabled(placed == page)
                            } else {
                                Button(L10n.f("Add to %@", page.name)) { model.add(tile, to: page) }
                            }
                        }
                        if placed != nil {
                            Button(L10n.s("Remove"), role: .destructive) { model.remove(tile) }
                        }
                    }
                }
            }
            Section(L10n.s("Board")) {
                Toggle(L10n.s("Liquid glass"), isOn: $glassEnabled)
                Button(L10n.s("Reset board")) {
                    withAnimation(layoutAnimation) {
                        model.reset()
                        selectedPage = CommandCenterPage.playback
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(width: 30, height: 24)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .modifier(CommandCenterFocusRing(tint: store.accentColor, radius: 7))
                .modifier(HoverSheen(radius: 7, amount: 0.06))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help(L10n.s("Arrange pages and tiles"))
        .accessibilityLabel(L10n.s("Arrange command centre"))
        .accessibilityValue(L10n.f("%lld pages", model.configuration.pageOrder.count))
        .accessibilityHint(L10n.s("Arrange pages and tiles"))
    }

    // MARK: Pager

    private var pager: some View {
        HStack(spacing: 4) {
            ForEach(model.configuration.pageOrder, id: \.self) { page in
                let selected = selectedPage == page
                Button {
                    withAnimation(layoutAnimation) { selectedPage = page }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: page.symbol)
                            .font(DroppyUI.captionFont(.semibold))
                        Text(page.name)
                            .font(DroppyUI.bodyFont(selected ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: CommandCenterMetrics.pinnedChromeRowHeight(scale: typeScale))
                    .background(selected ? store.accentColor.opacity(0.16) : (usesTranslucentChrome ? Color.black.opacity(0.4) : DroppyUI.cardSunken),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(selected ? store.accentColor.opacity(0.5) : DroppyUI.stroke,
                                          lineWidth: 1)
                    }
                    .modifier(CommandCenterFocusRing(tint: store.accentColor))
                    .modifier(HoverSheen(radius: 8, amount: 0.05))
                }
                .buttonStyle(DroppyPressStyle())
                .help(page.name)
                .accessibilityLabel(page.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    // MARK: Tiles

    private var tileArea: some View {
        ZStack(alignment: .top) {
            scrollContent
            canopyHitShield
            pinnedChrome
        }
        .frame(height: boardHeight)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.s("Tiles"))
    }

    /// Tiles parked under the canopy are dissolved to near-invisibility but
    /// remain hit-testable through the chrome's dead zones (the header spacer,
    /// the gaps around controls), because non-interactive backgrounds do not
    /// absorb clicks. This transparent shield sits between the scrolling
    /// content and the chrome so a click in those gaps can never toggle a tile
    /// the user cannot see. It is a sibling of the chrome rather than a gesture
    /// on it, so the buttons, pager and menu inside the chrome are hit first
    /// exactly as before. Scroll-wheel events are not swallowed anywhere in
    /// the canopy: `CommandCenterMenuPanel` recognises the shield's geometry
    /// before ordinary hit-testing and forwards the original event to the
    /// underlying scroll view, even when the pointer is over a button or pill.
    private var canopyHitShield: some View {
        CommandCenterCanopyHitShield()
            .frame(maxWidth: .infinity)
            .frame(height: CommandCenterMetrics.pinnedChromeInset(scale: typeScale))
            .accessibilityHidden(true)
    }

    private var pinnedChrome: some View {
        VStack(spacing: CommandCenterMetrics.pinnedChromeRowSpacing) {
            header
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: CommandCenterMetrics.pinnedChromeRowHeight(scale: typeScale))
            pager
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity)
                .frame(height: CommandCenterMetrics.pinnedChromeRowHeight(scale: typeScale))
        }
        .padding(.top, CommandCenterMetrics.pinnedChromeTopPadding)
        .padding(.bottom, CommandCenterMetrics.pinnedChromeBottomPadding)
        .modifier(CommandCenterPinnedChrome(surface: chromeSurface))
        .accessibilitySortPriority(1)
        .background {
            if chromeSurface == .solid {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .fill(DroppyUI.panel)
                    .overlay {
                        RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                            .strokeBorder(DroppyUI.stroke, lineWidth: 1)
                    }
            }
        }
    }

    private var scrollContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            Group {
                if visibleTiles.isEmpty {
                    emptyPage
                } else {
                    switch model.configuration.layout {
                    case .list:
                        LazyVStack(spacing: 8) {
                            ForEach(visibleTiles) { tile in
                                CommandCenterTileView(tile: tile, store: store)
                                    .id(tile)
                            }
                        }
                    case .grid:
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                           count: CommandCenterMetrics.gridColumns(scale: typeScale)),
                            spacing: 8
                        ) {
                            ForEach(visibleTiles) { tile in
                                CommandCenterTileView(tile: tile, store: store)
                                    .id(tile)
                            }
                        }
                    case .focus:
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 8) {
                                ForEach(visibleTiles) { tile in
                                    CommandCenterTileView(tile: tile, store: store)
                                        .frame(width: 228)
                                        .id(tile)
                                }
                            }
                            .padding(.bottom, 2)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, CommandCenterMetrics.pinnedChromeInset)
            .padding(.bottom, 2)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: CommandCenterContentHeightKey.self, value: proxy.size.height)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .modifier(CommandCenterScrollFadeMask(surface: chromeSurface))
        .onPreferenceChange(CommandCenterContentHeightKey.self) { height in
            guard height > 0, abs(height - measuredContentHeight) > 0.5 else { return }
            measuredContentHeight = height
        }
    }

    private var emptyPage: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .font(DroppyUI.font(20, .light))
                .foregroundStyle(DroppyUI.textTertiary)
            Text(L10n.s("No tiles on this page"))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
            Menu(L10n.s("Add a tile")) {
                ForEach(CommandTileID.allCases) { tile in
                    let placed = model.configuration.page(for: tile)
                    if let placed {
                        // Tiles parked on another page move here; `add` would be
                        // a silent no-op because the board already holds them.
                        if placed != selectedPage {
                            Button(L10n.f("Move %@ here", tile.name)) { model.move(tile, to: selectedPage) }
                        }
                    } else {
                        Button(tile.name) { model.add(tile, to: selectedPage) }
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .font(DroppyUI.bodyFont())
            .foregroundStyle(store.accentColor)
            .help(L10n.s("Add a tile"))
            .accessibilityLabel(L10n.s("Add a tile"))
        }
        .frame(maxWidth: .infinity, minHeight: 120)
    }
}

/// One continuous pinned canopy over the scrolling tiles. Native glass is used
/// only where macOS 26 provides it; older systems get a material canopy with
/// exactly the same layout, and Reduce Transparency (or the user's opt-out)
/// gets the solid canopy applied by `pinnedChrome` so moving content never
/// shows through.
@MainActor
private struct CommandCenterPinnedChrome: ViewModifier {
    let surface: CommandCenterChromeSurface

    @ViewBuilder
    func body(content: Content) -> some View {
        switch surface {
        case .nativeGlass:
            if #available(macOS 26.0, *) {
                content
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            } else {
                materialStrip(content)
            }
        case .material:
            materialStrip(content)
        case .solid:
            content
        }
    }

    @ViewBuilder
    private func materialStrip<Content: View>(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
    }
}

/// Deterministic dissolve of the scrolling tiles inside the pinned chrome
/// zone. The mask is fixed to the viewport rather than the content, so tiles
/// ghost out as they travel under the glass and return to full opacity before
/// they exit the canopy — no legible text ever overlaps the pinned controls,
/// on every supported macOS, while enough shape remains for the translucent
/// surface to refract the motion. Solid chrome omits the mask entirely: its
/// canopy is opaque, so the compositing pass would be pure cost.
private struct CommandCenterScrollFadeMask: ViewModifier {
    let surface: CommandCenterChromeSurface

    @ViewBuilder
    func body(content: Content) -> some View {
        if CommandCenterScrollFade.applies(to: surface) {
            content.mask(fadeMask)
        } else {
            content
        }
    }

    private var fadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: CommandCenterScrollFade.stops.map {
                    Gradient.Stop(color: Color(white: 1, opacity: $0.opacity), location: $0.location)
                },
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: CommandCenterScrollFade.height)
            Color(white: 1, opacity: 1)
        }
        .frame(maxHeight: .infinity)
    }
}
