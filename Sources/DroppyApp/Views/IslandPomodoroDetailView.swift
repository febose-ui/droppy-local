import SwiftUI

struct IslandPomodoroDetailView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var pomodoro = PomodoroTimer.shared
    var onBack: (() -> Void)?

    @State private var rulerValue: Double = 38.0

    init(store: DroppyStore, onBack: (() -> Void)? = nil) {
        self.store = store
        self.onBack = onBack
        _rulerValue = State(initialValue: Double(pomodoro.focusMinutes))
    }

    private let daysOfWeek = ["M", "T", "W", "T", "F", "S", "S"]

    public var body: some View {
        VStack(spacing: 10) {
            // Header
            HStack(spacing: 8) {
                if let onBack {
                    Button(action: onBack) {
                        Image(systemName: "arrow.left")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                }

                Image(systemName: "moon.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x8B5CF6))

                Text("Pomodoro")
                    .font(DroppyUI.font(13, .bold))
                    .foregroundStyle(.white)

                Spacer()

                Button {} label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())

                Button {} label: {
                    Image(systemName: "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
            }
            .padding(.horizontal, 4)

            // Top Card with Mode Pills, Ruler Scrubber, Controls and Big Time
            VStack(spacing: 12) {
                // Focus / Break Mode Switcher
                HStack {
                    Button {
                        pomodoro.setPhase(.focus)
                    } label: {
                        Text("Focus")
                            .font(DroppyUI.font(9.5, pomodoro.phase == .focus ? .bold : .medium))
                            .foregroundStyle(pomodoro.phase == .focus ? .white : .white.opacity(0.5))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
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
                            .padding(.vertical, 5)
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
                        get: { Double(pomodoro.focusMinutes) },
                        set: { newMins in
                            pomodoro.setFocusDurationMinutes(Int(newMins))
                        }
                    ),
                    range: 10...60,
                    step: 1,
                    majorStep: 5,
                    tintColor: Color(hex: 0x38BDF8),
                    showsReadout: false
                )
                .frame(height: 38)

                // Controls row & Big Cyan Time Display
                HStack(alignment: .center, spacing: 10) {
                    Button {
                        pomodoro.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text(pomodoro.isRunning ? "Pause" : "Start Timer")
                                .font(DroppyUI.font(11, .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color(hex: 0x0E7490), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())

                    Button {
                        store.soundEnabled.toggle()
                    } label: {
                        Image(systemName: store.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())

                    Button {
                        pomodoro.reset()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())

                    Spacer()

                    Text(islandClock(pomodoro.remaining))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: 0x38BDF8))
                        .contentTransition(.numericText())
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(hex: 0x1E293B).opacity(0.7), location: 0),
                                .init(color: Color(hex: 0x0F172A).opacity(0.8), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    )
            )

            // "This week" Streak & Weekly Bar Chart Section
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("This week")
                        .font(DroppyUI.font(10.5, .bold))
                        .foregroundStyle(.white)

                    Text("\(pomodoro.focusStreakDays)-day streak · \(pomodoro.totalMinutesThisWeek) min")
                        .font(DroppyUI.font(9))
                        .foregroundStyle(.white.opacity(0.45))

                    Spacer()
                }

                // 7-day Bar Chart (M, T, W, T, F, S, S)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<7, id: \.self) { idx in
                        let mins = pomodoro.weeklyFocusMinutes[idx]
                        let isSaturday = idx == 5
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                Capsule()
                                    .fill(Color.white.opacity(0.06))
                                    .frame(width: 14, height: 42)

                                if mins > 0 || isSaturday {
                                    Capsule()
                                        .fill(Color.white)
                                        .frame(width: 14, height: isSaturday ? 36 : CGFloat(min(42, max(6, mins / 4))))
                                }
                            }

                            Text(daysOfWeek[idx])
                                .font(DroppyUI.font(8, isSaturday ? .bold : .medium))
                                .foregroundStyle(isSaturday ? .white : .white.opacity(0.4))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 4)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
