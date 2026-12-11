import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Whether the Music page is showing Playing Next, and how many tracks it lists. Kept
/// apart from the player so the panel resizes without observing every poll.
@MainActor
final class HomeQueueState: ObservableObject {
    static let shared = HomeQueueState()
    @Published var isOpen = false
    @Published var rows = 0

    static let rowHeight: CGFloat = 42
    static let maxRows = 4

}

/// The island's one music page, laid out like Droppy's Now Playing: artwork,
/// title and waveform, the scrubber, then queue, transport and output on one
/// row, and the volume ruler. Playing Next opens under it; with the queue
/// closed the room goes to the lyric being sung. Everything about the music is
/// here: there is no separate Home or second Music page.
struct ShelfMusicPage: View {
    let accent: Color
    @ObservedObject var player = NowPlayingService.shared
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject var queue = HomeQueueState.shared
    /// Read off the main actor in `.task`: a `@State` default is evaluated on
    /// every re-init of this view, and each Core Audio property read is IPC.
    @State var output: AudioOutput.Device?
    @State var outputs: [AudioOutput.Device] = []
    /// The system output picker is an overlay inside the island, not a sheet
    /// that would cover the menu bar. Its visibility is shared with the island
    /// so Escape closes the picker before the island itself.
    @ObservedObject var outputPicker = MusicOutputPickerState.shared
    /// Where the scrubber is being dragged to, so the bar and the times follow
    /// the pointer live; the seek itself happens on release.
    @State var scrub: Double?
    @State var hoversScrubber = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// Artwork steps down while Playing Next is open, to leave it the room.
    private var artworkSize: CGFloat { queue.isOpen ? 64 : 134 }
    var tint: Color { player.artworkTint ?? accent }

    var body: some View {
        ZStack {
            // The artwork's colour lights the top of the page, so each track
            // gives it a mood; it fades between tracks and dims when paused.
            RadialGradient(colors: [tint.opacity(player.isPlaying ? 0.26 : 0.12), .clear],
                           center: .topLeading, startRadius: 4, endRadius: 330)
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: tint)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: player.isPlaying)

            VStack(spacing: 0) {
                playerRow
                // The scrubber, controls and volume keep one place in the stack
                // so they glide when the queue opens. Closed, they sit at the
                // foot of the page and the room above them is the lyric's (or
                // plain breathing space); open, they follow the player and
                // Playing Next takes the room beneath.
                if queue.isOpen {
                    Spacer(minLength: 12)
                } else {
                    VStack(spacing: 10) {
                        if player.errorMessage != nil { MediaRecoveryRow(player: player) }
                        if player.source == nil {
                            EmptyState(
                                icon: "music.note",
                                title: L10n.s("Nothing playing"),
                                subtitle: L10n.s("Open Music or Spotify and the controls, artwork and lyrics appear here."),
                                actionTitle: L10n.s("Open Music"),
                                action: {
                                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
                                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                                    }
                                }
                            )
                        } else {
                            notes
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                }
                transport
                if queue.isOpen {
                    if player.errorMessage != nil {
                        MediaRecoveryRow(player: player).padding(.top, DroppyUI.Space.m)
                    }
                    PlayingNextList(player: player)
                        .padding(.top, DroppyUI.Space.ml)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .transition(.opacity)
                }
            }
            .padding(.top, ShelfMetrics.musicTop)
            .padding(.bottom, 22)
            .padding(.horizontal, ShelfMetrics.schoolInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if outputPicker.isOpen {
                OutputPickerSheet(onClose: {
                    withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.2), reduceMotion: reduceMotion)) { outputPicker.isOpen = false }
                })
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: queue.isOpen)
        .onDisappear { outputPicker.isOpen = false }
        .onChange(of: player.trackName) { _, _ in
            if queue.isOpen { player.refreshQueue() }
        }
        .onChange(of: player.upNext.count, initial: true) { _, count in
            if queue.rows != count {
                withAnimation(DroppyUI.Motion.adaptive(.spring(response: 0.32, dampingFraction: 0.86), reduceMotion: reduceMotion)) { queue.rows = count }
            }
        }
    }

    private var playerRow: some View {
        HStack(alignment: .top, spacing: 14) {
            ArtworkTile(cornerRadius: DroppyUI.rTile)
                .frame(width: artworkSize, height: artworkSize)
                .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
                .shadow(color: tint.opacity(0.5), radius: 12, y: 4)
                // Paused, the artwork settles back a little, as in Music itself.
                .scaleEffect(player.isPlaying || reduceMotion ? 1 : 0.94)
                .opacity(player.isPlaying ? 1 : 0.82)
                .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: player.isPlaying)

            VStack(alignment: .leading, spacing: 1) {
                Text(player.trackName)
                    .font(DroppyUI.font(queue.isOpen ? 15 : 19, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(player.artistName)
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(DroppyUI.whiteForeground(0.6))
                    .lineLimit(1)
                Text(sourceLine)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
            // A new track slides its words in rather than swapping them.
            .id(player.trackName)
            .transition(.opacity.combined(with: .offset(y: 5)))
            // Centred beside the artwork, whatever size it is.
            .frame(height: artworkSize)

            Spacer(minLength: 6)

            HomeWaveform(isPlaying: player.isPlaying, tint: tint)
                .frame(width: 26, height: 16)
                .padding(.top, DroppyUI.Space.xs)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: player.trackName)
    }

    /// Where it's playing, or that nothing is: "Playing in Spotify", "Paused · Music".
    private var sourceLine: String {
        guard let source = player.source else { return L10n.s("Apple Music & Spotify") }
        return player.isPlaying ? L10n.f("Playing in %@", source) : L10n.f("Paused \u{00B7} %@", source)
    }

    /// The lyric being sung, with what's known about where the queue and the
    /// track come from. Nothing here is drawn when there is nothing to say.
    @ViewBuilder
    private var notes: some View {
        VStack(spacing: 6) {
            if let line = lyrics.line(at: player.elapsed) {
                VStack(spacing: 3) {
                    Text(line)
                        .font(DroppyUI.titleFont(.medium))
                        .foregroundStyle(DroppyUI.Palette.musicPink.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .id(line)
                        .transition(.opacity)
                    if lyrics.isApproximate {
                        // Plain lyrics have no timestamps; say so rather than
                        // passing an estimate off as synced.
                        Text(LyricsService.unsyncedLabel)
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.whiteForeground(0.4))
                    }
                }
                .animation(DroppyUI.Motion.adaptive(.easeInOut(duration: 0.25), reduceMotion: reduceMotion), value: line)
            }
            // A browser tab title is a best-effort read, never a verified Now
            // Playing state, and a true queue isn't always available: say so.
            if let detail = player.browserDetail { caption(detail) }
            if let detail = player.queueDetail { caption(detail) }
        }
        .frame(maxWidth: .infinity)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(DroppyUI.captionFont())
            .foregroundStyle(DroppyUI.textTertiary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A bar 18 pt tall to hit, 5 pt (8 under the pointer or a drag) to look
    /// at. Dragging moves it and the times live; letting go seeks.

}
