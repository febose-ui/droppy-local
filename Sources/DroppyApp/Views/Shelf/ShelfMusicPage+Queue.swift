import SwiftUI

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
