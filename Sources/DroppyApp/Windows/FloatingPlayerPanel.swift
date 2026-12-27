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

    isolated deinit {
        sizeObserver?.cancel()
        NowPlayingService.shared.setWatched("floatingPlayer", false)
    }

    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        NowPlayingService.shared.setWatched("floatingPlayer", true)
    }

    override func orderFront(_ sender: Any?) {
        super.orderFront(sender)
        NowPlayingService.shared.setWatched("floatingPlayer", true)
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        NowPlayingService.shared.setWatched("floatingPlayer", true)
    }

    override func orderBack(_ sender: Any?) {
        super.orderBack(sender)
        NowPlayingService.shared.setWatched("floatingPlayer", true)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        NowPlayingService.shared.setWatched("floatingPlayer", false)
    }

    override func close() {
        super.close()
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

    /// Keeps the top-left corner in place while the card changes size, then
    /// pulls the result back onto the screen: switching from Expanded to the
    /// tall Player near a screen edge must not leave half the card off it.
    private func resize(to size: PlayerSize) {
        let anchor = frame.origin
        let newSize = size.contentSize
        var target = NSRect(origin: NSPoint(x: anchor.x, y: anchor.y + frame.height - newSize.height), size: newSize)
        if let visible = (NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main)?.visibleFrame {
            if target.maxX > visible.maxX { target.origin.x = visible.maxX - target.width }
            if target.minX < visible.minX { target.origin.x = visible.minX }
            if target.maxY > visible.maxY { target.origin.y = visible.maxY - target.height }
            if target.minY < visible.minY { target.origin.y = visible.minY }
        }
        setFrame(target, display: false)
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
        ), display: false)
    }
}

enum FloatingPlayerLayoutMetrics {
    static func playerArtworkHeight(typeScale: CGFloat) -> CGFloat {
        guard typeScale > 1.0 else { return 320 }
        return max(250, 320 - (typeScale - 1) * 115)
    }

    static func playerControlSpacing(typeScale: CGFloat) -> CGFloat {
        typeScale > 1.1 ? 8 : 12
    }

    static func playerTopPadding(typeScale: CGFloat) -> CGFloat {
        typeScale > 1.1 ? 12 : 16
    }

    static func playerBottomSpacerMin(typeScale: CGFloat) -> CGFloat {
        typeScale > 1.1 ? 2 : 8
    }
}

struct FloatingPlayerView: View {
    @ObservedObject var model: FloatingPlayerModel
    @ObservedObject private var player = NowPlayingService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var currentTypeScale: CGFloat { DroppyUI.typeScale(for: dynamicTypeSize) }

