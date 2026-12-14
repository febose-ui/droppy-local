import SwiftUI

// MARK: - Action bar

enum DropletActionRole {
    case primary
    case secondary
    case destructive
}

/// One button in a droplet action bar. Always at least 34pt tall and fully
/// hit-testable, with the same radius and type as the rest of the suite.
struct DropletActionButton: View {
    let title: String
    var symbol: String?
    var role: DropletActionRole = .secondary
    var expands = true
    var isEnabled = true
    let action: () -> Void

    private var foreground: Color {
        switch role {
        case .primary: .white
        case .secondary: DroppyUI.text
        case .destructive: DroppyUI.test
        }
    }

    private var background: Color {
        switch role {
        case .primary: DroppyUI.accent.opacity(0.9)
        case .secondary: DroppyUI.card
        case .destructive: DroppyUI.test.opacity(0.12)
        }
    }

    private var stroke: Color {
        switch role {
        case .primary: .clear
        case .secondary: .white.opacity(0.11)
        case .destructive: DroppyUI.test.opacity(0.5)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(maxWidth: expands ? .infinity : nil, minHeight: 34)
            .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(Text(title))
    }
}

struct DropletActionBar<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: spacing) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
