import SwiftUI

struct WeatherDropletView: View {
    @ObservedObject var service: WeatherService

    var body: some View {
        DropletHostView(title: L10n.s("Weather"), symbol: "cloud.sun.fill",
                        subtitle: L10n.s("Forecast from Open-Meteo")) {
            if let reading = service.reading {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(reading.temperatureText)
                        .font(DroppyUI.number(30, .semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(reading.description)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.textSecondary)
                    Spacer(minLength: 0)
                }
                if !service.statusText.isEmpty {
                    Text(service.statusText)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            } else {
                HStack(spacing: 8) {
                    if service.isLoading {
                        ProgressView().controlSize(.small)
                    }
                    Text(service.statusText.isEmpty
                         ? L10n.s("Turn Weather on to allow location and load your forecast.")
                         : service.statusText)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
