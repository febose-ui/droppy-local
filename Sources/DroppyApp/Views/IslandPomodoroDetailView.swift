import SwiftUI

struct IslandPomodoroDetailView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var pomodoro = PomodoroTimer.shared
    var onBack: (() -> Void)?

    init(store: DroppyStore, onBack: (() -> Void)? = nil) {
        self.store = store
        self.onBack = onBack
    }

    private var subtitle: String {
        if let subject = pomodoro.revisionSubject { return "Revising \(subject)" }
        if pomodoro.isRunning { return "Active session \u{00B7} \(pomodoro.phase == .focus ? "Focus" : "Break")" }
        return pomodoro.phase == .focus ? "Ready to focus \u{00B7} Set duration" : "Break \u{00B7} Set duration"
    }

    /// The ruler edits the length of whichever phase is showing.
    private var rulerRange: ClosedRange<Double> { pomodoro.phase == .focus ? 10...90 : 1...30 }

    private let daysOfWeek = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        IslandPageTemplate(
            icon: "timer",
            iconTint: Color(hex: 0x8B5CF6),
            title: "Focus & Pomodoro",
            subtitle: subtitle,
            trailingHeader: {
                HStack(spacing: 6) {
                    if let onBack {
                        Button(action: onBack) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.8))
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                    }

                    Button {
                        store.focusSoundEnabled.toggle()
                    } label: {
                        Image(systemName: store.focusSoundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(store.focusSoundEnabled ? Color(hex: 0x38BDF8) : DroppyUI.textTertiary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Toggle session completion sound")

                    Button {
                        pomodoro.reset()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Reset timer")
                }
            },
            hero: {
                VStack(spacing: 8) {
                    // Mode Switcher (Focus vs Break)
                    HStack {
                        Button {
                            pomodoro.setPhase(.focus)
                        } label: {
                            Text("Focus")
                                .font(DroppyUI.font(9.5, pomodoro.phase == .focus ? .bold : .medium))
                                .foregroundStyle(pomodoro.phase == .focus ? .white : .white.opacity(0.5))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 4)
                                .background(
                                    pomodoro.phase == .focus ? Color.white.opacity(0.18) : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(DroppyPressStyle())

                        Spacer()

                        Button {
                            pomodoro.setPhase(.rest)
                        } label: {
                            Text("Break")
                                .font(DroppyUI.font(9.5, pomodoro.phase == .rest ? .bold : .medium))
                                .foregroundStyle(pomodoro.phase == .rest ? Color(hex: 0x38BDF8) : .white.opacity(0.5))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 4)
                                .background(
                                    pomodoro.phase == .rest ? Color(hex: 0x0284C7).opacity(0.35) : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(DroppyPressStyle())
                    }

                    // Ruler Slider
                    DroppyRulerSlider(
                        value: Binding(
                            get: {
                                let minutes = pomodoro.phase == .focus ? pomodoro.focusMinutes : pomodoro.restMinutes
                                return min(rulerRange.upperBound, max(rulerRange.lowerBound, Double(minutes)))
                            },
                            set: { newMins in
                                pomodoro.setMinutes(Int(newMins.rounded()), for: pomodoro.phase)
                                // While idle, the readout follows the ruler even if
                                // the paused session had already run for a while.
                                if !pomodoro.isRunning, pomodoro.remaining != pomodoro.duration(for: pomodoro.phase) {
                                    pomodoro.reset()
                                }
                            }
                        ),
                        range: rulerRange,
                        step: 1,
                        majorStep: pomodoro.phase == .focus ? 10 : 5,
                        tintColor: Color(hex: 0x38BDF8),
                        showsReadout: false
                    )
                    .frame(height: 36)

                    // Controls row & Big Cyan Time Display
                    HStack(alignment: .center, spacing: 10) {
                        Button {
                            pomodoro.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: pomodoro.isRunning ? "pause.fill" : "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                                Text(pomodoro.isRunning ? "Pause" : "Start Timer")
                                    .font(DroppyUI.font(10, .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                pomodoro.isRunning
                                    ? Color.white.opacity(0.20)
                                    : Color(hex: 0x0284C7),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(DroppyPressStyle())

                        Spacer()

                        Text(islandClock(pomodoro.remaining))
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color(hex: 0x38BDF8))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            },
            secondary: {
                VStack(spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("THIS WEEK")
                                .font(DroppyUI.font(8, .bold))
                                .tracking(0.7)
                                .foregroundStyle(DroppyUI.textTertiary)
                            Text("\(pomodoro.focusStreakDays)-day streak \u{00B7} \(pomodoro.totalMinutesThisWeek) min total")
                                .font(DroppyUI.font(9.5, .semibold))
                                .foregroundStyle(.white)
                        }
                        Spacer()
                    }

                    // 7-day Bar chart
                    let weekly = pomodoro.weeklyFocusMinutes
                    let todayIndex = pomodoro.todayWeekIndex
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(0..<7, id: \.self) { index in
                            let mins = weekly[index]
                            let maxMins = max(60, weekly.max() ?? 60)
                            let heightRatio = CGFloat(mins) / CGFloat(maxMins)

                            VStack(spacing: 4) {
                                ZStack(alignment: .bottom) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.07))
                                        .frame(width: 22, height: 50)
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [Color(hex: 0x38BDF8), Color(hex: 0x0284C7)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                        .frame(width: 22, height: mins > 0 ? max(6, 50 * heightRatio) : 0)
                                }

                                Text(daysOfWeek[index])
                                    .font(DroppyUI.font(8, .bold))
                                    .foregroundStyle(index == todayIndex ? Color(hex: 0x38BDF8) : DroppyUI.textTertiary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)

                    Divider().overlay(Color.white.opacity(0.08))

                    // Quick duration adjustments
                    HStack(spacing: 6) {
                        Text("Add:")
                            .font(DroppyUI.font(8, .bold))
                            .foregroundStyle(DroppyUI.textTertiary)
                        durationAddChip("+1m", minutes: 1)
                        durationAddChip("+5m", minutes: 5)
                        durationAddChip("+10m", minutes: 10)
                        durationAddChip("+15m", minutes: 15)
                        Spacer()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        )
    }

    private func durationAddChip(_ label: String, minutes: Int) -> some View {
        Button {
            pomodoro.addTime(TimeInterval(minutes * 60))
        } label: {
            Text(label)
                .font(DroppyUI.font(8.5, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                }
        }
        .buttonStyle(DroppyPressStyle())
    }
}
