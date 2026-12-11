import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SSwitch: View {
    @Binding var isOn: Bool
    /// The row's title. A labels-hidden switch has no AX title of its own, so
    /// every use must pass one.
    var label: String = ""

    var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .toggleStyle(DroppySwitchStyle(width: 28, height: 16, accessibilityLabel: label))
            .accessibilityLabel(label)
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
        SRow(title: title, subtitle: subtitle, help: help, symbol: symbol, tile: tile) { SSwitch(isOn: $isOn, label: title) }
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
        DroppyCheckboxRepresentable(isOn: $isOn, title: title)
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
                        Image(systemName: symbol).font(DroppyUI.bodyFont())
                    }
                    Text(L10n.s(selection)).font(DroppyUI.emphasisFont())
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(DroppyUI.whiteForeground(0.85))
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
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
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
                if chevron {
                    Image(systemName: "chevron.right").font(DroppyUI.captionFont(.bold))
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

/// "Add app…" with the chosen apps listed above it. Empty, it is only the
/// button, as in the recording.
