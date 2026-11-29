import SwiftUI

// MARK: - Standardized Music Panel

struct IslandMusicPanel: View {
    let accent: Color
    /// With a store, the lower half is an overview of Droppy (Schedule,
    /// Homework, Agents, Notes, Clips, the Mac); `open` switches to a page.
    var store: DroppyStore?
    var open: (NotchHUDView.Tab) -> Void = { _ in }
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var lyrics = LyricsService.shared
    /// The system output picker is an overlay inside the island, not a sheet
    /// that would cover the menu bar. The AirPlay button opens it.
    @State private var showsOutputPicker = false
    /// Loaded off-main: even a single Core Audio property read is synchronous IPC.
    @State private var outputName: String?

    var body: some View {
        ZStack {
            IslandPageTemplate(
                icon: "house.fill",
                iconTint: Color(hex: 0xEC4899),
                title: store == nil ? L10n.s("Now Playing") : Self.greeting(),
                subtitle: store == nil
                    ? (player.source != nil ? (player.isPlaying ? L10n.f("Playing in %@", player.source!) : L10n.f("Paused \u{00B7} %@", player.source!)) : L10n.s("Apple Music & Spotify"))
                    : Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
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
                                // The lyric being sung, else where it's playing.
                                if let line = lyrics.line(at: player.elapsed) {
                                    HStack(spacing: 4) {
                                        Text(line)
                                            .font(DroppyUI.font(9.5, .medium))
                                            .foregroundStyle(Color(hex: 0xEC4899).opacity(0.9))
                                            .lineLimit(1)
                                        if lyrics.isApproximate {
                                            // Plain lyrics have no timestamps; say so
                                            // rather than passing an estimate off as synced.
                                            Text(LyricsService.unsyncedLabel)
                                                .font(DroppyUI.font(8))
                                                .foregroundStyle(.white.opacity(0.4))
                                                .fixedSize()
                                        }
                                    }
                                    .id(line)
                                    .transition(.opacity)
                                    .animation(.easeInOut(duration: 0.25), value: line)
                                } else if let source = player.source {
                                    Text(player.isPlaying ? source : L10n.f("Paused \u{00B7} %@", source))
                                        .font(DroppyUI.font(9.5, .medium))
                                        .foregroundStyle(DroppyUI.textTertiary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 4)

                            HStack(spacing: 10) {
                                compactIcon("backward.fill", size: 10, label: L10n.s("Previous track")) { player.previous() }
                                Button { player.playPause() } label: {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 26, height: 26)
                                        .background(.white.opacity(0.18), in: Circle())
                                        .overlay { Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.5) }
                                }
                                .buttonStyle(DroppyPressStyle())
                                .accessibilityLabel(player.isPlaying ? L10n.s("Pause") : L10n.s("Play"))
                                compactIcon("forward.fill", size: 10, label: L10n.s("Next track")) { player.next() }
                                compactIcon("airplayaudio", size: 11, label: L10n.s("Choose audio output")) {
                                    showsOutputPicker = true
                                }
                                .help(L10n.f("Playing on %@ · pick an output here", outputName ?? L10n.s("this Mac")))
                            }
                        }

                        // With nothing open, the scrubber and volume give way to
                        // what's left of the day.
                        if store == nil || player.source != nil {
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
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(L10n.s("Playback position"))
                                .accessibilityValue(L10n.f("%lld percent", Int(player.progress * 100)))
                                .accessibilityAdjustableAction { direction in
                                    let delta = direction == .increment ? 0.05 : -0.05
                                    player.seek(toFraction: player.progress + delta)
                                }
                                Text("-" + islandClock(max(0, player.duration - player.elapsed)))
                            }
                            .font(.system(size: 8, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))

                            // Graduated Volume Ruler
                            IslandVolumeSlider(player: player, tint: .white.opacity(0.85))
                        } else {
                            HomeAgenda()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                },
                secondary: {
                    VStack(spacing: DroppyUI.Space.s) {
                        if player.errorMessage != nil { MediaRecoveryRow(player: player) }
                        if let store {
                            HomeOverviewGrid(store: store, open: open)
                        } else {
                            // A browser tab title is a best-effort read, never a
                            // verified Now Playing state. Say so on the card.
                            if let detail = player.browserDetail {
                                Text(detail)
                                    .font(DroppyUI.font(9))
                                    .foregroundStyle(DroppyUI.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            // The short Playing Next label stays as it was; this
                            // line says why a true queue is not available here.
                            if let detail = player.queueDetail {
                                Text(detail)
                                    .font(DroppyUI.font(9))
                                    .foregroundStyle(DroppyUI.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            )

            if showsOutputPicker {
                OutputPickerSheet(onClose: {
                    withAnimation(.snappy(duration: 0.2)) { showsOutputPicker = false }
                    refreshOutputName()
                })
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .task { refreshOutputName() }
    }

    private func refreshOutputName() {
        Task {
            let device = await AudioOutput.currentDeviceOffMain()
            outputName = device?.name
        }
    }

    /// "Good morning" until noon, "Good afternoon" until six, then "Good evening".
    static func greeting(at date: Date = Date(), calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: L10n.s("Good morning")
        case 12..<18: L10n.s("Good afternoon")
        default: L10n.s("Good evening")
        }
    }

    private func compactIcon(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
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
                    Button(L10n.s("Automation Settings…")) { NSWorkspace.shared.open(Self.automationSettingsURL) }
                }
                Button(L10n.s("Try Again")) { player.refresh() }
            }
            .font(DroppyUI.font(9.5, .semibold))
            .buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