    /// Only Music and Spotify accept the AppleScript transport this card sends
    /// (the same rule as `NowPlayingService.isTransportable`). A browser tab is
    /// a real, read-only source: its title is shown, but play, scrub and volume
    /// have nothing behind them, so they must not look adjustable.
    private var controlsEnabled: Bool {
        player.source == "Music" || player.source == "Spotify"
    }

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
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.22), .white.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: model.size.cornerRadius, style: .continuous))
            .animation(IslandMotion.playerAnimation(reduceMotion: reduceMotion), value: model.size)
            .contextMenu {
                sizeChoices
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

    // MARK: Size menu

    /// The same three sizes in the ellipsis menu and the context menu, with the
    /// current one ticked so the menu says where the card is.
    @ViewBuilder
    private var sizeChoices: some View {
        ForEach(PlayerSize.allCases) { size in
            Button {
                model.size = size
            } label: {
                if model.size == size {
                    Label(L10n.s(size.title), systemImage: "checkmark")
                } else {
                    Text(L10n.s(size.title))
                }
            }
        }
    }

    // MARK: Mini

    private var miniLayout: some View {
        HStack(spacing: 10) {
            ArtworkTile(cornerRadius: 9)
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: player.trackName)
            Spacer(minLength: 0)
            if player.source != nil {
                WaveformBadge(player: player, height: 13, width: 17)
            }
            Button { player.playPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .modifier(HoverSheen(radius: 99, amount: 0.09))
            .padding(.leading, 2)
            .disabled(!controlsEnabled)
            .opacity(controlsEnabled ? 1 : 0.45)
            .accessibilityLabel(player.isPlaying ? L10n.s("Pause") : L10n.s("Play"))
            .help(player.isPlaying ? L10n.s("Pause") : L10n.s("Play"))
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            // A readout, so it stays for a read-only browser source too.
            if player.duration > 0 {
                miniProgress
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
    }

    /// Mini has no scrubber row, so the track's position is a hairline at the
    /// card's foot. It is a readout, not a control.
    private var miniProgress: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1))
                if player.progress > 0 {
                    Capsule()
                        .fill(.white.opacity(0.55))
                        .frame(width: max(2, proxy.size.width * player.progress))
                }
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    // MARK: Player

    private var playerLayout: some View {
        VStack(spacing: 0) {
            // The artwork takes whatever the controls below leave, so the tall
            // card cannot push the footer out of its fixed 320 × 520 frame.
            ArtworkTile(cornerRadius: 0)
                .frame(height: FloatingPlayerLayoutMetrics.playerArtworkHeight(typeScale: currentTypeScale))
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.55), Color.black],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 64)
                    .allowsHitTesting(false)
                }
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
                        .accessibilityHidden(true)
                }
                .clipped()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: FloatingPlayerLayoutMetrics.playerControlSpacing(typeScale: currentTypeScale)) {
                HStack(alignment: .top, spacing: 8) {
                    trackTitle(size: 20, weight: .bold, artistSize: 13.5)
                    Menu {
                        sizeChoices
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .modifier(HoverSheen(radius: 8, amount: 0.08))
                    .accessibilityLabel(L10n.s("Player size"))
                    .help(L10n.s("Player size"))
                }

                scrubber

                TransportControls(player: player, size: 17, spacing: 40)
                    .frame(maxWidth: .infinity)
                    .opacity(controlsEnabled ? 1 : 0.45)
                    .allowsHitTesting(controlsEnabled)
                    .disabled(!controlsEnabled)

                volumeRow
            }
            .padding(.horizontal, 18)
            .padding(.top, FloatingPlayerLayoutMetrics.playerTopPadding(typeScale: currentTypeScale))

            sourceFooter
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)
        }
    }

    private var volumeRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 8))
                .foregroundStyle(.white.opacity(0.4))
            Slider(value: Binding(get: { player.volume }, set: { player.setVolume($0) }), in: 0...1)
                .controlSize(.mini)
                .tint(.white.opacity(0.7))
                .disabled(!controlsEnabled)
                .accessibilityLabel(L10n.s("Player volume"))
                .accessibilityValue(L10n.f("%lld percent", Int((min(1, max(0, player.volume.isFinite ? player.volume : 0)) * 100).rounded())))
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 8))
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(height: 22)
        .opacity(controlsEnabled ? 1 : 0.45)
    }

    private var scrubber: some View {
        PlayerProgressBar(player: player)
            .opacity(controlsEnabled ? 1 : 0.45)
            .allowsHitTesting(controlsEnabled)
            .disabled(!controlsEnabled)
    }

    /// The line under the transport says which app owns the card, and whether
    /// it is playing. Expanded uses the same pill where it used to draw a bare
    /// speaker icon that looked like a mute control.
    private var sourceFooter: some View {
        HStack(spacing: 8) {
            sourceBadge
            Spacer(minLength: 0)
        }
    }

    private var sourceBadge: some View {
        HStack(spacing: 5) {
            if let source = player.source, let icon = player.sourceIcon(for: source) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 12, height: 12)
            } else {
                Image(systemName: "hifispeaker")
                    .font(.system(size: 9))
            }
            Text(player.source.map { L10n.f(player.isPlaying ? "Playing in %@" : "Paused in %@", $0) } ?? L10n.s("Open Music or Spotify"))
                .font(DroppyUI.font(9.5, .medium))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(.white.opacity(0.06), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    // MARK: Expanded

    private var expandedLayout: some View {
        HStack(spacing: 16) {
            ArtworkTile(cornerRadius: 16)
                .frame(width: 128, height: 128)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 8) {
                    trackTitle(size: 16, weight: .semibold, artistSize: 11.5)
                    Spacer(minLength: 0)
                    if player.source != nil {
                        WaveformBadge(player: player, height: 14, width: 20)
                    }
                }

                scrubber

                HStack(spacing: 8) {
                    TransportControls(player: player, size: 12, spacing: 22)
                        .opacity(controlsEnabled ? 1 : 0.45)
                        .allowsHitTesting(controlsEnabled)
                        .disabled(!controlsEnabled)
                    Spacer(minLength: 8)
                    sourceBadge
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 18)
    }

    /// The track and artist block, shared by Player and Expanded so truncation
    /// and the Reduce Motion crossfade behave the same in both.
    private func trackTitle(size: CGFloat, weight: Font.Weight, artistSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(player.trackName)
                .font(DroppyUI.display(size, weight))
                .tracking(-0.4)
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
            Text(player.artistName)
                .font(DroppyUI.font(artistSize))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: player.trackName)
    }
}

/// Album artwork for the current track, or a gradient placeholder while none is loaded.
struct ArtworkTile: View {
    var cornerRadius: CGFloat
    @ObservedObject private var player = NowPlayingService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Size to the frame first, then fill it: a wide cover drawn with
        // scaledToFill alone sets the tile's own bounds, so the clip below
        // would follow the oversized image and the art spilled past its square.
        Color.clear.overlay {
            artwork
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            if cornerRadius > 0 {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
            }
        }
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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: player.artwork)
    }
}
