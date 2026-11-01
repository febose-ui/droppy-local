import AppKit
import SwiftUI

public struct IslandSystemStatsView: View {
    @ObservedObject var stats = SystemStatsService.shared
    var onBack: (() -> Void)?

    public init(onBack: (() -> Void)? = nil) {
        self.onBack = onBack
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 9) {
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

                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x34D399))

                    Text("System Stats")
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

                // Top Two Cards (Performance, Power & Network)
                HStack(spacing: 9) {
                    // Performance
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Performance")
                                .font(DroppyUI.font(9.5, .bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                            } label: {
                                Text("Open System Monitor")
                                    .font(DroppyUI.font(7.5, .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            .buttonStyle(DroppyPressStyle())
                        }
                        Text("CPU \(Int((stats.cpuUsageFraction * 100).rounded()))%")
                            .font(DroppyUI.font(8.5, .medium))
                            .foregroundStyle(.white.opacity(0.7))
                        Text("Memory \(stats.memory.formatted)")
                            .font(DroppyUI.font(8.5, .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )

                    // Power and network
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Power and network")
                            .font(DroppyUI.font(9.5, .bold))
                            .foregroundStyle(.white)
                        Text("Battery \(stats.battery.level)% · \(stats.battery.isPluggedIn ? "Plugged in" : "On Battery")")
                            .font(DroppyUI.font(8.5, .medium))
                            .foregroundStyle(.white.opacity(0.7))
                        Text("Connected · \(stats.networkName)")
                            .font(DroppyUI.font(8.5, .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )
                }

                // Past Five Minutes Section
                VStack(alignment: .leading, spacing: 6) {
                    Text("Past five minutes")
                        .font(DroppyUI.font(9.5, .bold))
                        .foregroundStyle(.white)

                    // CPU Graph
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("CPU")
                                .font(DroppyUI.font(7.5, .semibold))
                                .foregroundStyle(.white.opacity(0.45))
                            Spacer()
                            Text("\(Int((stats.cpuUsageFraction * 100).rounded()))%")
                                .font(DroppyUI.font(8.5, .bold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        SparklineView(data: stats.cpuHistory, lineColor: .white.opacity(0.85), fillColor: .white.opacity(0.08))
                            .frame(height: 22)
                    }

                    // Memory Graph
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Memory")
                                .font(DroppyUI.font(7.5, .semibold))
                                .foregroundStyle(.white.opacity(0.45))
                            Spacer()
                            Text("\(Int((stats.memory.fraction * 100).rounded()))%")
                                .font(DroppyUI.font(8.5, .bold))
                                .foregroundStyle(Color(hex: 0x34D399))
                        }
                        SparklineView(data: stats.memoryHistory, lineColor: Color(hex: 0x34D399), fillColor: Color(hex: 0x34D399).opacity(0.12))
                            .frame(height: 18)
                    }

                    // Network Graph
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Network")
                                .font(DroppyUI.font(7.5, .semibold))
                                .foregroundStyle(.white.opacity(0.45))
                            Spacer()
                            Text("↓ \(String(format: "%.1f", stats.currentDownloadKBps)) KB/s · ↑ \(String(format: "%.1f", stats.currentUploadKBps)) KB/s")
                                .font(DroppyUI.font(8.5, .bold))
                                .foregroundStyle(Color(hex: 0xF59E0B))
                        }
                        SparklineView(data: stats.networkDownloadHistory, lineColor: Color(hex: 0xF59E0B), fillColor: Color(hex: 0xF59E0B).opacity(0.08))
                            .frame(height: 20)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )

                // Storage Card
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Storage")
                            .font(DroppyUI.font(9.5, .bold))
                            .foregroundStyle(.white)
                        Text("Macintosh HD")
                            .font(DroppyUI.font(8))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    Text(String(format: "%.1f GB free", stats.diskFreeGB))
                        .font(DroppyUI.font(9, .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

public struct SparklineView: View {
    let data: [Double]
    let lineColor: Color
    let fillColor: Color

    public var body: some View {
        GeometryReader { geo in
            let points = self.normalizedPoints(in: geo.size)
            if points.count >= 2 {
                ZStack {
                    // Fill path
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        path.addLine(to: points[0])
                        for pt in points.dropFirst() {
                            path.addLine(to: pt)
                        }
                        path.addLine(to: CGPoint(x: points.last!.x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(fillColor)

                    // Line stroke
                    Path { path in
                        path.move(to: points[0])
                        for pt in points.dropFirst() {
                            path.addLine(to: pt)
                        }
                    }
                    .stroke(lineColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard !data.isEmpty else { return [] }
        let maxVal = max(0.01, data.max() ?? 1.0)
        let stepX = size.width / CGFloat(max(1, data.count - 1))

        return data.enumerated().map { idx, val in
            let x = CGFloat(idx) * stepX
            let normalizedY = 1.0 - CGFloat(val / maxVal)
            let y = max(2, min(size.height - 2, normalizedY * size.height))
            return CGPoint(x: x, y: y)
        }
    }
}
