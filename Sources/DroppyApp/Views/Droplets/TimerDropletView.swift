import SwiftUI

struct TimerDropletView: View {
    @ObservedObject var service: TimerDropletService

    var body: some View {
        DropletHostView(title: L10n.s("Timer"), symbol: "timer", subtitle: service.phase.label) {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(TimerPhase.allCases, id: \.self) { phase in
                        Button { service.selectPhase(phase) } label: {
                            Text(phase.label)
                                .font(DroppyUI.font(10, .semibold))
                                .foregroundStyle(service.phase == phase ? DroppyUI.text : DroppyUI.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(service.phase == phase ? Color.white.opacity(0.12) : Color.white.opacity(0.04),
                                            in: Capsule())
                        }
                        .buttonStyle(DroppyPressStyle())
                    }
                    Spacer(minLength: 0)
                }

                Text(service.countdownText)
                    .font(DroppyUI.number(34, .semibold))
                    .foregroundStyle(DroppyUI.text)
                    .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    Button { service.toggle() } label: {
                        Image(systemName: service.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 40, height: 34)
                            .background(DroppyUI.accent.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    Button { service.reset() } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 40, height: 34)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(DroppyUI.text)
                    }
                    Spacer(minLength: 0)
                    Text(L10n.f("%lld done", service.completedFocusBlocks))
                        .font(DroppyUI.font(10))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                .buttonStyle(DroppyPressStyle())
            }
        }
    }
}
