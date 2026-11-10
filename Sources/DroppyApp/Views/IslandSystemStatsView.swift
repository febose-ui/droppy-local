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
            subtitle: "\(stats.chipName) \u{00B7} \(stats.networkName)",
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
                // Droppy's Stats: a ring and a big figure each for CPU and RAM,
                // with the last minute drawn underneath.
                VStack(spacing: 10) {
                    HStack(alignment: .top, spacing: 0) {
                        ringStat(
                            label: "CPU", symbol: "cpu",
                            percent: stats.cpuUsageFraction, detail: nil,
                            tint: Self.cpuTint, ringLeading: true
                        )
                        Spacer(minLength: 12)
                        ringStat(
                            label: "RAM", symbol: "memorychip.fill",
                            percent: stats.memory.fraction, detail: stats.memory.formatted,
                            tint: Self.ramTint, ringLeading: false
                        )
                    }
                    HStack(spacing: 18) {
                        Sparkline(data: stats.cpuHistory, tint: Self.cpuTint, ceiling: 1)
                        Sparkline(data: stats.memoryHistory, tint: Self.ramTint, ceiling: 1)
                    }
                    .frame(height: 38)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            },
            secondary: {
                VStack(spacing: 0) {
                    if stats.battery.hasBattery {
                        detailRow(
                            symbol: stats.battery.symbolName,
                            title: "Battery",
                            detail: stats.battery.statusDescription,
                            value: "\(stats.battery.level)%",
                            progress: Double(stats.battery.level) / 100,
                            tint: stats.battery.level < 20 && !stats.battery.isCharging ? DroppyUI.test : DroppyUI.mint
                        )
                    }
                    detailRow(
                        symbol: "internaldrive.fill",
                        title: "Disk",
                        detail: String(format: "%.0f GB total", stats.diskTotalGB),
                        value: "\(stats.diskFreeFormatted) free",
                        progress: stats.diskTotalGB > 0 ? 1 - stats.diskFreeGB / stats.diskTotalGB : 0,
                        tint: Color(hex: 0xF59E0B)
                    )
                    HStack(spacing: 10) {
                        rowIcon("network", tint: Color(hex: 0x38BDF8))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(stats.networkName)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("\u{2193} \(stats.formattedNetworkThroughput)   \u{2191} \(stats.formattedUploadThroughput)")
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .frame(width: 150, alignment: .leading)
                        Sparkline(data: stats.networkHistory, tint: Color(hex: 0x38BDF8), ceiling: nil)
                            .frame(height: 26)
                    }
                    .frame(height: 46)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        )
    }

    private static let cpuTint = Color(hex: 0x9B9DF5)
    private static let ramTint = Color(hex: 0x5EE6B8)

    private func ringStat(label: String, symbol: String, percent: Double, detail: String?, tint: Color, ringLeading: Bool) -> some View {
        let ring = ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 5)
            Circle()
                .trim(from: 0, to: min(1, max(0.015, percent)))
                .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.5), value: percent)
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
        }
        .frame(width: 46, height: 46)

        let figure = VStack(alignment: ringLeading ? .leading : .trailing, spacing: -1) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(Int((percent * 100).rounded()))")
                    .font(.system(size: 26, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text("%")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            if let detail {
                Text(detail.uppercased())
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
            }
        }

        return VStack(alignment: ringLeading ? .leading : .trailing, spacing: 5) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(ringLeading ? .white.opacity(0.55) : tint)
            HStack(spacing: 10) {
                if ringLeading { ring; figure } else { figure; ring }
            }
        }
    }

    private func rowIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 26, height: 26)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func detailRow(symbol: String, title: String, detail: String, value: String, progress: Double, tint: Color) -> some View {
        HStack(spacing: 10) {
            rowIcon(symbol, tint: tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .frame(width: 150, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(tint)
                        .frame(width: max(4, proxy.size.width * min(1, max(0, progress))))
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 4)
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 84, alignment: .trailing)
        }
        .frame(height: 46)
    }
}

/// A rolling line with a soft fill under it. `ceiling` fixes the top of the
/// scale (1 for a fraction); nil scales to the largest value shown.
private struct Sparkline: View {
    let data: [Double]
    let tint: Color
    let ceiling: Double?

    var body: some View {
        GeometryReader { proxy in
            let points = points(in: proxy.size)
            ZStack {
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: proxy.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                } else {
                    Rectangle().fill(tint.opacity(0.3)).frame(height: 1)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard data.count > 1 else { return [] }
        let top = max(0.01, ceiling ?? (data.max() ?? 1))
        let step = size.width / CGFloat(data.count - 1)
        return data.enumerated().map { index, value in
            // Keep the stroke inside the frame at both extremes.
            let y = (size.height - 2) * (1 - CGFloat(min(1, max(0, value / top)))) + 1
            return CGPoint(x: CGFloat(index) * step, y: y)
        }
    }
}
