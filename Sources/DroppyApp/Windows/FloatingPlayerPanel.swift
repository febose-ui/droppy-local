import AppKit
import Combine
import SwiftUI

enum PlayerSize: String, CaseIterable, Identifiable {
    case mini
    case player
    case expanded

    var id: String { rawValue }

    var contentSize: NSSize {
        switch self {
        case .mini: NSSize(width: 300, height: 62)
        case .player: NSSize(width: 320, height: 520)
        case .expanded: NSSize(width: 560, height: 176)
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .mini: 31
        case .player: 30
        case .expanded: 28
        }
    }

    /// The size names in the context menu and the player's ellipsis menu.
    var title: String {
        switch self {
        case .mini: "Mini"
        case .player: "Player"
        case .expanded: "Expanded"
        }
    }
}

@MainActor
final class FloatingPlayerModel: ObservableObject {
    @Published var size: PlayerSize = .player
}

/// Borderless floating panel that holds the Mini, Player and Expanded player sizes.
@MainActor
final class FloatingPlayerPanel: LazyContentPanel {
    let model = FloatingPlayerModel()
    private var sizeObserver: AnyCancellable?

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: PlayerSize.player.contentSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        // The window is exactly the card's size, so a SwiftUI shadow would be
        // clipped at its edges; the system shadow follows the rounded shape.
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Only while shown: hidden, it redrew on every music poll.
        makeContent = { [model] in NotchHostingView(rootView: FloatingPlayerView(model: model)) }
        isReleasedWhenClosed = false

        sizeObserver = model.$size
            .dropFirst()
            .sink { [weak self] size in self?.resize(to: size) }
    }

    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        NowPlayingService.shared.setWatched("floatingPlayer", true)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        NowPlayingService.shared.setWatched("floatingPlayer", false)
    }

    func toggle() {
        if isVisible {
            orderOut(nil)
        } else {
            if frame.origin == .zero { placeInitially() }
            orderFrontRegardless()
        }
    }

    private func resize(to size: PlayerSize) {
        let anchor = frame.origin
        let newSize = size.contentSize
        let target = NSRect(origin: NSPoint(x: anchor.x, y: anchor.y + frame.height - newSize.height), size: newSize)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = IslandMotion.menuDuration(reduceMotion: IslandMotion.systemReduceMotion) + 0.08
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            animator().setFrame(target, display: true)
        }
        invalidateShadow()
    }

    private func placeInitially() {
        guard let screen = NotchDetector.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = model.size.contentSize
        setFrame(NSRect(
            x: visible.maxX - size.width - 24,
            y: visible.minY + 24,
            width: size.width,
            height: size.height
        ), display: true)
    }
}

