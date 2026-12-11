import SwiftUI

/// The one flat card every droplet is drawn inside. It owns the header,
/// status, header actions and close control so all droplets start on the same
/// grid: same title position, same 12pt body inset, same surface and corner.
struct DropletHostView<Content: View>: View {
    let title: String
    let symbol: String
    var subtitle: String?
    var status: DropletStatus?
    var headerAction: DropletHeaderAction?
    var headerButton: DropletHeaderButton?
    var spacing: CGFloat = 10
    @Environment(\.dropletDismiss) private var dismiss
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            NotchHairline(faded: true)
                .padding(.top, 9)
                .padding(.bottom, spacing)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .notchSurface(corner: 16)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 9) {
            DropletSymbolTile(symbol: symbol)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 4)

            if let status {
                DropletStatusTag(status: status)
            }
            if let headerButton {
                DropletHeaderTextButton(title: headerButton.title, action: headerButton.action)
            }
            if let headerAction {
                DropletHeaderIconButton(
                    symbol: headerAction.symbol,
                    label: headerAction.label,
                    isEnabled: headerAction.isEnabled,
                    action: headerAction.action
                )
            }
            if let dismiss {
                DropletCloseButton(action: dismiss)
            }
        }
    }
}
