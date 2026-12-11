import SwiftUI

/// The shortcuts pane's presentation components: page chrome, hero, recorder
/// guide, section/card/separator primitives, group buttons and rows. Pure
/// views split from the pane; internal so the pane and its tests can use them.
struct ShortcutSettingsPage<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .frame(width: ShortcutPaneLayout.width(for: proxy.size.width), alignment: .leading)
                    .padding(.top, DroppyUI.Space.xl)
                    .padding(.bottom, DroppyUI.Space.xxl)
                    .frame(maxWidth: .infinity)
            }
            .background(palette.page.ignoresSafeArea())
        }
    }
}

struct ShortcutHero: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        VStack(spacing: 0) {
            SettingsTile(route: .shortcuts, size: 64)
            Text(SettingsRoute.shortcuts.localizedTitle)
                .font(DroppyUI.font(24, .bold))
                .padding(.top, 13)
            Text(L10n.s("All of Droppy’s key combinations, together."))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 5)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 32)
    }
}

struct ShortcutRecorderGuide: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "keyboard")
                .font(DroppyUI.font(16, .medium))
                .foregroundStyle(DroppyUI.accent)
                .frame(width: 30, height: 30)
                .background(palette.iconTile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Recording shortcuts"))
                    .font(DroppyUI.emphasisFont(.semibold))
                Text(L10n.s("Click a key tile, then press the new combination. Delete clears it; Escape cancels."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DroppyUI.Space.ml)
        .padding(.vertical, DroppyUI.Space.m)
        .background(palette.card, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                .strokeBorder(palette.cardStroke, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@ %@", L10n.s("Recording shortcuts"), L10n.s("Click a key tile, then press the new combination. Delete clears it; Escape cancels.")))
    }
}

struct ShortcutSection<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var title: String?
    var subtitle: String?
    var trailingSpace: CGFloat = 29
    @ViewBuilder var content: () -> Content

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        VStack(alignment: .leading, spacing: 11) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(DroppyUI.emphasisFont(.bold))
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.emphasisFont())
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, DroppyUI.Space.m)
            }
            content()
        }
        .padding(.bottom, trailingSpace)
    }
}

struct ShortcutCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        VStack(spacing: 0) { content() }
            .background(palette.card, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                    .strokeBorder(palette.cardStroke, lineWidth: 1)
            }
    }
}

struct ShortcutSeparator: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(ShortcutSettingsPalette(scheme: colorScheme).separator)
            .frame(height: 1)
            .padding(.horizontal, DroppyUI.Space.m)
    }
}

struct ShortcutGroupButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let group: ShortcutGroup
    let center: ShortcutCenter
    let action: () -> Void

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        let assigned = ShortcutPanePresentation.assignedCount(in: group, combos: center.combos)
        let total = group.actions.count
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: ShortcutPanePresentation.groupSymbol(group))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(DroppyUI.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(ShortcutPanePresentation.groupTitle(group))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .lineLimit(1)
                    Text(ShortcutPanePresentation.assignedSummary(assigned: assigned, total: total))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(palette.tertiary)
            }
            .padding(.horizontal, DroppyUI.Space.m)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(palette.card, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                .strokeBorder(palette.cardStroke, lineWidth: 1)
        }
        .accessibilityLabel(L10n.f("Edit %@", group.title))
        .accessibilityValue(ShortcutPanePresentation.assignedSummary(assigned: assigned, total: total))
        .accessibilityHint(L10n.s("Opens a focused shortcut editor."))
    }
}

