import SwiftUI

/// Charge levels for this Mac and any paired accessory that publishes one.
/// Everything here is a read: no pairing, naming or charging is changed.
struct BatteriesDropletView: View {
    @ObservedObject private var service = BatteriesDroplet.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Batteries")).font(DroppyUI.display(15)).foregroundStyle(DroppyUI.text)
                    Text(L10n.s("This Mac and paired accessories"))
                        .font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
                }
                Spacer(minLength: 8)
                Button { service.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(DroppyUI.bodyFont(.semibold))
                        .frame(width: 26, height: 26)
                        .background(DroppyUI.card, in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Refresh battery levels"))
                .disabled(!BatteriesDroplet.isEnabled)
            }

            if service.devices.isEmpty {
                EmptyState(
                    icon: "battery.0",
                    title: L10n.s("No battery reported"),
                    subtitle: L10n.s("This Mac has no internal battery, and no paired accessory reported a charge level.")
                )
            } else {
                VStack(spacing: DroppyUI.Space.s) {
                    ForEach(service.devices) { device in
                        BatteryRow(device: device)
                    }
                }
            }

            Text(L10n.s("Read from the system's public power readings. Nothing is paired, renamed or charged here."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DroppyUI.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { service.setUIVisible(true) }
        .onDisappear { service.setUIVisible(false) }
    }
}

private struct BatteryRow: View {
    let device: BatteryDevice

    var body: some View {
        HStack(spacing: DroppyUI.Space.m) {
            Image(systemName: device.symbolName)
                .font(DroppyUI.font(18))
                .foregroundStyle(device.isCharging ? DroppyUI.mint : DroppyUI.text)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(device.name).font(DroppyUI.emphasisFont(.semibold)).foregroundStyle(DroppyUI.text)
                    Spacer(minLength: 6)
                    Text(device.levelDescription)
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(device.isCharging ? DroppyUI.mint : DroppyUI.textSecondary)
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
        .padding(DroppyUI.Space.m)
        .notchSurface()
    }

    private var fraction: CGFloat {
        guard let level = device.level else { return 0 }
        return CGFloat(level) / 100.0
    }
}
