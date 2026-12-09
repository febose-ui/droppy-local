import SwiftUI

/// A single, flat card that every part-A droplet is drawn inside. Keeps the
/// island's one-surface look: no nested cards, no second tab bar.
struct DropletHostView<Content: View>: View {
    let title: String
    let symbol: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(DroppyUI.titleFont(.semibold))
                    .foregroundStyle(DroppyUI.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            content
        }
        .padding(DroppyUI.Space.ml)
        .notchSurface()
    }
}

/// Row used inside droplet views for a value and its short explanation.
struct DropletFactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
            Spacer(minLength: 8)
            Text(value).font(DroppyUI.bodyFont(.semibold)).foregroundStyle(DroppyUI.text)
        }
    }
}