struct ShortcutActionGroupCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let group: ShortcutGroup
    let actions: [ShortcutAction]
    let center: ShortcutCenter
    let launcher: LauncherCenter

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        let assigned = ShortcutPanePresentation.assignedCount(in: group, combos: center.combos)
        ShortcutCard {
            HStack(spacing: 8) {
                Text(ShortcutPanePresentation.groupTitle(group))
                    .font(DroppyUI.emphasisFont(.semibold))
                Spacer(minLength: 8)
                Text(ShortcutPanePresentation.assignedSummary(assigned: assigned, total: group.actions.count))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, DroppyUI.Space.ml)
            .padding(.top, DroppyUI.Space.m)
            .padding(.bottom, 7)
            ShortcutSeparator()
            ForEach(actions) { action in
                if action.id != actions.first?.id { ShortcutSeparator() }
                ShortcutBindingRow(action: action,
                                   presentation: ShortcutBindingPresentation.make(for: action,
                                                                                  combos: center.combos,
                                                                                  refused: center.refused),
                                   center: center,
                                   launcher: launcher)
            }
        }
    }
}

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
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ShortcutField(target: .action(action), center: center, launcher: launcher)
                .fixedSize()
                .layoutPriority(1)
        }
        .padding(.horizontal, DroppyUI.Space.ml)
        .padding(.vertical, 7)
        .frame(minHeight: 46)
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
        .padding(.horizontal, DroppyUI.Space.ml)
        .padding(.vertical, DroppyUI.Space.ml)
        .accessibilityElement(children: .combine)
    }
}

struct ShortcutControlRow<Trailing: View>: View {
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
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(palette.secondary)
                    .frame(width: 15)
            }
            SRowText(title: title, subtitle: subtitle, secondary: palette.secondary,
                     symbolInsideTitle: false, titleLineLimit: 1, subtitleLineLimit: 2, wrapsSubtitle: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .fixedSize()
                .layoutPriority(1)
        }
        .padding(.horizontal, DroppyUI.Space.ml)
        .padding(.vertical, 7)
        .frame(minHeight: subtitle == nil ? 38 : 46)
    }
}

struct ShortcutStatusRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let message: String

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DroppyUI.bodyFont())
                .foregroundStyle(palette.warning)
                .frame(width: 15)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DroppyUI.emphasisFont())
                Text(message)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DroppyUI.Space.ml)
        .padding(.vertical, DroppyUI.Space.sm)
    }
}

struct ShortcutPulseCard: View {
    let center: ShortcutCenter
    let launcher: LauncherCenter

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
                .toggleStyle(DroppySwitchStyle(width: 28, height: 16, accessibilityLabel: L10n.s("Enable Pulse")))
                .accessibilityLabel(L10n.s("Enable Pulse"))
                .help(L10n.s("Turn Pulse on or off."))
            }
            ShortcutSeparator()
            ShortcutControlRow(title: L10n.s("Open Pulse"),
                               subtitle: L10n.s("Global shortcut; needs Pulse enabled."),
                               symbol: "command") {
                ShortcutField(target: .launcher, center: center, launcher: launcher)
            }
            if let advisory = launcher.hotkeyAdvisories.first {
                ShortcutSeparator()
                ShortcutStatusRow(title: L10n.s("Shortcut conflict"), message: advisory.message)
            }
            if let failure = launcher.registrationFailure {
                ShortcutSeparator()
                ShortcutStatusRow(title: L10n.s("Shortcut unavailable"), message: failure)
            }
        }
    }
}

@MainActor
struct ShortcutsPane: View {
    @EnvironmentObject private var model: SettingsModel
    @ObservedObject private var launcher: LauncherCenter
    @ObservedObject private var center: ShortcutCenter
    /// The same key the toolbar menu writes, so the list and the menu agree.
    @AppStorage(ShortcutListFilter.key, store: .droppy) private var filter = "All"

    init(center: ShortcutCenter? = nil, launcher: LauncherCenter? = nil) {
        _center = ObservedObject(wrappedValue: center ?? .shared)
        _launcher = ObservedObject(wrappedValue: launcher ?? .shared)
    }

    var body: some View {
        ShortcutSettingsContent(center: center, launcher: launcher, filter: filter) { group in
            model.shortcutSheet = group
        }
    }
}
