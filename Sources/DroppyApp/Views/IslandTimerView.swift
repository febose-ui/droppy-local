import SwiftUI

public struct IslandTimerView: View {
    @ObservedObject var timer = TimerService.shared
    var onBack: (() -> Void)?
    @State private var isPinned: Bool = false

    private let presets: [Int] = [1, 3, 5, 10, 15, 25, 45, 60]

    public init(onBack: (() -> Void)? = nil) {
        self.onBack = onBack
    }

    public var body: some View {
        VStack(spacing: 12) {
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

                Image(systemName: "timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)

                Text(timer.mode.rawValue)
                    .font(DroppyUI.font(13, .bold))
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    timer.setPreset(minutes: 25)
                } label: {
                    Image(systemName: "gobackward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .help("Reset to 25m default")

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        isPinned.toggle()
                    }
                } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isPinned ? Color(hex: 0xF59E0B) : .white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(isPinned ? Color(hex: 0xF59E0B).opacity(0.2) : Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .help("Pin timer HUD")
            }
            .padding(.horizontal, 4)

            // Segmented mode switcher
            HStack(spacing: 2) {
                ForEach(TimerService.Mode.allCases) { mode in
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            timer.mode = mode
                        }
                    } label: {
                        Text(mode.rawValue)
                            .font(DroppyUI.font(9.5, timer.mode == mode ? .semibold : .medium))
                            .foregroundStyle(timer.mode == mode ? .white : .white.opacity(0.5))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .background(
                                timer.mode == mode ? Color.white.opacity(0.18) : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(DroppyPressStyle())
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.06), in: Capsule())

            // Large Digital Readout
            VStack(spacing: 8) {
                Text(timer.formattedTime)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())

                Rectangle()
                    .fill(Color.white.opacity(0.1))
                    .frame(height: 1)
                    .frame(maxWidth: 240)
            }
            .padding(.vertical, 4)

            // Control Buttons
            HStack(spacing: 12) {
                Button {
                    timer.reset()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Reset")
                            .font(DroppyUI.font(10.5, .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(DroppyPressStyle())

                Button {
                    timer.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(timer.isRunning ? "Pause" : "Start")
                            .font(DroppyUI.font(11, .bold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .white.opacity(0.2), radius: 6, y: 2)
                }
                .buttonStyle(DroppyPressStyle())
            }

            if timer.mode == .timer {
                // Presets
                HStack(alignment: .center, spacing: 8) {
                    Text("PRESETS")
                        .font(DroppyUI.font(7.5, .bold))
                        .foregroundStyle(.white.opacity(0.35))
                        .frame(width: 50, alignment: .leading)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(presets, id: \.self) { min in
                                Button {
                                    timer.setPreset(minutes: min)
                                } label: {
                                    Text("\(min) min")
                                        .font(DroppyUI.font(9, .medium))
                                        .foregroundStyle(.white.opacity(0.8))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4.5)
                                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(DroppyPressStyle())
                            }
                        }
                    }
                }
                .padding(.top, 4)

                // Adjust
                HStack(alignment: .center, spacing: 8) {
                    Text("ADJUST")
                        .font(DroppyUI.font(7.5, .bold))
                        .foregroundStyle(.white.opacity(0.35))
                        .frame(width: 50, alignment: .leading)

                    HStack(spacing: 8) {
                        Button {
                            timer.adjust(minutes: -1)
                        } label: {
                            Text("— 1 min")
                                .font(DroppyUI.font(9, .medium))
                                .foregroundStyle(.white.opacity(0.8))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(DroppyPressStyle())

                        Button {
                            timer.adjust(minutes: 1)
                        } label: {
                            Text("+ 1 min")
                                .font(DroppyUI.font(9, .medium))
                                .foregroundStyle(.white.opacity(0.8))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(DroppyPressStyle())
                    }
                    Spacer()
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
