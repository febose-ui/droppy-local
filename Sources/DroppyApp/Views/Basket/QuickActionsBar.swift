import SwiftUI

/// Published while files are being dragged anywhere on the Mac.
@MainActor
final class FileDragState: ObservableObject {
    static let shared = FileDragState()
    @Published var isDragging = false
}

/// The tiles that appear in a basket or the tray while a drag is under way:
/// drop on one to act on the files instead of keeping them.
struct QuickActionsBar: View {
    @ObservedObject private var drag = FileDragState.shared
    @AppStorage("settings.general.quickActions", store: .droppy) private var isEnabled = true
    @AppStorage(QuickAction.storageKey, store: .droppy) private var stored = QuickAction.serialize(QuickAction.defaultTiles)

    var body: some View {
        let tiles = QuickAction.parse(stored)
        if isEnabled, drag.isDragging, !tiles.isEmpty {
            HStack(spacing: 2) {
                ForEach(tiles) { QuickActionTile(action: $0) }
            }
            .padding(3)
            .background(.black.opacity(0.55), in: Capsule())
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1) }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }
}

private struct QuickActionTile: View {
    let action: QuickAction
    @State private var isTargeted = false

    var body: some View {
        Image(systemName: action.symbol)
            .font(.system(size: 13, weight: .semibold))
            // The transform tile opens a sheet rather than acting in place, so
            // it carries the accent tint to set it apart from the other tiles.
            .foregroundStyle(action == .transform ? DroppyUI.accent : .white)
            .frame(width: 42, height: 32)
            .background(.white.opacity(isTargeted ? 0.28 : 0), in: Capsule())
            .scaleEffect(isTargeted ? 1.08 : 1)
            .animation(.easeOut(duration: 0.12), value: isTargeted)
            .contentShape(Capsule())
            .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                let tile = action
                return providers.loadFileURLs { FileActions.perform(tile, on: $0) }
            }
            .help(action.title)
    }
}

/// General pane's editor, in the same capsule the tiles appear in.
struct QuickTilesEditor: View {
    @AppStorage(QuickAction.storageKey, store: .droppy) private var stored = QuickAction.serialize(QuickAction.defaultTiles)

    private var tiles: [QuickAction] { QuickAction.parse(stored) }

    private var unused: [QuickAction] { QuickAction.allCases.filter { !tiles.contains($0) } }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(tiles.enumerated()), id: \.element) { index, tile in
                Menu {
                    Text(tile.title)
                    ForEach(unused) { other in
                        Button(L10n.f("Change to %@", other.title)) { replace(index, with: other) }
                    }
                    Divider()
                    Button(L10n.s("Remove"), role: .destructive) { remove(index) }
                } label: {
                    icon(tile.symbol, opacity: 1)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(tile.title)
            }
            if tiles.count < QuickAction.maximumTiles, !unused.isEmpty {
                Menu {
                    ForEach(unused) { other in
                        Button(other.title) { add(other) }
                    }
                } label: {
                    icon("plus", opacity: 0.55)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(L10n.s("Add a tile"))
            }
        }
        .padding(.horizontal, 2)
        .background(.white.opacity(0.14), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 1) }
    }

    private func icon(_ symbol: String, opacity: Double) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white.opacity(opacity))
            .frame(width: 60, height: 50)
            .contentShape(Rectangle())
    }

    private func replace(_ index: Int, with action: QuickAction) {
        var list = tiles
        list[index] = action
        stored = QuickAction.serialize(list)
    }

    private func remove(_ index: Int) {
        var list = tiles
        list.remove(at: index)
        stored = QuickAction.serialize(list)
    }

    private func add(_ action: QuickAction) {
        stored = QuickAction.serialize(tiles + [action])
    }
}
