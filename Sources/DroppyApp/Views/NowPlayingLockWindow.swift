import AppKit
import SwiftUI

/// A lock-screen-style Now Playing surface. macOS does not offer a public API
/// for drawing on the secure lock screen, so this is a full-screen floating
/// surface rather than a modification of the system lock screen.
@MainActor
final class NowPlayingLockWindowController {
    static let shared = NowPlayingLockWindowController()
    private var panel: NSPanel?

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        if panel == nil {
            let panel = NSPanel(contentRect: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 800),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .black
            panel.isOpaque = true
            panel.hasShadow = false
            panel.contentView = NSHostingView(rootView: NowPlayingLockView(close: { [weak self] in self?.hide() }))
            self.panel = panel
        }
        guard let panel, let screen = NotchDetector.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main else { return }
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }
}

struct NowPlayingLockView: View {
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var awake = AwakeService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black
            if let artwork = player.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 42)
                    .opacity(0.42)
                    .scaleEffect(1.1)
            }
            LinearGradient(colors: [.black.opacity(0.4), .black.opacity(0.86)], startPoint: .top, endPoint: .bottom)
            HStack(spacing: 46) {
                mediaCard
                lyricsCard
            }
            .padding(54)
            VStack {
                HStack {
                    labelCapsule(LidAwakeSafety.indicatorText(active: awake.isLidClosedActive, autoOffReason: awake.lidAutoOffReason),
                                 tint: awake.isLidClosedActive ? DroppyUI.mint : .white.opacity(0.55))
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark").font(DroppyUI.font(.callout, .bold)).padding(DroppyUI.Space.m)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.75))
                    .background(.white.opacity(0.12), in: Circle())
                    .keyboardShortcut(.escape, modifiers: [])
                }
                Spacer()
            }
            .padding(24)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var mediaCard: some View {
        VStack(spacing: DroppyUI.Space.xl) {
            ArtworkTile(cornerRadius: DroppyUI.rPanel)
                .frame(width: 250, height: 250)
                .shadow(radius: 24, y: 10)
            VStack(spacing: 5) {
                Text(player.trackName).font(DroppyUI.display(.hero, .bold)).lineLimit(2).multilineTextAlignment(.center)
                Text(player.artistName).font(DroppyUI.font(.title, .medium)).foregroundStyle(DroppyUI.textSecondary).lineLimit(1)
            }
            VStack(spacing: 8) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white).frame(width: proxy.size.width * player.progress)
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onEnded { value in
                            player.seek(toFraction: value.location.x / max(1, proxy.size.width))
                        }
                    )
                }
                .frame(height: 8)
                HStack {
                    Text(islandClock(player.elapsed))
                    Spacer()
                    Text("-" + islandClock(max(0, player.duration - player.elapsed)))
                }
                .font(DroppyUI.font(.body, .medium).monospacedDigit())
                .foregroundStyle(DroppyUI.textSecondary)
            }
            HStack(spacing: DroppyUI.Space.xxl) {
                control("backward.fill") { player.previous() }
                Button { player.playPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(DroppyUI.font(.hero, .bold))
                        .frame(width: 62, height: 62)
                        .background(.white, in: Circle())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                control("forward.fill") { player.next() }
            }
            Toggle(L10n.s("Stay awake with lid closed"), isOn: Binding(
                get: { awake.isLidClosedActive },
                set: { awake.setLidClosedActive($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .frame(maxWidth: 260)
        }
        .frame(maxWidth: 360)
    }

    private var lyricsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.s("Lyrics")).font(DroppyUI.display(.hero, .bold))
                if lyrics.isApproximate { labelCapsule(L10n.s("Unsynced"), tint: DroppyUI.amber) }
                Spacer()
            }
            if lyrics.lines.isEmpty {
                Text(LyricsService.isEnabled ? L10n.s("No lyrics for this track") : L10n.s("Install Lyrics in the Droplet Store"))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                                let active = index == activeLineIndex
                                Button { seek(to: line.time) } label: {
                                    Text(line.text)
                                        .font(DroppyUI.display(active ? .hero : .title, active ? .bold : .medium))
                                        .foregroundStyle(active ? DroppyUI.text : DroppyUI.textTertiary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .id(index)
                            }
                        }
                        .padding(.vertical, 80)
                    }
                    .onChange(of: activeLineIndex) { _, index in
                        guard let index else { return }
                        withAnimation(DroppyMotion.state(DroppyMotion.base, reduceMotion: reduceMotion)) {
                            proxy.scrollTo(index, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(DroppyUI.Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous).strokeBorder(DroppyUI.stroke, lineWidth: 1) }
    }

    private var activeLineIndex: Int? {
        lyrics.lines.indices.last(where: { lyrics.lines[$0].time <= player.elapsed })
    }

    private func seek(to time: TimeInterval) {
        guard player.duration > 0 else { return }
        player.seek(toFraction: time / player.duration)
    }

    private func control(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(DroppyUI.font(.hero, .semibold)).frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(DroppyUI.textSecondary)
    }

    private func labelCapsule(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(DroppyUI.font(.caption, .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.white.opacity(0.1), in: Capsule())
    }
}
