import SwiftUI

struct BreatherView: View {
    @ObservedObject var service: BreatherService

    private var headerStatus: DropletStatus {
        guard service.isEnabled else { return DropletStatus(L10n.s("Off")) }
        return service.nextReminder == nil
            ? DropletStatus(L10n.s("Paused"), tone: .warning)
            : DropletStatus(L10n.s("On"), tone: .active)
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Breather"),
            symbol: "leaf.fill",
            subtitle: L10n.s("Rest your eyes and stretch"),
            status: headerStatus
        ) {
            VStack(alignment: .leading, spacing: 10) {
                DropletInset {
                    DropletStepperRow(
                        label: L10n.s("Every"),
                        value: L10n.f("%lld min", service.intervalMinutes),
                        canDecrement: service.intervalMinutes > BreatherSchedule.minimumInterval,
                        canIncrement: service.intervalMinutes < BreatherSchedule.maximumInterval,
                        decrement: {
                            service.intervalMinutes = max(
                                BreatherSchedule.minimumInterval,
                                service.intervalMinutes - 1
                            )
                        },
                        increment: {
                            service.intervalMinutes = min(
                                BreatherSchedule.maximumInterval,
                                service.intervalMinutes + 1
                            )
                        }
                    )
                }

                DropletStatusLine(
                    text: service.statusText,
                    tone: service.isEnabled && service.nextReminder == nil ? .warning : .neutral
                )
            }
        }
    }
}
