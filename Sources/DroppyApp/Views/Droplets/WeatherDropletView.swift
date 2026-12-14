import SwiftUI

struct WeatherDropletView: View {
    @ObservedObject var service: WeatherService

    private var headerStatus: DropletStatus? {
        if service.isLoading { return DropletStatus(L10n.s("Working"), tone: .active) }
        if service.reading == nil, !service.statusText.isEmpty {
            return DropletStatus(L10n.s("Error"), tone: .error)
        }
        return nil
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Weather"),
            symbol: "cloud.sun.fill",
            subtitle: L10n.s("Forecast from Open-Meteo"),
            status: headerStatus
        ) {
            if let reading = service.reading {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(reading.temperatureText)
                        .font(DroppyUI.number(30, .semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(reading.description)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(L10n.s("Weather")))
                .accessibilityValue(Text("\(reading.temperatureText), \(reading.description)"))

                if !service.statusText.isEmpty {
                    DropletStatusLine(
                        text: service.statusText,
                        tone: .error,
                        symbol: "exclamationmark.triangle.fill"
                    )
                }
            } else if service.isLoading {
                DropletMessage(
                    symbol: "cloud.sun",
                    title: L10n.s("Working"),
                    detail: L10n.s("Forecast from Open-Meteo"),
                    tone: .busy
                )
            } else {
                DropletMessage(
                    symbol: "cloud.sun",
                    title: service.statusText.isEmpty
                        ? L10n.s("Turn Weather on to allow location and load your forecast.")
                        : service.statusText,
                    tone: service.statusText.isEmpty ? .empty : .error
                )
            }
        }
    }
}
