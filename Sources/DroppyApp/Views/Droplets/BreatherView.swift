import SwiftUI

struct BreatherView: View {
    @ObservedObject var service: BreatherService

    var body: some View {
        DropletHostView(title: L10n.s("Breather"), symbol: "leaf.fill", subtitle: L10n.s("Rest your eyes and stretch")) {
            VStack(spacing: 10) {
                HStack {
                    Text(L10n.s("Every"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                    Stepper(value: Binding(
                        get: { service.intervalMinutes },
                        set: { service.intervalMinutes = $0 }
                    ), in: BreatherSchedule.minimumInterval...BreatherSchedule.maximumInterval) {
                        Text(L10n.f("%lld min", service.intervalMinutes))
                            .font(DroppyUI.number(12, .semibold))
                            .foregroundStyle(DroppyUI.text)
                    }
                    .labelsHidden()
                }

                Text(service.statusText)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
