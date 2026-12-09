import SwiftUI

struct ActionRingView: View {
    @ObservedObject var service: ActionRingService
    private var holdChord: String { ActionRingTrigger.holdChord.display }

    var body: some View {
        DropletHostView(title: L10n.s("Ring"), symbol: "circle.circle.fill",
                        subtitle: L10n.f("Your actions — hold %@ to open", holdChord)) {
            GeometryReader { proxy in
                let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                let radius = max(40, min(proxy.size.width, proxy.size.height) / 2 - 34)
                let points = service.actions.indices.compactMap {
                    RingGeometry.point(index: $0, count: service.actions.count, radius: radius, center: center)
                }

                ZStack {
                    Circle()
                        .stroke(DroppyUI.stroke, lineWidth: 1)
                        .frame(width: radius * 2, height: radius * 2)

                    Text(L10n.s("Ring"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.textTertiary)

                    ForEach(service.actions.indices, id: \.self) { index in
                        let action = service.actions[index]
                        if let point = points[safe: index] {
                            Button { service.select(action) } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: action.symbol)
                                        .font(DroppyUI.titleFont(.semibold))
                                    Text(L10n.s(action.title))
                                        .font(DroppyUI.captionFont())
                                }
                                .frame(width: 52, height: 46)
                                .foregroundStyle(DroppyUI.text)
                                .background(Color.white.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                            }
                            .buttonStyle(DroppyPressStyle())
                            .position(point)
                            .accessibilityLabel(L10n.s(action.title))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 190)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