struct FloatingPlayerView: View {
    @ObservedObject var model: FloatingPlayerModel
    @ObservedObject private var player = NowPlayingService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        ZStack {
            content
                .id(model.size)
                .transition(IslandMotion.playerTransition(reduceMotion: reduceMotion))
        }
        .frame(width: model.size.contentSize.width, height: model.size.contentSize.height)
            .background {
                RoundedRectangle(cornerRadius: model.size.cornerRadius, style: .continuous)
                    .fill(Color.black)
                    .overlay {
                        RoundedRectangle(cornerRadius: model.size.cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.07), .clear, .white.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: model.size.cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: model.size.cornerRadius, style: .continuous))
            .animation(IslandMotion.playerAnimation(reduceMotion: reduceMotion), value: model.size)
            .contextMenu {
                ForEach(PlayerSize.allCases) { size in
                    Button(L10n.s(size.title)) { model.size = size }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.size {
        case .mini: miniLayout
        case .player: playerLayout
        case .expanded: expandedLayout
        }
    }

    // MARK: Mini

    private var miniLayout: some View {
        HStack(spacing: 10) {
            ArtworkTile(cornerRadius: 9)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 0) {
                Text(player.trackName)
                    .font(DroppyUI.font(12, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Text(player.artistName)
                    .font(DroppyUI.font(10))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .animation(.easeOut(duration: 0.2), value: player.trackName)
            Spacer(minLength: 0)
            WaveformBadge(player: player, height: 13, width: 17)
            Button { player.playPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .modifier(HoverSheen(radius: 99, amount: 0.09))
            .padding(.leading, 4)
            .padding(.trailing, 4)
        }
        .padding(.horizontal, 12)
    }

    // MARK: Player

    private var playerLayout: some View {
        VStack(spacing: 0) {
            ArtworkTile(cornerRadius: 0)
                .frame(height: 320)
                .overlay(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(.black.opacity(0.5))
                        .frame(width: 20, height: 20)
                        .overlay {
                            Image(systemName: "music.note")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .padding(12)
                }
                .clipped()

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.trackName)
                            .font(DroppyUI.display(20, .bold))
                            .tracking(-0.4)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                        Text(player.artistName)
                            .font(DroppyUI.font(13.5))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .animation(.easeOut(duration: 0.2), value: player.trackName)
                    Spacer(minLength: 0)
                    Menu {
                        ForEach(PlayerSize.allCases) { size in
                            Button(L10n.s(size.title)) { model.size = size }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .modifier(HoverSheen(radius: 8, amount: 0.08))
                    .accessibilityLabel(L10n.s("Player size"))
                }

                PlayerProgressBar(player: player)

                TransportControls(player: player, size: 17, spacing: 40)
                    .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.4))
                    Slider(value: Binding(get: { player.volume }, set: { player.setVolume($0) }), in: 0...1)
                        .controlSize(.mini)
                        .tint(.white.opacity(0.7))
                        .disabled(player.source == nil)
                        .accessibilityLabel(L10n.s("Player volume"))
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    if let source = player.source, let icon = player.sourceIcon(for: source) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 11, height: 11)
                    } else {
                        Image(systemName: "hifispeaker")
                            .font(.system(size: 9))
                    }
                    Text(player.source.map { L10n.f(player.isPlaying ? "Playing in %@" : "Paused in %@", $0) } ?? L10n.s("Open Music or Spotify"))
                        .font(DroppyUI.font(9.5, .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.06), in: Capsule())

                Spacer()


            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    // MARK: Expanded

    private var expandedLayout: some View {
        HStack(spacing: 16) {
            ArtworkTile(cornerRadius: 16)
                .frame(width: 128, height: 128)

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.trackName)
                            .font(DroppyUI.display(16, .semibold))
                            .tracking(-0.25)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                        Text(player.artistName)
                            .font(DroppyUI.font(11.5))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .animation(.easeOut(duration: 0.2), value: player.trackName)
                    Spacer()
                    WaveformBadge(player: player, height: 14, width: 20)
                }

                PlayerProgressBar(player: player)

                HStack {
                    TransportControls(player: player, size: 12, spacing: 22)
                    Spacer()
                    Image(systemName: "hifispeaker")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .padding(.horizontal, 18)
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Album artwork for the current track, or a gradient placeholder while none is loaded.
struct ArtworkTile: View {
    var cornerRadius: CGFloat
    @ObservedObject private var player = NowPlayingService.shared

    var body: some View {
        // Size to the frame first, then fill it: a wide cover drawn with
        // scaledToFill alone sets the tile's own bounds, so the clip below
        // would follow the oversized image and the art spilled past its square.
        Color.clear.overlay {
            artwork
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var artwork: some View {
        ZStack {
            if let image = player.artwork {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#1A2266"), Color(hex: "#05060F")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                RadialGradient(
                    colors: [DroppyUI.blue.opacity(0.6), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: 240
                )
                // Scaled to the tile: a fixed 22pt drop filled a 14pt pill
                // tile and read as a blue blob.
                GeometryReader { tile in
                    Image(systemName: "drop.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.white.opacity(0.3))
                        .frame(width: min(tile.size.width, tile.size.height) * 0.36)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: player.artwork)
    }
}
