import SwiftUI

/// One bounded volume adjustment shared by arrow keys and VoiceOver. Five
/// points is large enough to be useful and small enough not to jump mute to
/// half volume in one step.
enum MusicVolumeKeyboard {
    static let step = 5.0

    static func adjustedPercent(current: Double, forward: Bool) -> Double {
        let delta = forward ? step : -step
        return min(100, max(0, (current + delta).rounded()))
    }
}

// MARK: - Music controls shared by the Music page

/// The Music page's volume row: a mute button, the tick ruler, and a quiet
/// percentage. It is deliberately lighter than the transport above it — the
/// old full-width ruler card put an 18 pt readout beside the track title, which
/// made the volume the loudest thing on the page. The ruler keeps its ticks and
/// pointer so it still reads as a measured control rather than a bare slider.
struct IslandVolumeSlider: View {
    @ObservedObject var player: NowPlayingService
    var tint: Color
    /// False while the source is read-only (a browser tab) or nothing is
    /// playing, so the row doesn't look adjustable when a drag would do nothing.
    var enabled: Bool = true
    @State private var lastAudible: Double = 0.5

    private var isMuted: Bool { !player.volume.isFinite || player.volume <= 0.005 }
    private var percent: Double { player.volume.isFinite ? min(100, max(0, player.volume * 100)) : 0 }
    private var speaker: String {
        if isMuted { return "speaker.slash.fill" }
        switch player.volume {
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Button(action: toggleMute) {
                Image(systemName: speaker)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isMuted ? DroppyUI.test : tint)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .disabled(!enabled)
            .accessibilityLabel(isMuted ? L10n.s("Unmute") : L10n.s("Mute"))
            .accessibilityValue(isMuted ? L10n.s("Off") : L10n.f("%lld percent", Int(percent.rounded())))
            .help(isMuted ? L10n.s("Unmute") : L10n.s("Mute"))

            VolumeRuler(percent: percent, tint: isMuted ? DroppyUI.test : tint, enabled: enabled) {
                player.setVolume($0 / 100)
            }

            Text(isMuted ? L10n.s("Off") : "\(Int(percent.rounded()))")
                .font(DroppyUI.font(DroppyUI.TextSize.body, .semibold, rounded: true))
                .monospacedDigit()
                .foregroundStyle(isMuted ? DroppyUI.test : tint.opacity(0.8))
                .frame(width: 24, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(height: 26)
        .opacity(enabled ? 1 : 0.4)
        .allowsHitTesting(enabled)
        .onAppear { remember(player.volume) }
        .onChange(of: player.volume) { _, value in remember(value) }
    }

    private func remember(_ value: Double) {
        if value.isFinite, value > 0.005 { lastAudible = min(1, value) }
    }

    private func toggleMute() {
        if isMuted {
            player.setVolume(max(0.05, lastAudible))
        } else {
            lastAudible = player.volume
            player.setVolume(0)
        }
    }
}

/// 0…100 across the row. Ticks every 2.5 with a longer mark every 10, numbers
/// every 20, and a pointer whose label it hides so the two don't collide.
private struct VolumeRuler: View {
    var percent: Double
    var tint: Color
    var enabled: Bool
    var onChange: (Double) -> Void
    @State private var hovering = false

    private let intervals = 40
    private var active: Bool { hovering && enabled }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let clamped = percent.isFinite ? min(100, max(0, percent)) : 0
            ZStack(alignment: .bottomLeading) {
                ticks(width: width, clamped: clamped)
                pointer
                    .position(x: min(width - 3, max(3, width * clamped / 100)), y: 15)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard enabled else { return }
                        let fraction = min(1, max(0, gesture.location.x / width))
                        onChange((fraction * 100).rounded())
                    }
            )
            .onHover { hovering = $0 }
        }
        .frame(height: 26)
        .help(L10n.s("Volume"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.s("Volume"))
        .accessibilityValue((!percent.isFinite || percent <= 0) ? L10n.s("Off") : L10n.f("%lld percent", Int(min(100, max(0, percent)).rounded())))
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            onChange(MusicVolumeKeyboard.adjustedPercent(current: percent, forward: direction == .increment))
        }
        // Keyboard path to the same adjustment the drag and VoiceOver give.
        // Right/up raise volume; left/down lower it. A disabled read-only
        // source stays out of the key loop instead of offering a dead stop.
        .focusable(enabled)
        .onKeyPress(.leftArrow) { adjust(forward: false) }
        .onKeyPress(.rightArrow) { adjust(forward: true) }
        .onKeyPress(.upArrow) { adjust(forward: true) }
        .onKeyPress(.downArrow) { adjust(forward: false) }
    }

    private func adjust(forward: Bool) -> KeyPress.Result {
        guard enabled else { return .ignored }
        onChange(MusicVolumeKeyboard.adjustedPercent(current: percent, forward: forward))
        return .handled
    }

    private func ticks(width: CGFloat, clamped: Double) -> some View {
        let spacing = width / CGFloat(intervals + 1)
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(0...intervals, id: \.self) { index in
                let value = Double(index) * 100 / Double(intervals)
                let major = index % 4 == 0
                let numbered = major && index > 0 && index < intervals && index % 8 == 0
                VStack(spacing: 2) {
                    if numbered {
                        Text("\(Int(value))")
                            .font(DroppyUI.font(DroppyUI.TextSize.caption, .semibold, rounded: true))
                            .foregroundStyle(tint.opacity(active ? 0.95 : 0.7))
                            // The pointer stands over this row; hide the number
                            // it would cut through instead of drawing both.
                            .opacity(abs(value - clamped) < 8 ? 0 : 1)
                            .fixedSize()
                            .frame(width: max(1, spacing), height: 8)
                    } else {
                        Spacer().frame(height: 8)
                    }
                    RoundedRectangle(cornerRadius: 0.5)
                        .fill(tint.opacity(major ? (active ? 0.8 : 0.55) : (active ? 0.42 : 0.26)))
                        .frame(width: major ? 1.2 : 1, height: major ? 7 : 4)
                }
                .frame(width: max(1, spacing))
            }
        }
        .frame(maxWidth: .infinity, alignment: .bottom)
    }

    private var pointer: some View {
        VStack(spacing: 1) {
            Capsule().fill(Color.white).frame(width: 2, height: 12)
            Image(systemName: "triangle.fill")
                .font(.system(size: 5.5))
                .foregroundStyle(tint)
        }
        .frame(height: 18, alignment: .bottom)
        .allowsHitTesting(false)
    }
}

/// Permission recovery is explicit; opening this row never requests access.
struct MediaRecoveryRow: View {
    @ObservedObject var player: NowPlayingService
    static let automationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(player.errorMessage ?? "")
                .font(DroppyUI.captionFont())
                .foregroundStyle(DroppyUI.amber)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if player.scriptFailure == .automationDenied {
                    Button(L10n.s("Automation Settings…")) { NSWorkspace.shared.open(Self.automationSettingsURL) }
                }
                Button(L10n.s("Try Again")) { player.refresh() }
            }
            .font(DroppyUI.captionFont(.semibold))
            .buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
