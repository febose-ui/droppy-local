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
    @Namespace private var glassNamespace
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
                    .background(selected ? store.accentColor.opacity(0.16) : (usesTranslucentChrome ? Color.clear : DroppyUI.cardSunken),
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
        Group {
            if #available(macOS 26.0, *), chromeSurface == .nativeGlass {
                GlassEffectContainer(spacing: 6) {
                    pinnedRows
                }
            } else {
                pinnedRows
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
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

    private var pinnedRows: some View {
        VStack(spacing: 6) {
            header
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .modifier(CommandCenterPinnedStrip(surface: chromeSurface, namespace: glassNamespace))
            pager
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity)
                .modifier(CommandCenterPinnedStrip(surface: chromeSurface, namespace: glassNamespace))
        }
    }

    private var scrollableTiles: some View {
        ScrollViewReader { proxy in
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
            .onAppear { startPerfScrollIfNeeded(proxy) }
            .modifier(CommandCenterScrollEdgeEffect(enabled: usesTranslucentChrome))
        }
    }

    /// Opt-in Instruments fixture: `DROPPY_COMMAND_CENTER_PERF=1` scrolls a
    /// fixture board without driving the user's pointer or keyboard. The delays
    /// and scrolling animations exist only behind that environment flag; the
    /// production board creates no timer or display-link work.
    private func startPerfScrollIfNeeded(_ proxy: ScrollViewProxy) {
        guard ProcessInfo.processInfo.environment["DROPPY_COMMAND_CENTER_PERF"] != nil,
              !perfScrollStarted,
              let first = visibleTiles.first,
              let last = visibleTiles.last,
              first != last else { return }
        perfScrollStarted = true

        func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { onMain(work) }
        }

        after(1.0) {
            withAnimation(.linear(duration: 1.4)) { proxy.scrollTo(last, anchor: .bottom) }
        }
        after(2.9) {
            withAnimation(.linear(duration: 1.4)) { proxy.scrollTo(first, anchor: .top) }
        }
        after(4.8) {
            withAnimation(.linear(duration: 1.4)) { proxy.scrollTo(last, anchor: .bottom) }
        }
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

/// One pinned strip over the scrolling tiles. Native glass is used only where
/// macOS 26 provides it; older systems get a material strip with exactly the
/// same layout, and Reduce Transparency (or the user's opt-out) gets a solid
/// strip so moving content never shows through.
@MainActor
private struct CommandCenterPinnedStrip: ViewModifier {
    let surface: CommandCenterChromeSurface
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        switch surface {
        case .nativeGlass:
            if #available(macOS 26.0, *) {
                content
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .glassEffectUnion(id: "pinnedChrome", namespace: namespace)
            } else {
                materialStrip(content)
            }
        case .material:
            materialStrip(content)
        case .solid:
            content
                .background(DroppyUI.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DroppyUI.stroke, lineWidth: 1)
                }
        }
    }

    @ViewBuilder
    private func materialStrip<Content: View>(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
    }
}

/// macOS 26's native scroll edge treatment. `soft` keeps enough of the moving
/// tile visible for the glass to refract while obscuring it enough that the
/// pinned labels and controls remain legible. Older systems simply omit it.
private struct CommandCenterScrollEdgeEffect: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), enabled {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}
