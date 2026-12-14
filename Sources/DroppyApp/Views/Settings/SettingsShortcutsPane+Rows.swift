import SwiftUI

struct ShortcutBindingRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let action: ShortcutAction
    let presentation: ShortcutBindingPresentation
    let center: ShortcutCenter
    let launcher: LauncherCenter

    private func statusColor(_ palette: ShortcutSettingsPalette) -> Color {
        switch presentation.state {
        case .assigned: palette.success
        case .unassigned: palette.tertiary
        case .advisory, .conflict: palette.warning
        }
    }

    /// Restore the advertised default, or clear a combo that has no default.
    /// Nil when the row is already at its advertised state.
    private var resetLabel: String? {
        guard presentation.combo != action.defaultCombo else { return nil }
        if action.defaultCombo != nil { return L10n.s("Reset") }
        return presentation.combo == nil ? nil : L10n.s("Clear")
    }

    private var resetSymbol: String {
        action.defaultCombo == nil ? "xmark" : "arrow.uturn.backward"
    }

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        let status = statusColor(palette)
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(status)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .font(DroppyUI.emphasisFont())
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(presentation.statusText)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(presentation.state == .assigned ? palette.secondary : status)
                    // Refusal copy can be two sentences; the row grows instead
                    // of clipping the reason at the fixed rhythm.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ShortcutResetControl(title: action.title,
                                 label: resetLabel,
                                 symbol: resetSymbol) {
                center.set(action.defaultCombo, for: action)
            }
            ShortcutField(target: .action(action), center: center, launcher: launcher)
                .fixedSize()
                .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(minHeight: 46)
    }
}

/// The reset/clear affordance beside a recorder. The slot is always the same
/// width, even when the row is at its default, so every recorder lines up on
/// the card's trailing edge.
private struct ShortcutResetControl: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let label: String?
    let symbol: String
    let action: () -> Void

    var body: some View {
        ZStack {
            if let label {
                Button(action: action) {
                    Image(systemName: symbol)
                        .font(DroppyUI.systemFont(.s10, weight: .semibold))
                        .foregroundStyle(ShortcutSettingsPalette(scheme: colorScheme).secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.f("%@ · %@", label, title))
                .help(label)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(label == nil)
    }
}

struct ShortcutEmptyRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let subtitle: String

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DroppyUI.emphasisFont())
            Text(subtitle)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(palette.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct ShortcutControlRow<Trailing: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    var subtitle: String?
    var symbol: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        HStack(alignment: .center, spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(DroppyUI.systemFont(.s12))
                    .foregroundStyle(palette.secondary)
                    .frame(width: 15)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DroppyUI.emphasisFont())
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let subtitle {
                    Text(subtitle)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .fixedSize()
                .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(minHeight: subtitle == nil ? 38 : 46)
    }
}

private struct ShortcutStatusRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let message: String

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DroppyUI.systemFont(.s11))
                .foregroundStyle(palette.warning)
                .frame(width: 15)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DroppyUI.emphasisFont())
                Text(message)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

struct ShortcutPulseCard: View {
    let center: ShortcutCenter
    let launcher: LauncherCenter

    /// Pulse's key is stored even while the feature is off, but it is only
    /// registered when Pulse is on. Recording while off would look like it did
    /// something, so the recorder is disabled until the switch above is on.
    private var statusSubtitle: String {
        launcher.isEnabled ? L10n.s("Global shortcut; needs Pulse enabled.") : L10n.s("Pulse is off")
    }

    private var resetLabel: String? {
        launcher.hotkey == LauncherCenter.defaultHotkey ? nil : L10n.s("Reset")
    }

    var body: some View {
        ShortcutCard {
            ShortcutControlRow(title: L10n.s("Enable Pulse"),
                               subtitle: L10n.s("Stays off until you turn it on."),
                               symbol: "bolt.horizontal.circle") {
                Toggle("", isOn: Binding(
                    get: { launcher.isEnabled },
                    set: { launcher.setEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(L10n.s("Enable Pulse"))
                .help(L10n.s("Turn Pulse on or off."))
            }
            ShortcutSeparator()
            ShortcutControlRow(title: L10n.s("Open Pulse"),
                               subtitle: statusSubtitle,
                               symbol: "command") {
                HStack(spacing: 6) {
                    ShortcutResetControl(title: L10n.s("Open Pulse"),
                                         label: resetLabel,
                                         symbol: "arrow.uturn.backward") {
                        launcher.setHotkey(LauncherCenter.defaultHotkey)
                    }
                    ShortcutField(target: .launcher, center: center, launcher: launcher)
                }
                .disabled(!launcher.isEnabled)
            }
            // A refusal already names the rival, so showing the advisory too
            // would repeat the same explanation.
            if let failure = launcher.registrationFailure, launcher.isEnabled {
                ShortcutSeparator()
                ShortcutStatusRow(title: L10n.s("Shortcut unavailable"), message: failure)
            } else if let advisory = launcher.hotkeyAdvisories.first, launcher.isEnabled {
                ShortcutSeparator()
                ShortcutStatusRow(title: L10n.s("Shortcut conflict"), message: advisory.message)
            }
        }
    }
}

