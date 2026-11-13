import SwiftUI

// MARK: - Standardized Music Panel

struct IslandMusicPanel: View {
    let accent: Color
    /// With a store, the page ends with the day (lesson, homework, agents),
    /// as the shelf's Home does; `open` switches to the tapped page.
    var store: DroppyStore?
    var open: (NotchHUDView.Tab) -> Void = { _ in }
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var lyrics = LyricsService.shared

    var body: some View {
        IslandPageTemplate(
            icon: "music.note",
            iconTint: Color(hex: 0xEC4899),
            title: "Now Playing",
            subtitle: player.source != nil ? (player.isPlaying ? "Playing in \(player.source!)" : "Paused \u{00B7} \(player.source!)") : "Apple Music & Spotify",
            trailingHeader: {
                WaveformBadge(player: player, height: 12, width: 16)
            },
            hero: {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        ArtworkTile(cornerRadius: 10)
                            .frame(width: 48, height: 48)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
                            }
                            .shadow(color: (player.artworkTint ?? .black).opacity(0.5), radius: 8, y: 3)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.trackName)
                                .font(DroppyUI.font(12, .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(player.artistName)
                                .font(DroppyUI.font(9.5))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                            if let source = player.source {
                                Text(source)
                                    .font(DroppyUI.font(8, .medium))
                                    .foregroundStyle(DroppyUI.textTertiary)
                            }
                        }

                        Spacer(minLength: 4)

                        HStack(spacing: 10) {
                            compactIcon("backward.fill", size: 10) { player.previous() }
                            Button { player.playPause() } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(.white.opacity(0.18), in: Circle())
                                    .overlay { Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.5) }
                            }
                            .buttonStyle(DroppyPressStyle())
                            compactIcon("forward.fill", size: 10) { player.next() }
                        }
                    }

                    // Track duration timeline scrubber
                    HStack(spacing: 6) {
                        Text(islandClock(player.elapsed))
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.14))
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(hex: 0xEC4899), .white], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(3, proxy.size.width * player.progress))
                            }
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0).onEnded { value in
                                    player.seek(toFraction: value.location.x / max(1, proxy.size.width))
                                }
                            )
                        }
                        .frame(height: 4)
                        Text("-" + islandClock(max(0, player.duration - player.elapsed)))
                    }
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))

                    // Graduated Volume Ruler
                    IslandVolumeSlider(player: player, tint: .white.opacity(0.85))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            },
            secondary: {
                VStack(spacing: 10) {
                    if player.errorMessage != nil { MediaRecoveryRow(player: player) }
                    if let line = lyrics.line(at: player.elapsed) {
                        Text(line)
                            .font(DroppyUI.font(11, .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .id(line)
                            .transition(.opacity)
                            .animation(.easeInOut(duration: 0.25), value: line)
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AUDIO OUTPUT")
                                .font(DroppyUI.font(7.5, .bold))
                                .tracking(0.7)
                                .foregroundStyle(DroppyUI.textTertiary)
                            Text(AudioOutput.currentDeviceName() ?? "Unknown output")
                                .font(DroppyUI.font(9, .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Spacer()
                        Button {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                        } label: {
                            Image(systemName: "airplayaudio")
                                .font(.system(size: 13))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Choose output in Sound settings")
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                    if let store {
                        Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5)
                        HomeDayStrip(store: store, onOpen: open)
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        )
    }

    private func compactIcon(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}


struct IslandVolumeSlider: View {
    @ObservedObject var player: NowPlayingService
    var tint: Color

    var body: some View {
        DroppyRulerSlider(
            value: Binding(
                get: { Double(player.volume * 100.0) },
                set: { player.setVolume($0 / 100.0) }
            ),
            range: 0...100,
            step: 1,
            majorStep: 10,
            tintColor: tint,
            showsReadout: true
        )
    }
}

/// Permission recovery is explicit; opening this row never requests access.
struct MediaRecoveryRow: View {
    @ObservedObject var player: NowPlayingService
    static let automationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(player.errorMessage ?? "")
                .font(DroppyUI.font(9.5))
                .foregroundStyle(DroppyUI.amber)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if player.scriptFailure == .automationDenied {
                    Button("Automation Settings…") { NSWorkspace.shared.open(Self.automationSettingsURL) }
                }
                Button("Try Again") { player.refresh() }
            }
            .font(DroppyUI.font(9.5, .semibold))
            .buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
