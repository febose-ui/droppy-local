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
    @StateObject private var model = CommandCenterModel()
    @State private var selectedPage: CommandCenterPage = .playback
    @State private var perfScrollStarted = false
    @AppStorage(SettingsKey.commandCenterGlass, store: .droppy) private var glassEnabled = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.commandCenterReduceTransparencyOverride) private var reduceTransparencyOverride
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleTiles: [CommandTileID] {
        model.configuration.tiles(on: selectedPage)
    }

    var body: some View {
        tileArea
            .onChange(of: model.configuration.pageOrder) { _, order in
                if !order.contains(selectedPage), let first = order.first {
                    selectedPage = first
                }
            }
    }

    private var layoutAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.16)
    }

    private var usesTranslucentChrome: Bool { chromeSurface != .solid }

    private var chromeSurface: CommandCenterChromeSurface {
        let supportsNativeGlass: Bool
        if #available(macOS 26.0, *) {
            supportsNativeGlass = true
        } else {
            supportsNativeGlass = false
        }
        return CommandCenterChromeSurface.choose(
            glassEnabled: glassEnabled,
            reduceTransparency: reduceTransparencyOverride ?? reduceTransparency,
            supportsNativeGlass: supportsNativeGlass
        )
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text(L10n.s("COMMAND CENTER"))
                .font(DroppyUI.font(8, .semibold))
                .tracking(1.1)
                .foregroundStyle(DroppyUI.textSecondary)
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                ForEach(CommandCenterLayout.allCases) { layout in
                    let selected = model.configuration.layout == layout
                    Button {
                        withAnimation(layoutAnimation) { model.setLayout(layout) }
                    } label: {
                        Image(systemName: layout.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                            .frame(width: 26, height: 22)
                            .background(selected ? store.accentColor.opacity(0.22) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(layout.name)
                    .accessibilityLabel(layout.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(usesTranslucentChrome ? Color.white.opacity(0.055) : DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 9))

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
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(width: 26, height: 22)
                .modifier(HoverRowStyle(radius: 7))
        }
        .menuStyle(.borderlessButton)
        .help(L10n.s("Arrange pages and tiles"))
        .accessibilityLabel(L10n.s("Arrange command centre"))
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
                            .font(.system(size: 9, weight: .semibold))
                        Text(page.name)
                            .font(DroppyUI.font(10, selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(selected ? store.accentColor.opacity(0.16) : (usesTranslucentChrome ? Color.black.opacity(0.4) : DroppyUI.cardSunken),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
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
            scrollableTiles
            pinnedChrome
        }
        .frame(height: CommandCenterMetrics.boardHeight(tileCount: visibleTiles.count, layout: model.configuration.layout))
        .clipped()
    }

    private var pinnedChrome: some View {
        paddedPinnedRows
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

    private var paddedPinnedRows: some View {
        pinnedRows
            .padding(.top, CommandCenterMetrics.pinnedChromeTopPadding)
            .padding(.bottom, CommandCenterMetrics.pinnedChromeBottomPadding)
            .modifier(CommandCenterPinnedChrome(surface: chromeSurface))
    }

    private var pinnedRows: some View {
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
    }

    @ViewBuilder
    private var scrollableTiles: some View {
        if Self.perfScrollFixtureEnabled {
            scrollContent
                .onAppear { startPerfScrollIfNeeded() }
        } else {
            scrollContent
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

    private static let perfScrollFixtureEnabled = ProcessInfo.processInfo.environment["DROPPY_COMMAND_CENTER_PERF"] != nil

    /// Opt-in Instruments fixture: `DROPPY_COMMAND_CENTER_PERF=1` scrolls a
    /// fixture board without driving the user's pointer or keyboard. SwiftUI's
    /// `scrollTo` inside `withAnimation` completes almost immediately on macOS
    /// rather than over the requested duration, so it cannot produce the
    /// continuous motion a scroll measurement or mid-scroll capture needs. The
    /// fixture therefore steps the backing scroll view's clip origin once per
    /// frame instead — the same mechanism real user scrolling drives. All of
    /// this exists only behind the environment flag; the production board
    /// creates no timer or display-link work.
    private func startPerfScrollIfNeeded() {
        guard Self.perfScrollFixtureEnabled,
              !perfScrollStarted,
              visibleTiles.count > 1 else { return }
        perfScrollStarted = true

        func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { onMain(work) }
        }

        after(1.0) { CommandCenterPerfScroller.pass(direction: .down) }
        after(2.9) { CommandCenterPerfScroller.pass(direction: .up) }
        after(4.8) { CommandCenterPerfScroller.pass(direction: .down) }
        after(7.2) {
            print("command-center-perf-complete")
            NSApp.terminate(nil)
        }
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
