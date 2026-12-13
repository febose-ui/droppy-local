import SwiftUI

struct ShortcutSettingsContent: View {
    @ObservedObject private var center: ShortcutCenter
    @ObservedObject private var launcher: LauncherCenter
    let filter: String
    let openGroup: (ShortcutGroup) -> Void

    init(center: ShortcutCenter,
         launcher: LauncherCenter,
         filter: String,
         openGroup: @escaping (ShortcutGroup) -> Void) {
        _center = ObservedObject(wrappedValue: center)
        _launcher = ObservedObject(wrappedValue: launcher)
        self.filter = filter
        self.openGroup = openGroup
    }

    private var filteredActions: [ShortcutAction] {
        ShortcutAction.allCases.filter {
            ShortcutListFilter.matches(filter, assigned: center.combos[$0] != nil)
        }
    }

    private func actions(in group: ShortcutGroup) -> [ShortcutAction] {
        group.actions.filter { filteredActions.contains($0) }
    }

    var body: some View {
        ShortcutSettingsPage {
            ShortcutHero()
            ShortcutRecorderGuide()
                .padding(.bottom, 20)
            ShortcutSection(title: L10n.s("Shortcut groups"),
                            subtitle: L10n.s("Open a focused group, or edit a binding directly below."),
                            trailingSpace: 24) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 8)], spacing: 8) {
                    ForEach(ShortcutPanePresentation.orderedGroups) { group in
                        ShortcutGroupButton(group: group, center: center, action: { openGroup(group) })
                    }
                }
            }
            ShortcutSection(title: L10n.s("All shortcuts"),
                            subtitle: L10n.s("Use the toolbar filter to show every shortcut, only assigned ones, or only gaps."),
                            trailingSpace: 24) {
                allShortcuts
            }
            ShortcutSection(title: L10n.s("Pulse launcher"),
                            subtitle: L10n.s("A keyboard-first search across apps, files and settings."),
                            trailingSpace: 0) {
                ShortcutPulseCard(center: center, launcher: launcher)
            }
        }
    }

    @ViewBuilder
    private var allShortcuts: some View {
        if filteredActions.isEmpty {
            ShortcutCard {
                ShortcutEmptyRow(title: L10n.s("Nothing here"),
                                 subtitle: L10n.s("No shortcut matches this filter."))
            }
        } else {
            VStack(spacing: 10) {
                ForEach(ShortcutPanePresentation.orderedGroups) { group in
                    let actions = actions(in: group)
                    if !actions.isEmpty {
                        ShortcutActionGroupCard(group: group, actions: actions, center: center, launcher: launcher)
                    }
                }
            }
        }
    }
}

private struct ShortcutSettingsPage<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .frame(width: ShortcutPaneLayout.width(for: proxy.size.width), alignment: .leading)
                    .padding(.top, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
            }
            .background(palette.page.ignoresSafeArea())
        }
    }
}

private struct ShortcutHero: View {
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

private struct ShortcutRecorderGuide: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "keyboard")
                .font(DroppyUI.systemFont(.s16, weight: .medium))
                .foregroundStyle(DroppyUI.accent)
                .frame(width: 30, height: 30)
                .background(palette.iconTile, in: RoundedRectangle(cornerRadius: SettingsMetrics.iconTileRadius, style: .continuous))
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.card, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                .strokeBorder(palette.cardStroke, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@ %@", L10n.s("Recording shortcuts"), L10n.s("Click a key tile, then press the new combination. Delete clears it; Escape cancels.")))
    }
}

private struct ShortcutSection<Content: View>: View {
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
                    Text(title)
                        .font(DroppyUI.emphasisFont(.bold))
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.emphasisFont())
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 10)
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
            .padding(.horizontal, 10)
    }
}

private struct ShortcutGroupButton: View {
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
                    .font(DroppyUI.systemFont(.s13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(DroppyUI.accent, in: RoundedRectangle(cornerRadius: SettingsMetrics.iconTileRadius, style: .continuous))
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
                    .font(DroppyUI.systemFont(.s10, weight: .semibold))
                    .foregroundStyle(palette.tertiary)
            }
            .padding(.horizontal, 10)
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

private struct ShortcutActionGroupCard: View {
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
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(ShortcutPanePresentation.assignedSummary(assigned: assigned, total: group.actions.count))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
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

