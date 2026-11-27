import SwiftUI

/// The menu-bar tile board: a layout switcher, a page pager and the tiles for
/// the selected page. Everything is driven by the persisted
/// `CommandCenterConfiguration`, including page order and tile placement.
@MainActor
struct CommandCenterBoard: View {
    @ObservedObject var store: DroppyStore
    @StateObject private var model = CommandCenterModel()
    @State private var selectedPage: CommandCenterPage = .playback

    private var visibleTiles: [CommandTileID] {
        model.configuration.tiles(on: selectedPage)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            pager
            tileArea
        }
        .onChange(of: model.configuration.pageOrder) { _, order in
            if !order.contains(selectedPage), let first = order.first {
                selectedPage = first
            }
        }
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
                        withAnimation(.easeOut(duration: 0.16)) { model.setLayout(layout) }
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
            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 9))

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
                Button(L10n.s("Reset board")) {
                    withAnimation(.easeOut(duration: 0.16)) {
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
                    withAnimation(.easeOut(duration: 0.16)) { selectedPage = page }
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
                    .background(selected ? store.accentColor.opacity(0.16) : DroppyUI.cardSunken,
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
        ScrollView(.vertical, showsIndicators: false) {
            Group {
                if visibleTiles.isEmpty {
                    emptyPage
                } else {
                    switch model.configuration.layout {
                    case .list:
                        VStack(spacing: 8) {
                            ForEach(visibleTiles) { tile in
                                CommandCenterTileView(tile: tile, store: store)
                            }
                        }
                    case .grid:
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(visibleTiles) { tile in
                                CommandCenterTileView(tile: tile, store: store)
                            }
                        }
                    case .focus:
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(visibleTiles) { tile in
                                    CommandCenterTileView(tile: tile, store: store)
                                        .frame(width: 228)
                                }
                            }
                            .padding(.bottom, 2)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 2)
        }
        .frame(height: CommandCenterMetrics.tileAreaHeight(tileCount: visibleTiles.count, layout: model.configuration.layout))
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
