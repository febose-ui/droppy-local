import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Rows

struct SInfo: View {
    let help: String

    var body: some View {
        Image(systemName: "info.circle.fill")
            .font(DroppyUI.systemFont(.s11))
            .foregroundStyle(SettingsMetrics.tertiary)
            .help(help)
            .accessibilityLabel(L10n.s("More information"))
            .accessibilityHint(help)
    }
}

struct SRowSeparator: View {
    var body: some View {
        Rectangle()
            .fill(SettingsMetrics.separator)
            .frame(height: 1)
            .padding(.horizontal, 10)
            .accessibilityHidden(true)
    }
}

struct SRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var help: String?
    var symbol: String?
    var tile: AnyView?
    var height: CGFloat?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            SRowSeparator()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        if let symbol {
                            Image(systemName: symbol)
                                .font(DroppyUI.emphasisFont())
                                .foregroundStyle(SettingsMetrics.secondary)
                                .frame(width: 15)
                                .accessibilityHidden(true)
                        }
                        if let tile { tile }
                        Text(title)
                            .font(DroppyUI.emphasisFont())
                            // Rows keep a fixed rhythm, so a title that cannot
                            // fit truncates instead of wrapping under the clip.
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(title)
                        if let help { SInfo(help: help) }
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(SettingsMetrics.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                trailing()
                    // Controls keep their intrinsic width; long titles truncate.
                    .layoutPriority(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, DroppyUI.typeScale > 1 && subtitle != nil ? 6 : 0)
            // Explicit heights are minimums so a wrapped subtitle grows the
            // row instead of being clipped by it; Dynamic Type scales the
            // minimum too rather than squeezing scaled text into 52 pt.
            .frame(minHeight: (height ?? (subtitle == nil ? 36 : 52)) * DroppyUI.typeScale)
        }
    }
}

/// Lightweight switch at the mini size the recording shows.
struct SSwitch: View {
    @Binding var isOn: Bool
    var label: String? = nil

    var body: some View {
        DroppySwitchRepresentable(
            isOn: $isOn,
            width: 28,
            height: 16,
            accessibilityLabel: label
        )
        .frame(width: 28, height: 16)
    }
}

struct SToggleRow: View {
    let title: String
    var subtitle: String?
    var help: String?
    var symbol: String?
    var tile: AnyView?
    @AppStorage private var isOn: Bool

    init(_ title: String, key: String, on: Bool = false, subtitle: String? = nil, help: String? = nil, symbol: String? = nil, tile: AnyView? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.help = help
        self.symbol = symbol
        self.tile = tile
        _isOn = AppStorage(wrappedValue: on, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        SRow(title: title, subtitle: subtitle, help: help, symbol: symbol, tile: tile) {
            // The title sits in an adjacent Text, so the switch carries the
            // same label for VoiceOver.
            SSwitch(isOn: $isOn, label: title)
                .accessibilityLabel(title)
        }
    }
}

struct SCheck: View {
    let title: String
    @AppStorage private var isOn: Bool

    init(_ title: String, key: String, on: Bool = false) {
        self.title = title
        _isOn = AppStorage(wrappedValue: on, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        DroppyCheckboxRepresentable(title: title, isOn: $isOn)
            .fixedSize()
    }
}

struct SMenu: View {
    let options: [String]
    var symbols: [String: String] = [:]
    @AppStorage private var selection: String

    init(key: String, options: [String], selected: String, symbols: [String: String] = [:]) {
        self.options = options
        self.symbols = symbols
        _selection = AppStorage(wrappedValue: selected, SettingsKey.storageKey(key), store: .droppy)
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(L10n.s(option)) { selection = option }
            }
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    if let symbol = symbols[selection] {
                        Image(systemName: symbol).font(DroppyUI.systemFont(.s11))
                    }
                    Text(L10n.s(selection))
                        .font(DroppyUI.systemFont(.s13))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 220, alignment: .trailing)
                        .help(L10n.s(selection))
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(DroppyUI.systemFont(.s8, weight: .bold))
                    .foregroundStyle(.white.opacity(DroppyUI.Opacity.a85))
                    .frame(width: 18, height: 18)
                    .background(SettingsMetrics.chip, in: Circle())
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct SMenuRow: View {
    let title: String
    var help: String?
    let key: String
    let options: [String]
    let selected: String
    var symbols: [String: String] = [:]

    var body: some View {
        SRow(title: title, help: help) {
            SMenu(key: key, options: options, selected: selected, symbols: symbols)
        }
    }
}

struct SFlatButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DroppyUI.emphasisFont(prominent ? .semibold : .regular))
            .foregroundStyle(.white)
            .padding(.horizontal, prominent ? 14 : 12)
            .frame(height: prominent ? 26 : 25)
            .background(
                prominent ? DroppyUI.Palette.prominentBlue : SettingsMetrics.chip,
                in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct SSetUp: View {
    @EnvironmentObject private var model: SettingsModel
    var label = L10n.s("Set up")
    var name = "Set up"
    var chevron = true
    var action: (() -> Void)?

    init(label: String = L10n.s("Set up"), name: String = "Set up", chevron: Bool = true, action: (() -> Void)? = nil) {
        self.label = label
        self.name = name
        self.chevron = chevron
        self.action = action
    }

    /// A button with nothing behind it is not drawn at all, rather than
    /// offering a click that does nothing.
    @ViewBuilder
    var body: some View {
        if let action { button(action) }
    }

    private func button(_ action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: 7) {
                Text(label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 260, alignment: .trailing)
                    .help(label)
                if chevron {
                    Image(systemName: "chevron.right").font(DroppyUI.systemFont(.s9, weight: .bold))
                }
            }
        }
        .buttonStyle(SFlatButtonStyle())
    }
}

struct SButtonRow: View {
    let title: String
    var help: String?
    let button: String
    var chevron = false
    var action: (() -> Void)?

    var body: some View {
        SRow(title: title, help: help, height: 40) {
            SSetUp(label: button, name: title, chevron: chevron, action: action)
                .accessibilityLabel(button)
                .accessibilityHint(title)
        }
    }
}

/// A right-aligned action sitting outside any card.
struct SLooseButton: View {
    let title: String
    var action: (() -> Void)?

    var body: some View {
        HStack {
            Spacer()
            SSetUp(label: title, name: title, chevron: false, action: action)
        }
    }
}
