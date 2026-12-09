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
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var queue = HomeQueueState.shared
    /// Read off the main actor in `.task`: a `@State` default is evaluated on
    /// every re-init of this view, and each Core Audio property read is IPC.
    @State private var output: AudioOutput.Device?
    @State private var outputs: [AudioOutput.Device] = []
    /// The system output picker is an overlay inside the island, not a sheet
    /// that would cover the menu bar.
    @State private var showsOutputPicker = false
    /// Where the scrubber is being dragged to, so the bar and the times follow
    /// the pointer live; the seek itself happens on release.
    @State private var scrub: Double?
    @State private var hoversScrubber = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Artwork steps down while Playing Next is open, to leave it the room.
    private var artworkSize: CGFloat { queue.isOpen ? 64 : 134 }
    private var tint: Color { player.artworkTint ?? accent }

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

            if showsOutputPicker {
                OutputPickerSheet(onClose: {
                    withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.2), reduceMotion: reduceMotion)) { showsOutputPicker = false }
                })
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: queue.isOpen)
        .onChange(of: player.trackName) { _, _ in
            if queue.isOpen { player.refreshQueue() }
        }
        .onChange(of: player.upNext.count, initial: true) { _, count in
            if queue.rows != count {
                withAnimation(DroppyUI.Motion.adaptive(.spring(response: 0.32, dampingFraction: 0.86), reduceMotion: reduceMotion)) { queue.rows = count }
            }
        }
    }

    /// Scrubber, transport and volume: the part of the page that doesn't change.
    private var transport: some View {
        VStack(spacing: 0) {
            progressRow
            controlRow.padding(.top, DroppyUI.Space.s)
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5).padding(.top, DroppyUI.Space.ml).padding(.bottom, DroppyUI.Space.m)
            IslandVolumeSlider(player: player, tint: .white.opacity(0.85))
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
    private var progressRow: some View {
        let shown = scrub ?? player.progress
        let elapsed = scrub.map { $0 * player.duration } ?? player.elapsed
        let active = hoversScrubber || scrub != nil
        return HStack(spacing: 8) {
            Text(islandClock(elapsed))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(active ? 0.22 : 0.16))
                    Capsule().fill(.white.opacity(active ? 1 : 0.85))
                        .frame(width: max(5, proxy.size.width * shown))
                }
                .frame(height: active ? 8 : 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { scrub = MusicScrub.fraction(x: $0.location.x, width: proxy.size.width) }
                        .onEnded { value in
                            player.seek(toFraction: MusicScrub.fraction(x: value.location.x, width: proxy.size.width))
                            scrub = nil
                        }
                )
                .onHover { hoversScrubber = $0 }
            }
            .frame(height: 18)
            // Between polls the bar glides rather than stepping once a second.
            .animation(reduceMotion || scrub != nil ? nil : .linear(duration: 0.9), value: player.progress)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: active)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.s("Playback position"))
            .accessibilityValue(L10n.f("%lld percent", Int(player.progress * 100)))
            .accessibilityAdjustableAction { direction in
                player.seek(toFraction: IslandAccessibility.seekFraction(
                    current: player.progress, forward: direction == .increment))
            }
            // Keyboard path to the same seek the drag and VoiceOver give.
            .focusable()
            .onKeyPress(.leftArrow) {
                player.seek(toFraction: IslandAccessibility.seekFraction(current: player.progress, forward: false))
                return .handled
            }
            .onKeyPress(.rightArrow) {
                player.seek(toFraction: IslandAccessibility.seekFraction(current: player.progress, forward: true))
                return .handled
            }
            Text("-" + islandClock(max(0, player.duration - elapsed)))
        }
        .font(DroppyUI.bodyFont())
        .monospacedDigit()
        .foregroundStyle(DroppyUI.whiteForeground(0.55))
    }

    /// Queue on the left, output on the right, transport dead centre between.
    private var controlRow: some View {
        ZStack {
            HStack(spacing: 18) {
                control("backward.fill", size: 17, label: L10n.s("Previous track")) { player.previous() }
                control(player.isPlaying ? "pause.fill" : "play.fill", size: 23, label: player.isPlaying ? L10n.s("Pause") : L10n.s("Play")) { player.playPause() }
                    .contentTransition(.symbolEffect(.replace))
                control("forward.fill", size: 17, label: L10n.s("Next track")) { player.next() }
            }
            HStack {
                queueButton
                Spacer()
                outputMenu
            }
        }
        .frame(height: 32)
    }

    private var queueButton: some View {
        Button {
            let opening = !queue.isOpen
            if opening { player.refreshQueue() }
            withAnimation(DroppyUI.Motion.adaptive(.spring(response: 0.34, dampingFraction: 0.86), reduceMotion: reduceMotion)) { queue.isOpen = opening }
        } label: {
            Image(systemName: "list.bullet")
                .font(DroppyUI.titleFont(.semibold))
                .foregroundStyle(DroppyUI.whiteForeground(queue.isOpen ? 1 : 0.6))
                .frame(width: 34, height: 32)
                .background {
                    if queue.isOpen {
                        RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous).fill(.white.opacity(0.16))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(queue.isOpen ? L10n.s("Hide Playing Next") : L10n.s("Show Playing Next"))
        .help(L10n.s("Playing Next"))
    }

    private var outputMenu: some View {
        Menu {
            ForEach(outputs) { device in
                Button {
                    Task {
                        if await AudioOutput.setDefaultOffMain(device.id) { output = device }
                    }
                } label: {
                    Label(device.name, systemImage: device.id == output?.id ? "checkmark" : device.symbol)
                }
            }
            Divider()
            Button(L10n.s("Choose audio output")) {
                withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.2), reduceMotion: reduceMotion)) { showsOutputPicker = true }
            }
        } label: {
            Image(systemName: output?.symbol ?? "laptopcomputer")
                .font(DroppyUI.titleFont(.medium))
                .foregroundStyle(DroppyUI.whiteForeground(0.6))
                .frame(width: 34, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(output.map { L10n.f("Sound output: %@", $0.name) } ?? L10n.s("Sound output"))
        .help(output.map { L10n.f("Playing on %@", $0.name) } ?? L10n.s("Sound output"))
        .task {
            let (list, current) = await AudioOutput.cachedSnapshotOffMain()
            outputs = list
            output = current
        }
    }

    private func control(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DroppyUI.font(size))
                .foregroundStyle(.white)
                .frame(width: 38, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(label)
    }
}

