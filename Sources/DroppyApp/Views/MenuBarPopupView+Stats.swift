import SwiftUI

struct MenuBarStatsStrip: View {
    @ObservedObject var stats: SystemStatsService
    let accentColor: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let clampedCPU = stats.cpuUsageFraction.isFinite ? min(1, max(0, stats.cpuUsageFraction)) : 0
        let cpuPercent = Int((clampedCPU * 100).rounded())
        Group {
            if DroppyUI.isLargeType(scale: DroppyUI.typeScale(for: dynamicTypeSize)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) {
                        batteryItem
                        cpuItem(percent: cpuPercent)
                        Spacer(minLength: 2)
                    }
                    HStack(spacing: 12) {
                        memoryItem
                        Spacer(minLength: 2)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    batteryItem
                    cpuItem(percent: cpuPercent)
                    memoryItem
                    Spacer(minLength: 2)
                }
            }
        }
        .font(DroppyUI.bodyFont(.semibold))
        .foregroundStyle(DroppyUI.text.opacity(0.68))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.s("System status"))
        .accessibilityValue(statsAccessibilityValue(cpuPercent: cpuPercent))
    }

    @ViewBuilder
    private var batteryItem: some View {
        if stats.battery.hasBattery {
            statItem(
                icon: stats.battery.symbolName,
                tint: stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textSecondary,
                text: "\(stats.battery.level)%"
            )
        }
    }

    private func cpuItem(percent: Int) -> some View {
        statItem(
            icon: "cpu",
            tint: DroppyUI.textSecondary,
            text: L10n.f("%lld%% CPU", percent)
        )
    }

    private var memoryItem: some View {
        statItem(
            icon: "memorychip",
            tint: DroppyUI.textSecondary,
            text: stats.memory.formatted
        )
    }

    private func statItem(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .monospacedDigit()
        }
    }

    private func statsAccessibilityValue(cpuPercent: Int) -> String {
        var parts: [String] = []
        if stats.battery.hasBattery {
            parts.append(
                stats.battery.isCharging
                    ? L10n.f("Battery %lld percent, charging", stats.battery.level)
                    : L10n.f("Battery %lld percent", stats.battery.level)
            )
        }
        parts.append(L10n.f("CPU %lld%%", cpuPercent))
        parts.append(L10n.f("Memory %@", stats.memory.formatted))
        return parts.joined(separator: ", ")
    }
}
