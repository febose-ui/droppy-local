import AppKit
import SwiftUI

/// Posts a real notification that the lead can wire to Pulse. The tile never
/// claims the launcher is already installed.
struct LauncherCommandTile: View {
    var body: some View {
        Button {
            onMain {
                NotificationCenter.default.post(
                    name: .droppyCommandCenterLaunch,
                    object: nil,
                    userInfo: ["action": "pulse"]
                )
            }
        } label: {
            CommandTileFrame(title: L10n.s("Pulse"), symbol: "bolt.fill", tint: DroppyUI.amber) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.s("Quick launcher · open request sent"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(L10n.s("Quick launcher · open request sent"))
                    HStack {
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DroppyUI.amber)
                            .frame(width: 26, height: 26)
                            .liquidGlassPill(in: Circle(), tint: DroppyUI.amber, interactive: false, darkVeil: 0.22)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .buttonStyle(DroppyPressStyle())
        .help(L10n.s("Send an open request to Pulse"))
        .accessibilityLabel(L10n.s("Open Pulse launcher"))
        .accessibilityHint(L10n.s("Send an open request to Pulse"))
    }
}

/// The Timer droplet is a real service (registered in `DropletRegistry`) whose
/// countdown already appears on the closed pill. Show that same live countdown
/// here with a start/pause control, rather than claiming no timer exists.
struct TimersCommandTile: View {
    @State private var countdownText = TimerDropletService.shared.countdownText
    @State private var phase = TimerDropletService.shared.phase
    @State private var isRunning = TimerDropletService.shared.isRunning

    var body: some View {
        CommandTileFrame(
            title: L10n.s("Timers"),
            symbol: "timer",
            tint: isRunning ? DroppyUI.mint : DroppyUI.textSecondary
        ) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(countdownText)
                        .font(DroppyUI.number(15).monospacedDigit())
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Text(phase.label)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(phase.label)
                }
                Spacer(minLength: 2)
                Button {
                    onMain { TimerDropletService.shared.toggle() }
                } label: {
                    Image(systemName: isRunning ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(isRunning ? DroppyUI.mint : DroppyUI.text)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .help(isRunning ? L10n.s("Pause") : L10n.s("Start"))
                .accessibilityLabel(isRunning ? L10n.s("Pause") : L10n.s("Start"))
                .accessibilityValue("\(countdownText) · \(phase.label)")
            }
        }
        .onReceive(TimerDropletService.shared.$remaining) { remaining in
            let text = TimerDropletLogic.format(remaining)
            if text != countdownText { countdownText = text }
        }
        .onReceive(TimerDropletService.shared.$phase.removeDuplicates()) { phase = $0 }
        .onReceive(TimerDropletService.shared.$isRunning.removeDuplicates()) { isRunning = $0 }
    }
}