/// The small equaliser beside the title. It moves while music plays and rests
/// as short bars when paused, tinted from the artwork.
struct HomeWaveform: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isPlaying: Bool
    let tint: Color
    private let weights: [CGFloat] = [0.5, 0.85, 0.6, 1.0, 0.7, 0.4]

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !isPlaying || reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(weights.indices, id: \.self) { index in
                    let phase = isPlaying ? sin(time * 7 + Double(index) * 1.7) * 0.5 + 0.5 : 0.12
                    Capsule()
                        .fill(tint)
                        .frame(width: 2.5, height: 3 + 12 * weights[index] * CGFloat(phase))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .opacity(isPlaying ? 1 : 0.55)
        .accessibilityHidden(true)
    }
}

/// What plays after this track. Clicking one plays it now.
struct PlayingNextList: View {
    @ObservedObject var player: NowPlayingService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if player.upNext.isEmpty {
                Text(player.upNextNote ?? L10n.s("Looking for what's next…"))
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(DroppyUI.whiteForeground(0.5))
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .center)
            } else {
                Text(L10n.s("Playing Next"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.whiteForeground(0.55))
                    .frame(height: 16)
                    .padding(.bottom, DroppyUI.Space.s)
                // Takes the room the page has left and scrolls past it, so the
                // page never grows (every page is one height).
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(player.upNext.prefix(HomeQueueState.maxRows)) { track in
                            row(track)
                        }
                    }
                }
            }
        }
    }

    private func row(_ track: QueuedTrack) -> some View {
        Button { player.play(track) } label: {
            HStack(spacing: 10) {
                Group {
                    if let image = player.upNextArtwork[track.id] {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color.white.opacity(0.08)
                            Image(systemName: "music.note")
                                .font(DroppyUI.emphasisFont(.medium))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    Text(track.name)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(DroppyUI.whiteForeground(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DroppyUI.Space.s)
            .frame(height: HomeQueueState.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HoverRowStyle(base: 0))
        .padding(.horizontal, -6)
        .help(L10n.f("Play %@", track.name))
    }
}

/// The scrubber's arithmetic, kept apart so it can be tested: a pointer
/// position along the bar is a fraction of the track, never outside 0...1 even
/// when the drag leaves the bar.
enum MusicScrub {
    static func fraction(x: CGFloat, width: CGFloat) -> Double {
        guard width > 0, x.isFinite else { return 0 }
        return Double(min(1, max(0, x / width)))
    }
}
