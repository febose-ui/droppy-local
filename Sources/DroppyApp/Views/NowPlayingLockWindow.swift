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

    /// Builds the full-screen panel without ordering it. This lets lifecycle
    /// tests close the real hosting tree without putting a screen-sized window
    /// in front of a shared desktop.
    @discardableResult
    func preparePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 800),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .black
        panel.isOpaque = true
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: NowPlayingLockView(close: { [weak self] in self?.hide() }))
        self.panel = panel
        return panel
    }

    func show() {
        let panel = preparePanel()
        guard let screen = NotchDetector.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main else { return }
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.close()
        // This full-screen surface owns a large artwork/lyrics tree. Unlike a
        // lightweight always-on notch panel it is transient, so hiding it must
        // release the tree rather than retain it for the process lifetime.
        panel?.contentView = nil
        panel = nil
    }
}

struct NowPlayingLockView: View {
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var awake = AwakeService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black
            if !reduceTransparency, let artwork = player.artwork {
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
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).padding(10)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DroppyUI.whiteForeground(0.75))
                    .background(.white.opacity(0.12), in: Circle())
                    .keyboardShortcut(.escape, modifiers: [])
                    .accessibilityLabel(L10n.s("Close"))
                }
                Spacer()
            }
            .padding(24)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var mediaCard: some View {
        VStack(spacing: 18) {
            ArtworkTile(cornerRadius: 22)
                .frame(width: 250, height: 250)
                .shadow(radius: 24, y: 10)
            VStack(spacing: 5) {
                Text(player.trackName).font(DroppyUI.font(28, .bold)).lineLimit(2).multilineTextAlignment(.center)
                Text(player.artistName).font(DroppyUI.font(17, .medium)).foregroundStyle(DroppyUI.whiteForeground(0.65)).lineLimit(1)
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
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.s("Playback position"))
                .accessibilityValue("\(islandClock(player.elapsed)) / \(islandClock(player.duration))")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: player.seek(toFraction: min(1, player.progress + 0.05))
                    case .decrement: player.seek(toFraction: max(0, player.progress - 0.05))
                    @unknown default: break
                    }
                }
                HStack {
                    Text(islandClock(player.elapsed))
                    Spacer()
                    Text("-" + islandClock(max(0, player.duration - player.elapsed)))
                }
                .font(DroppyUI.bodyFont(.medium).monospacedDigit())
                .foregroundStyle(DroppyUI.whiteForeground(0.55))
            }
            HStack(spacing: 24) {
                control("backward.fill", label: L10n.s("Previous track")) { player.previous() }
                Button { player.playPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(DroppyUI.font(25, .bold))
                        .frame(width: 62, height: 62)
                        .background(.white, in: Circle())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? L10n.s("Pause") : L10n.s("Play"))
                control("forward.fill", label: L10n.s("Next track")) { player.next() }
            }
            Toggle(L10n.s("Stay awake with lid closed"), isOn: Binding(
                get: { awake.isLidClosedActive },
                set: { awake.setLidClosedActive($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .frame(maxWidth: 260)
            // The switch's title is drawn by SwiftUI but the AX checkbox
            // element otherwise exposes no label of its own.
            .accessibilityLabel(L10n.s("Stay awake with lid closed"))
        }
        .frame(maxWidth: 360)
    }

    private var lyricsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.s("Lyrics")).font(DroppyUI.font(20, .bold))
                if lyrics.isApproximate { labelCapsule(L10n.s("Unsynced"), tint: DroppyUI.amber) }
                Spacer()
            }
            if lyrics.lines.isEmpty {
                Text(LyricsService.isEnabled ? L10n.s("No lyrics for this track") : L10n.s("Install Lyrics in the Droplet Store"))
                    .foregroundStyle(DroppyUI.whiteForeground(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                                let active = index == activeLineIndex
                                Button { seek(to: line.time) } label: {
                                    Text(line.text)
                                        .font(DroppyUI.font(active ? 21 : 15, active ? .bold : .medium))
                                        .foregroundStyle(active ? .white : DroppyUI.whiteForeground(0.43))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(active ? .isSelected : [])
                                .id(index)
                            }
                        }
                        .padding(.vertical, 80)
                    }
                    .onChange(of: activeLineIndex) { _, index in
                        guard let index else { return }
                        if reduceMotion {
                            proxy.scrollTo(index, anchor: .center)
                        } else {
                            withAnimation(.easeOut(duration: 0.24)) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
    }

    private var activeLineIndex: Int? {
        lyrics.lines.indices.last(where: { lyrics.lines[$0].time <= player.elapsed })
    }

    private func seek(to time: TimeInterval) {
        guard time.isFinite, player.duration.isFinite, player.duration > 0 else { return }
        player.seek(toFraction: time / player.duration)
    }

    private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(DroppyUI.whiteForeground(0.82))
        .accessibilityLabel(label)
    }

    private func labelCapsule(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.white.opacity(0.1), in: Capsule())
    }
}
