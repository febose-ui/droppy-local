import AppKit
import SwiftUI

struct IslandSystemStatsView: View {
    @ObservedObject var stats = SystemStatsService.shared
    var onBack: (() -> Void)?

    init(onBack: (() -> Void)? = nil) {
        self.onBack = onBack
    }

    var body: some View {
        IslandPageTemplate(
            icon: "gauge.with.dots.needle.bottom.50percent",
            iconTint: Color(hex: 0x10B981),
            title: "System Stats",
            subtitle: "Apple Silicon \u{00B7} \(stats.networkName)",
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
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8, weight: .bold))
                            Text("Activity Monitor")
                                .font(DroppyUI.font(8, .medium))
                        }
                        .foregroundStyle(DroppyUI.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                }
            },
            hero: {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        // CPU Gauge
                        gaugeCard(
                            icon: "cpu",
                            title: "\(Int((stats.cpuUsageFraction * 100).rounded()))%",
                            subtitle: "CPU Load",
                            progress: stats.cpuUsageFraction,
                            tint: Color(hex: 0x10B981)
                        )

                        // Memory Gauge
                        gaugeCard(
                            icon: "memorychip",
                            title: stats.memory.formatted,
                            subtitle: "RAM Used",
                            progress: stats.memory.fraction,
                            tint: Color(hex: 0x38BDF8)
                        )

                        // Battery Gauge
                        gaugeCard(
                            icon: stats.battery.isCharging ? "bolt.fill" : "battery.75",
                            title: "\(stats.battery.level)%",
                            subtitle: stats.battery.isPluggedIn ? "Plugged in" : "On Battery",
                            progress: Double(stats.battery.level) / 100.0,
                            tint: stats.battery.isCharging ? DroppyUI.mint : (stats.battery.level < 20 ? DroppyUI.test : DroppyUI.mint)
                        )
                    }

                    HStack(spacing: 12) {
                        HStack(spacing: 5) {
                            Circle().fill(Color(hex: 0x10B981)).frame(width: 5, height: 5)
                            Text("Network: \(stats.networkName)")
                                .font(DroppyUI.font(8.5, .medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Image(systemName: "internaldrive")
                                .font(.system(size: 8.5))
                                .foregroundStyle(DroppyUI.textTertiary)
                            Text("\(stats.diskFreeFormatted) Free")
                                .font(DroppyUI.font(8.5, .medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            },
            secondary: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PAST 5 MINUTES")
                        .font(DroppyUI.font(8, .bold))
                        .tracking(0.7)
                        .foregroundStyle(DroppyUI.textTertiary)

                    // CPU Sparkline
                    sparklineRow(
                        title: "CPU",
                        value: "\(Int((stats.cpuUsageFraction * 100).rounded()))%",
                        data: stats.cpuHistory,
                        lineColor: Color(hex: 0x10B981)
                    )

                    // Memory Sparkline
                    sparklineRow(
                        title: "Memory",
                        value: "\(Int((stats.memory.fraction * 100).rounded()))%",
                        data: stats.memoryHistory,
                        lineColor: Color(hex: 0x38BDF8)
                    )

                    // Network Sparkline
                    sparklineRow(
                        title: "Network",
                        value: "\(stats.formattedNetworkThroughput)",
                        data: stats.networkHistory,
                        lineColor: Color(hex: 0xF59E0B)
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        )
    }

    private func gaugeCard(icon: String, title: String, subtitle: String, progress: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(DroppyUI.font(13, .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(3, proxy.size.width * CGFloat(min(1.0, max(0.02, progress)))))
                }
            }
            .frame(height: 4)

            Text(subtitle)
                .font(DroppyUI.font(7.5, .medium))
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func sparklineRow(title: String, value: String, data: [Double], lineColor: Color) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DroppyUI.font(8.5, .semibold))
                    .foregroundStyle(.white)
                Text(value)
                    .font(DroppyUI.font(7.5, .medium))
                    .monospacedDigit()
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .frame(width: 58, alignment: .leading)

            GeometryReader { proxy in
                Path { path in
                    guard data.count > 1 else { return }
                    let step = proxy.size.width / CGFloat(data.count - 1)
                    let maxVal = max(0.01, data.max() ?? 1.0)

                    for (index, val) in data.enumerated() {
                        let x = CGFloat(index) * step
                        let y = proxy.size.height - (CGFloat(val / maxVal) * proxy.size.height)
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(lineColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 24)
            .background(Color.white.opacity(0.02), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}
