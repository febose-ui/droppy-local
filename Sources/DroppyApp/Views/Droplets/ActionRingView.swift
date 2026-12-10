import SwiftUI

struct ActionRingView: View {
    @ObservedObject var service: ActionRingService
    private var holdChord: String { ActionRingTrigger.holdChord.display }

    var body: some View {
        DropletHostView(
            title: L10n.s("Ring"),
            symbol: "circle.circle.fill",
            subtitle: L10n.f("Your actions — hold %@ to open", holdChord)
        ) {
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
                        .accessibilityHidden(true)

                    Text(L10n.s("Ring"))
                        .font(DroppyUI.font(10, .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .accessibilityHidden(true)

                    ForEach(service.actions.indices, id: \.self) { index in
                        let action = service.actions[index]
                        if let point = points[safe: index] {
                            Button { service.select(action) } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: action.symbol)
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(L10n.s(action.title))
                                        .font(DroppyUI.font(9))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(width: 52, height: 46)
                                .foregroundStyle(DroppyUI.text)
                                .background(
                                    .white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(DroppyPressStyle())
                            .position(point)
                            .help(L10n.s(action.title))
                            .accessibilityLabel(Text(L10n.s(action.title)))
                            .accessibilityHint(Text(L10n.s(DropletRingAction.isCopyAction(action) ? "Copy" : "Open")))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(L10n.s("Ring")))
            }
            .frame(height: 220)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
