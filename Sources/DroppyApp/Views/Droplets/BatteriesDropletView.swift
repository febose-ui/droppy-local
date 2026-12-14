import SwiftUI

/// Charge levels for this Mac and any paired accessory that publishes one.
/// Everything here is a read: no pairing, naming or charging is changed.
struct BatteriesDropletView: View {
    @ObservedObject private var service = BatteriesDroplet.shared

    private var headerStatus: DropletStatus? {
        service.isRefreshing ? DropletStatus(L10n.s("Working"), tone: .active) : nil
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Batteries"),
            symbol: "battery.75percent",
            subtitle: L10n.s("This Mac and paired accessories"),
            status: headerStatus,
            headerAction: DropletHeaderAction(
                symbol: "arrow.clockwise",
                label: L10n.s("Refresh battery levels"),
                isEnabled: BatteriesDroplet.isEnabled
            ) {
                service.refresh()
            }
        ) {
            VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
                if service.devices.isEmpty {
                    DropletMessage(
                        symbol: "battery.0",
                        title: L10n.s("No battery reported"),
                        detail: L10n.s("This Mac has no internal battery, and no paired accessory reported a charge level.")
                    )
                } else {
                    VStack(spacing: DroppyUI.Space.s) {
                        ForEach(service.devices) { device in
                            BatteryRow(device: device)
                        }
                    }
                }

                DropletFootnote(
                    text: L10n.s("Read from the system's public power readings. Nothing is paired, renamed or charged here.")
                )
            }
        }
        .onAppear {
            if BatteriesDroplet.isEnabled { service.start() }
        }
    }
}

private struct BatteryRow: View {
    let device: BatteryDevice

    var body: some View {
        DropletInset(padding: 10, spacing: 5) {
            HStack(spacing: DroppyUI.Space.m) {
                Image(systemName: device.symbolName)
                    .font(.system(size: 18))
                    .foregroundStyle(device.isCharging ? DroppyUI.mint : DroppyUI.text)
                    .frame(width: 26)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(device.name)
                            .font(DroppyUI.emphasisFont(.semibold))
                            .foregroundStyle(DroppyUI.text)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(device.levelDescription)
                            .font(DroppyUI.number(12))
                            .foregroundStyle(device.isCharging ? DroppyUI.mint : DroppyUI.textSecondary)
                            .lineLimit(1)
                    }
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.12))
                            Capsule()
                                .fill(device.isCharging ? DroppyUI.mint : DroppyUI.accent)
                                .frame(width: proxy.size.width * fraction)
                        }
                    }
                    .frame(height: 4)
                    .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(device.name))
        .accessibilityValue(Text(device.levelDescription))
    }

    private var fraction: CGFloat {
        guard let level = device.level else { return 0 }
        return CGFloat(level) / 100.0
    }
}
