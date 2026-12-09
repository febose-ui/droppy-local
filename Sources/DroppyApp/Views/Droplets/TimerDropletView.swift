import SwiftUI

struct TimerDropletActions {
    let selectPhase: (TimerPhase) -> Void
    let toggle: () -> Void
    let reset: () -> Void
}

enum TimerDropletPrimaryAction: Equatable {
    case start
    case pause
    case resume

    var title: String {
        switch self {
        case .start: L10n.s("Start")
        case .pause: L10n.s("Pause")
        case .resume: L10n.s("Resume")
        }
    }

    var symbol: String {
        switch self {
        case .start, .resume: "play.fill"
        case .pause: "pause.fill"
        }
    }
}

enum TimerDropletPresentation {
    static func primaryAction(isRunning: Bool, remaining: Double, phaseDuration: Double) -> TimerDropletPrimaryAction {
        if isRunning { return .pause }
        return remaining > 0 && remaining != phaseDuration ? .resume : .start
    }

    static func phaseDuration(for phase: TimerPhase, defaults: UserDefaults) -> Double {
        func minutes(_ key: String, _ fallback: Int) -> Int {
            min(1440, max(1, defaults.object(forKey: key) as? Int ?? fallback))
        }
        return TimerDropletLogic.duration(
            for: phase,
            focusMinutes: minutes(DropletKeys.timerFocusMinutes, 25),
            shortMinutes: minutes(DropletKeys.timerShortMinutes, 5),
            longMinutes: minutes(DropletKeys.timerLongMinutes, 15)
        )
    }
}

struct TimerDropletContent: View {
    let phase: TimerPhase
    let remaining: Double
    let phaseDuration: Double
    let countdownText: String
    let isRunning: Bool
    let completedFocusBlocks: Int
    let actions: TimerDropletActions

    private var primaryAction: TimerDropletPrimaryAction {
        TimerDropletPresentation.primaryAction(
            isRunning: isRunning,
            remaining: remaining,
            phaseDuration: phaseDuration
        )
    }

    var body: some View {
        DropletHostView(title: L10n.s("Timer"), symbol: "timer", subtitle: phase.label) {
            VStack(spacing: 10) {
                phaseSelector
                countdownBlock
                controls
            }
        }
    }

    private var phaseSelector: some View {
        HStack(spacing: 6) {
            ForEach(TimerPhase.allCases, id: \.self) { phase in
                phaseButton(phase)
            }
        }
    }

    private func phaseButton(_ phase: TimerPhase) -> some View {
        let selected = self.phase == phase
        return Button { actions.selectPhase(phase) } label: {
            Text(phase.label)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.87)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(selected ? DroppyUI.accent.opacity(0.22) : Color.white.opacity(0.04), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(selected ? DroppyUI.accent.opacity(0.62) : Color.white.opacity(0.06), lineWidth: 1)
                }
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(phase.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var countdownBlock: some View {
        VStack(spacing: 4) {
            Text(countdownText)
                .font(DroppyUI.number(34, .semibold))
                .foregroundStyle(DroppyUI.text)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.s("Time remaining"))
                .accessibilityValue(countdownText)
                .accessibilityAddTraits(.updatesFrequently)

            DropletFactRow(
                label: L10n.s("Completed focus blocks"),
                value: String(completedFocusBlocks)
            )
            .accessibilityElement(children: .combine)
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { actions.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: primaryAction.symbol)
                        .font(DroppyUI.emphasisFont(.semibold))
                    Text(primaryAction.title)
                        .font(DroppyUI.bodyFont(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.87)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(DroppyUI.accent.opacity(0.9), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(primaryAction.title)

            Button { actions.reset() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(DroppyUI.bodyFont(.semibold))
                    Text(L10n.s("Reset"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(DroppyUI.text)
                .padding(.horizontal, 11)
                .frame(minWidth: 74, minHeight: 34)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.s("Reset"))
        }
    }
}

struct TimerDropletView: View {
    @ObservedObject var service: TimerDropletService

    var actions: TimerDropletActions {
        TimerDropletActions(
            selectPhase: { _ = service.selectPhase($0) },
            toggle: { service.toggle() },
            reset: { service.reset() }
        )
    }

    var body: some View {
        TimerDropletContent(
            phase: service.phase,
            remaining: service.remaining,
            phaseDuration: service.isRunning ? 0 : TimerDropletPresentation.phaseDuration(
                for: service.phase,
                defaults: service.defaults
            ),
            countdownText: service.countdownText,
            isRunning: service.isRunning,
            completedFocusBlocks: service.completedFocusBlocks,
            actions: actions
        )
    }
}
