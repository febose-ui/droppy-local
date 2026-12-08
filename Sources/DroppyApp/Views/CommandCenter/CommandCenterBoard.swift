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

/// The menu-bar tile board: a layout switcher, a page pager and the tiles for
/// the selected page. Everything is driven by the persisted
/// `CommandCenterConfiguration`, including page order and tile placement.
@MainActor
struct CommandCenterBoard: View {
    @ObservedObject var store: DroppyStore
    var onBoardHeightChange: ((CGFloat) -> Void)? = nil
    @StateObject private var model: CommandCenterModel
    @State private var selectedPage: CommandCenterPage = .playback

    init(store: DroppyStore, onBoardHeightChange: ((CGFloat) -> Void)? = nil, model: CommandCenterModel? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.onBoardHeightChange = onBoardHeightChange
        _model = StateObject(wrappedValue: model ?? CommandCenterModel())
    }
    @AppStorage(SettingsKey.commandCenterGlass, store: .droppy) private var glassEnabled = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.commandCenterReduceTransparencyOverride) private var reduceTransparencyOverride
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleTiles: [CommandTileID] {
        model.configuration.tiles(on: selectedPage)
    }

    private var boardHeight: CGFloat {
        CommandCenterMetrics.boardHeight(tileCount: visibleTiles.count, layout: model.configuration.layout)
    }

    var body: some View {
        tileArea
            .onAppear { onBoardHeightChange?(boardHeight) }
            .onChange(of: boardHeight) { _, height in
                onBoardHeightChange?(height)
            }
            .onChange(of: model.configuration.pageOrder) { _, order in
                if !order.contains(selectedPage), let first = order.first {
                    selectedPage = first
                }
            }
    }

    private var layoutAnimation: Animation? {
        DroppyMotion.state(CommandCenterMetrics.layoutAnimationDuration, reduceMotion: reduceMotion)
    }

    private var usesTranslucentChrome: Bool { chromeSurface != .solid }

    private var chromeSurface: CommandCenterChromeSurface {
        .current(
            glassEnabled: glassEnabled,
            reduceTransparency: reduceTransparencyOverride ?? reduceTransparency
        )
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: DroppyUI.Space.s) {
            Text(L10n.s("COMMAND CENTER"))
                .font(DroppyUI.font(.micro, .semibold))
                .tracking(1.1)
                .foregroundStyle(DroppyUI.textSecondary)
            Spacer(minLength: DroppyUI.Space.xs)
            HStack(spacing: 2) {
                ForEach(CommandCenterLayout.allCases) { layout in
                    let selected = model.configuration.layout == layout
                    Button {
                        withAnimation(layoutAnimation) { model.setLayout(layout) }
                    } label: {
                        Image(systemName: layout.symbol)
                            .font(DroppyUI.font(.body, .semibold))
                            .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                            .frame(width: 26, height: 22)
                            .background(selected ? store.accentColor.opacity(0.22) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: DroppyUI.rXS))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(layout.name)
                    .accessibilityLabel(layout.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(usesTranslucentChrome ? Color.white.opacity(0.055) : DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall))

            arrangeMenu
        }
    }

    /// All arrangement controls live behind one menu so the popup stays short.
    private var arrangeMenu: some View {
        Menu {
            Section(L10n.s("Pages")) {
                ForEach(model.configuration.pageOrder, id: \.self) { page in
                    Menu(page.name) {
                        Button(L10n.s("Move left")) { model.movePage(page, by: -1) }
                        Button(L10n.s("Move right")) { model.movePage(page, by: 1) }
                    }
                }
            }
            Section(L10n.s("Tiles")) {
                ForEach(CommandTileID.allCases) { tile in
                    Menu(tile.name) {
                        ForEach(model.configuration.pageOrder, id: \.self) { page in
                            if model.configuration.page(for: tile) == nil {
                                Button(L10n.f("Add to %@", page.name)) { model.add(tile, to: page) }
                            } else {
                                Button(L10n.f("Move to %@", page.name)) { model.move(tile, to: page) }
                            }
                        }
                        if model.configuration.page(for: tile) != nil {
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
                .font(DroppyUI.font(.callout, .semibold))
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(width: 26, height: 22)
                .modifier(HoverRowStyle(radius: DroppyUI.rXS))
        }
        .menuStyle(.borderlessButton)
        .help(L10n.s("Arrange pages and tiles"))
        .accessibilityLabel(L10n.s("Arrange command centre"))
    }

    // MARK: Pager

    private var pager: some View {
        HStack(spacing: DroppyUI.Space.xs) {
            ForEach(model.configuration.pageOrder, id: \.self) { page in
                let selected = selectedPage == page
                Button {
                    withAnimation(layoutAnimation) { selectedPage = page }
                } label: {
                    HStack(spacing: DroppyUI.Space.xs) {
                        Image(systemName: page.symbol)
                            .font(DroppyUI.font(.micro, .semibold))
                        Text(page.name)
                            .font(DroppyUI.font(.caption, selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(selected ? store.accentColor.opacity(0.16) : (usesTranslucentChrome ? Color.black.opacity(0.4) : DroppyUI.cardSunken),
                                in: RoundedRectangle(cornerRadius: DroppyUI.rXS))
                    .overlay {
                        RoundedRectangle(cornerRadius: DroppyUI.rXS)
                            .strokeBorder(selected ? store.accentColor.opacity(0.5) : DroppyUI.stroke,
                                          lineWidth: 1)
                    }
                }
                .buttonStyle(DroppyPressStyle())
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
            .frame(height: CommandCenterMetrics.pinnedChromeInset)
            .accessibilityHidden(true)
    }

    private var pinnedChrome: some View {
        VStack(spacing: CommandCenterMetrics.pinnedChromeRowSpacing) {
            header
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: CommandCenterMetrics.pinnedChromeRowHeight)
            pager
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity)
                .frame(height: CommandCenterMetrics.pinnedChromeRowHeight)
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
                            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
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
        }
        .modifier(CommandCenterScrollFadeMask(surface: chromeSurface))
    }

    private var emptyPage: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(DroppyUI.textTertiary)
            Text(L10n.s("No tiles on this page"))
                .font(DroppyUI.font(11, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
            Menu(L10n.s("Add a tile")) {
                ForEach(CommandTileID.allCases) { tile in
                    Button(tile.name) { model.add(tile, to: selectedPage) }
                }
            }
            .menuStyle(.borderlessButton)
            .font(DroppyUI.font(10))
            .foregroundStyle(store.accentColor)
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
            .background(
                DroppySurfaceBackdrop(
                    mode: .glass(clear: false, scrim: 0.56),
                    cornerRadius: DroppyUI.rTile,
                    showsBorder: true
                )
            )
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
