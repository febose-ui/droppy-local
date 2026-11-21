import SwiftUI

struct BreatherView: View {
    @ObservedObject var service: BreatherService

    var body: some View {
        DropletHostView(title: "Breather", symbol: "leaf.fill", subtitle: "Rest your eyes and stretch") {
            VStack(spacing: 10) {
                HStack {
                    Text("Every")
                        .font(DroppyUI.font(11))
                        .foregroundStyle(DroppyUI.textSecondary)
                    Stepper(value: Binding(
                        get: { service.intervalMinutes },
                        set: { service.intervalMinutes = $0 }
                    ), in: BreatherSchedule.minimumInterval...BreatherSchedule.maximumInterval) {
                        Text("\(service.intervalMinutes) min")
                            .font(DroppyUI.number(12, .semibold))
                            .foregroundStyle(DroppyUI.text)
                    }
                    .labelsHidden()
                }

                Text(service.statusText)
                    .font(DroppyUI.font(11))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
