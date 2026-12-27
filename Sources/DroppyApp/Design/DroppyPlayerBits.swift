import AppKit
import SwiftUI

// MARK: - Shared player bits

struct PlayerProgressBar: View {
    @ObservedObject var player: NowPlayingService
    var showsTimes = true
    var tint: Color = .white

    var body: some View {
        let hasTiming = player.duration > 0
        VStack(spacing: 5) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    if hasTiming {
                        Capsule()
                            .fill(tint)
                            .frame(width: max(4, proxy.size.width * player.progress))
                    }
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
            .accessibilityValue(L10n.f("%lld percent", Int((player.progress * 100).rounded())))
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? 0.05 : -0.05
                player.seek(toFraction: player.progress + delta)
            }

            if showsTimes {
                HStack {
                    Text(hasTiming ? Self.clock(player.elapsed) : "--:--")
                    Spacer()
                    Text(hasTiming ? "-" + Self.clock(max(0, player.duration - player.elapsed)) : "--:--")
                }
                .font(DroppyUI.mono(DroppyUI.TextSize.caption, .medium))
                .foregroundStyle(.white.opacity(0.48))
            }
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let clamped = min(seconds, Double(Int32.max - 1))
        let total = Int(clamped.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct TransportControls: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var player: NowPlayingService
    var size: CGFloat = 17
    var spacing: CGFloat = 26

    var body: some View {
        HStack(spacing: spacing) {
            transportIcon("backward.fill", label: L10n.s("Previous track"), size: size) { player.previous() }
            Button { player.playPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .font(DroppyUI.systemScaled(size + 6))
                    .frame(width: size + 18, height: size + 18)
                    .contentShape(Circle())
            }
            .accessibilityLabel(player.isPlaying ? L10n.s("Pause") : L10n.s("Play"))
            .modifier(HoverSheen(radius: 99, amount: 0.08))
            transportIcon("forward.fill", label: L10n.s("Next track"), size: size) { player.next() }
        }
        .buttonStyle(DroppyPressStyle())
        .foregroundStyle(.white)
    }

    private func transportIcon(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DroppyUI.systemScaled(size, weight: .medium))
                .frame(width: size + 14, height: size + 14)
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
        .modifier(HoverSheen(radius: 99, amount: 0.08))
    }
}

struct WaveformBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var player: NowPlayingService
    var height: CGFloat = 16
    var width: CGFloat = 22

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [DroppyUI.pink, DroppyUI.accent],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.5, height: barHeight(index))
            }
        }
        .frame(width: width, height: height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5).repeatForever(autoreverses: true), value: player.isPlaying)
        .accessibilityHidden(true)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let base: [CGFloat] = [0.45, 1.0, 0.65, 0.85]
        return height * base[index % base.count]
    }
}
