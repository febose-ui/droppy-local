import AppKit
import SwiftUI

private struct CommandCenterFillTileHeightKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var commandCenterFillTileHeight: Bool {
        get { self[CommandCenterFillTileHeightKey.self] }
        set { self[CommandCenterFillTileHeightKey.self] = newValue }
    }
}

/// The shared shell every command-centre tile is drawn in. A tile is a small
/// dark card with a glyph, a title and one fact line; nothing here carries a
/// vendor name, logo or artwork.
struct CommandTileFrame<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = DroppyUI.textSecondary
    var badge: String? = nil
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.commandCenterFillTileHeight) private var fillHeight

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(title)
                Spacer(minLength: 2)
                if let badge {
                    Text(badge)
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(DroppyUI.card, in: Capsule())
                        .help(badge)
                }
            }
            content
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(
            maxWidth: .infinity,
            minHeight: 64 * DroppyUI.typeScale(for: dynamicTypeSize),
            maxHeight: fillHeight ? .infinity : nil,
            alignment: fillHeight ? .topLeading : .leading
        )
        .notchSurface()
    }
}

/// Maps a tile id to its view.
struct CommandCenterTileView: View {
    let tile: CommandTileID
    @ObservedObject var store: DroppyStore

    var body: some View {
        switch tile {
        case .playback:
            PlaybackCommandTile()
        case .stayAwake:
            StayAwakeCommandTile(store: store)
        case .connectivity:
            ConnectivityCommandTile()
        case .brightness:
            BrightnessCommandTile()
        case .output:
            OutputCommandTile()
        case .screenshot:
            ScreenshotCommandTile()
        case .launcher:
            LauncherCommandTile()
        case .timers:
            TimersCommandTile()
        }
    }
}
