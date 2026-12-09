import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lock screen

struct LockScreenPane: View {
    var body: some View {
        SPinnedPage(caption: L10n.s("Now Playing")) {
            Color(hex: "#1414E8")
                .frame(width: SettingsMetrics.contentWidth, height: 190)
                .overlay {
                    MockPlayer(scale: 0.8)
                        .padding(DroppyUI.Space.l)
                        .frame(width: 287, height: 136)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1) }
                }
                .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        } content: {
            SSection(title: L10n.s("Available now"), subtitle: L10n.s("These controls work in this build."), trailingSpace: 12) {
                SCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.s("Lock-style Now Playing"))
                            .font(DroppyUI.emphasisFont(.semibold))
                        Text(L10n.s("macOS does not expose the secure lock screen to public APIs. Droppy opens a full-screen Now Playing surface instead."))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                        HStack {
                            Button(L10n.s("Open Now Playing lock view")) { NowPlayingLockWindowController.shared.show() }
                            Spacer()
                            Toggle(L10n.s("Lid-closed awake"), isOn: Binding(
                                get: { AwakeService.shared.isLidClosedActive },
                                set: { AwakeService.shared.setLidClosedActive($0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                        Text(L10n.s("Auto-off below 25% battery when not charging. Thermal behaviour needs physical owner validation."))
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    .padding(.horizontal, DroppyUI.Space.l)
                    .padding(.vertical, DroppyUI.Space.ml)
                }
            }
            SComingLaterNotice(notice: ComingLater.lockScreen)
                .padding(.bottom, 18)
            SSection(title: L10n.s("Design preview — coming later"), subtitle: L10n.s("Ideas being explored, not settings in this build."), trailingSpace: 11) {
                SCard {
                    SRow(title: L10n.s("High Alert and animated artwork"), subtitle: L10n.s("A fuller media card with a stronger alert state.")) { EmptyView() }
                    SRow(title: L10n.s("Edge sliders"), subtitle: L10n.s("Volume and brightness along the screen edge.")) { EmptyView() }
                    SRow(title: L10n.s("Small widgets"), subtitle: L10n.s("Timer, battery and connection status in the lock-style surface.")) { EmptyView() }
                }
            }
        }
    }
}

// MARK: - Shortcuts

/// The toolbar's All / Assigned / Unassigned choice, kept under
/// `settings.shortcuts.filter`. A shortcut counts as assigned once it has a
/// recorded key combo — its own default or one the owner set. Pure so the
/// filter rule is testable without a view.
enum ShortcutListFilter {
    static let key = "settings.shortcuts.filter"

    static func matches(_ filter: String, assigned: Bool) -> Bool {
        switch filter {
        case "Assigned": assigned
        case "Unassigned": !assigned
        default: true
        }
    }
}

struct ShortcutBindingPresentation: Equatable {
    enum State: Equatable {
        case assigned, unassigned, advisory, conflict
    }

    let state: State
    let combo: KeyCombo?
    let statusText: String

    var isAssigned: Bool { combo != nil }

    static func make(for action: ShortcutAction,
                     combos: [ShortcutAction: KeyCombo],
                     refused: Set<ShortcutAction>) -> ShortcutBindingPresentation {
        let combo = combos[action]
        if let combo, refused.contains(action) {
            return ShortcutBindingPresentation(state: .conflict, combo: combo,
                                               statusText: HotKeyAdvisor.refusalNote(for: combo))
        }
        if let combo, let advisory = HotKeyAdvisor.advisories(for: combo).first {
            return ShortcutBindingPresentation(state: .advisory, combo: combo,
                                               statusText: advisory.message)
        }
        if combo != nil {
            return ShortcutBindingPresentation(state: .assigned, combo: combo,
                                               statusText: L10n.s("Shortcut assigned"))
        }
        return ShortcutBindingPresentation(state: .unassigned, combo: nil,
                                           statusText: L10n.s("No shortcut assigned"))
    }
}

enum ShortcutPanePresentation {
    static let orderedGroups: [ShortcutGroup] = [.shelf, .basket, .multiBasket, .clipboard]

    static func groupTitle(_ group: ShortcutGroup) -> String {
        switch group {
        case .shelf: L10n.s("Shelf")
        case .basket: L10n.s("Basket")
        case .multiBasket: L10n.s("Multi-Basket")
        case .clipboard: L10n.s("Clipboard")
        }
    }

    static func groupSymbol(_ group: ShortcutGroup) -> String {
        switch group {
        case .shelf: "rectangle.topthird.inset.filled"
        case .basket: "basket.fill"
        case .multiBasket: "square.grid.2x2.fill"
        case .clipboard: "doc.on.clipboard.fill"
        }
    }

    static func assignedCount(in group: ShortcutGroup, combos: [ShortcutAction: KeyCombo]) -> Int {
        group.actions.count { combos[$0] != nil }
    }

    static func assignedSummary(assigned: Int, total: Int) -> String {
        L10n.f("%d of %d assigned", assigned, total)
    }
}

enum ShortcutPaneLayout {
    static func width(for available: CGFloat) -> CGFloat {
        guard available < SettingsMetrics.contentWidth else { return SettingsMetrics.contentWidth }
        return min(available, max(240, available - 16))
    }
}

struct ShortcutSettingsPalette {
    static let lightSecondaryOpacity: Double = 0.56
    static let lightTertiaryOpacity: Double = 0.56
    let scheme: ColorScheme

    var page: Color { scheme == .dark ? SettingsMetrics.background : Color(hex: "#F2F2F5") }
    var card: Color { scheme == .dark ? SettingsMetrics.card : Color.white }
    var cardStroke: Color { scheme == .dark ? .white.opacity(0.035) : .black.opacity(0.08) }
    var separator: Color { scheme == .dark ? SettingsMetrics.separator : .black.opacity(0.08) }
    var secondary: Color { scheme == .dark ? SettingsMetrics.secondary : .black.opacity(ShortcutSettingsPalette.lightSecondaryOpacity) }
    var tertiary: Color { scheme == .dark ? SettingsMetrics.tertiary : .black.opacity(ShortcutSettingsPalette.lightTertiaryOpacity) }
    var success: Color { scheme == .dark ? DroppyUI.mint : Color(hex: "#1F8A3A") }
    var warning: Color { scheme == .dark ? DroppyUI.amber : Color(hex: "#9A4E00") }
    var iconTile: Color { scheme == .dark ? .white.opacity(0.1) : .black.opacity(0.06) }
}

@MainActor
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
                .padding(.bottom, DroppyUI.Space.xl)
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
                    .padding(.top, DroppyUI.Space.xl)
                    .padding(.bottom, DroppyUI.Space.xxl)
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
        .background(palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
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

private struct ShortcutCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        let palette = ShortcutSettingsPalette(scheme: colorScheme)
        VStack(spacing: 0) { content() }
            .background(palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.cardStroke, lineWidth: 1)
            }
    }
}

private struct ShortcutSeparator: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(ShortcutSettingsPalette(scheme: colorScheme).separator)
            .frame(height: 1)
            .padding(.horizontal, DroppyUI.Space.m)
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
        .background(palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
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

private struct ShortcutBindingRow: View {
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

private struct ShortcutEmptyRow: View {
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
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(palette.secondary)
                    .frame(width: 15)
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
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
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

private struct ShortcutStatusRow: View {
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

private struct ShortcutPulseCard: View {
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
                .toggleStyle(.switch)
                .controlSize(.mini)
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
