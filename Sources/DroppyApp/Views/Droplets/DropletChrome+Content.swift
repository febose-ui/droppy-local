import SwiftUI

// MARK: - Body pieces

/// The inset panel used for a row or a field group inside the droplet card.
/// Subtler than the outer surface so panels read as part of one card.
struct DropletInset<Content: View>: View {
    var padding: CGFloat = 10
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                .white.opacity(0.045),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.06), lineWidth: 0.75)
            }
    }
}

/// A field surface shared by every droplet text field and editor.
struct DropletField<Content: View>: View {
    var minHeight: CGFloat = 30
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(minHeight: minHeight, alignment: .leading)
            .background(
                .white.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 0.75)
            }
    }
}

/// The one status line for "couldn't load", "copied", and other short states.
struct DropletStatusLine: View {
    let text: String
    var tone: DropletTone = .neutral
    var symbol: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(DroppyUI.bodyFont())
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tone == .neutral ? DroppyUI.textSecondary : tone.color)
        .accessibilityElement(children: .combine)
    }
}

/// The one empty/busy/error block. `busy` swaps the symbol for a spinner.
struct DropletMessage: View {
    enum Tone { case empty, busy, success, error }

    let symbol: String
    let title: String
    var detail: String?
    var tone: Tone = .empty

    private var tint: Color {
        switch tone {
        case .empty: DroppyUI.textTertiary
        case .busy: DroppyUI.accent
        case .success: DroppyUI.mint
        case .error: DroppyUI.test
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            if tone == .busy {
                ProgressView()
                    .controlSize(.small)
                    .tint(DroppyUI.accent)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .light))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(tone == .error ? DroppyUI.test : DroppyUI.text)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(detail ?? ""))
    }
}

/// The one footnote style for the honest "only this folder / on this Mac"
/// explanations that sit at the foot of a droplet.
struct DropletFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DroppyUI.bodyFont())
            .foregroundStyle(DroppyUI.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A value row with a label on the left and the value on the right.
struct DropletFactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
            Spacer(minLength: 8)
            Text(value).font(DroppyUI.number(11)).foregroundStyle(DroppyUI.text)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A compact stepper with 28pt targets, used where a system Stepper would be
/// too small to hit inside a droplet.
struct DropletStepperRow: View {
    let label: String
    let value: String
    var canDecrement = true
    var canIncrement = true
    let decrement: () -> Void
    let increment: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .accessibilityHidden(true)
            Spacer(minLength: 4)
            stepButton("minus", label: L10n.s("Minus"), enabled: canDecrement, action: decrement)
            Text(value)
                .font(DroppyUI.number(12))
                .foregroundStyle(DroppyUI.text)
                .lineLimit(1)
                .frame(minWidth: 52)
                .multilineTextAlignment(.center)
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(value))
            stepButton("plus", label: L10n.s("Plus"), enabled: canIncrement, action: increment)
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: .contain)
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(enabled ? DroppyUI.text : DroppyUI.textTertiary)
                .frame(width: 28, height: 28)
                .background(DroppyUI.card, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(Text(label))
    }
}

