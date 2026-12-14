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
    // The shared default is only the immutable nil value; sheet-specific
    // closures are stored inside each environment, never in this global.
    nonisolated(unsafe) static let defaultValue: (() -> Void)? = nil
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
                .font(DroppyUI.mono(9, .semibold))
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
                .font(DroppyUI.bodyFont(.semibold))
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
