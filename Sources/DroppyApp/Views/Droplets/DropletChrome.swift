import SwiftUI

// MARK: - Shared droplet chrome
//
// One visual system for every droplet: a single flat card with the same
// header, status tag, header actions, close control, body spacing, inset
// panels, action bar and empty/busy/error states. Values are deliberately
// local to the droplets so the island's own shell (NotchKit) is untouched.

/// The status colours every droplet state reads from.
enum DropletTone: Equatable {
    case neutral
    case active
    case success
    case warning
    case error

    var color: Color {
        switch self {
        case .neutral: DroppyUI.textSecondary
        case .active: DroppyUI.accent
        case .success: DroppyUI.mint
        case .warning: DroppyUI.amber
        case .error: DroppyUI.test
        }
    }
}

/// A short state shown at the right of a droplet header: LIVE, OFF, WORKING.
struct DropletStatus: Equatable {
    let text: String
    let tone: DropletTone

    init(_ text: String, tone: DropletTone = .neutral) {
        self.text = text
        self.tone = tone
    }
}

/// One icon-only header action, e.g. Refresh or Rescan.
struct DropletHeaderAction {
    let symbol: String
    let label: String
    var isEnabled: Bool
    let action: () -> Void

    init(symbol: String, label: String, isEnabled: Bool = true, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.isEnabled = isEnabled
        self.action = action
    }
}

/// A short text button in the header, e.g. Choose folder / Disconnect.
struct DropletHeaderButton {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
}

// MARK: - Dismiss action
//
// The sheet that hosts a droplet injects this, so every droplet gets the same
// close button without each one taking a closure of its own. Outside a sheet
// there is no dismiss action and no close button is drawn.

private struct DropletDismissKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var dropletDismiss: (() -> Void)? {
        get { self[DropletDismissKey.self] }
        set { self[DropletDismissKey.self] = newValue }
    }
}

// MARK: - Header pieces

/// A small accent tile for the droplet's symbol. Decorative: the title beside
/// it already names the droplet.
struct DropletSymbolTile: View {
    let symbol: String
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .fill(DroppyUI.accent.opacity(0.14))
            .frame(width: size, height: size)
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                    .strokeBorder(DroppyUI.accent.opacity(0.26), lineWidth: 0.75)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(DroppyUI.accent)
            }
            .accessibilityHidden(true)
    }
}

/// The short caps state in the header. The dot carries the tone even when the
/// tag has to truncate in a narrow droplet.
struct DropletStatusTag: View {
    let status: DropletStatus

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(status.tone.color)
                .frame(width: 4, height: 4)
            Text(status.text.uppercased())
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .tracking(0.7)
                .lineLimit(1)
        }
        .foregroundStyle(status.tone.color)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(status.tone.color.opacity(0.13), in: Capsule(style: .continuous))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(status.text))
    }
}

/// The 28pt circular controls in the header: refresh, folder, close.
struct DropletHeaderIconButton: View {
    let symbol: String
    let label: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DroppyUI.text)
                .frame(width: 28, height: 28)
                .background(DroppyUI.card, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.42)
        .help(label)
        .accessibilityLabel(Text(label))
    }
}

/// A small capsule for a named header action such as Choose folder.
struct DropletHeaderTextButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(DroppyUI.font(10.5, .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(DroppyUI.text)
                .padding(.horizontal, 9)
                .frame(minHeight: 28)
                .background(DroppyUI.card, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 0.75)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .help(title)
        .accessibilityLabel(Text(title))
    }
}

struct DropletCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(width: 28, height: 28)
                .background(DroppyUI.card, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(L10n.s("Close"))
        .accessibilityLabel(Text(L10n.s("Close")))
    }
}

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
                .font(DroppyUI.font(10))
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
                .font(DroppyUI.font(11.5, .semibold))
                .foregroundStyle(tone == .error ? DroppyUI.test : DroppyUI.text)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(DroppyUI.font(10))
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
            .font(DroppyUI.font(10))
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
            Text(label).font(DroppyUI.font(11)).foregroundStyle(DroppyUI.textSecondary)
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
                .font(DroppyUI.font(11))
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
                    .font(DroppyUI.font(11, .semibold))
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
