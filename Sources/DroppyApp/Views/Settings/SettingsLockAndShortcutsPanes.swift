import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lock screen

struct LockScreenPane: View {
    @ObservedObject private var awake = AwakeService.shared

    var body: some View {
        SPinnedPage(caption: L10n.s("Now Playing")) {
            DroppyUI.Palette.lockScreenBlue
                // Follow a narrower detail column instead of clipping the
                // banner at a hard 704pt.
                .frame(maxWidth: SettingsMetrics.contentWidth)
                .frame(height: 190)
                .overlay {
                    MockPlayer(scale: 0.8)
                        .padding(14)
                        .frame(width: 287, height: 136)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } content: {
            SSection(title: L10n.s("Available now"), subtitle: L10n.s("These controls work in this build."), trailingSpace: 12) {
                SCard {
                    SRow(title: L10n.s("Lock-style Now Playing"),
                         subtitle: L10n.s("macOS does not expose the secure lock screen to public APIs. Droppy opens a full-screen Now Playing surface instead.")) {
                        SSetUp(label: L10n.s("Open Now Playing lock view"), chevron: false) {
                            NowPlayingLockWindowController.shared.show()
                        }
                    }
                    SRow(title: L10n.s("Lid-closed awake"),
                         subtitle: L10n.s("Auto-off below 25% battery when not charging. Thermal behaviour needs physical owner validation.")) {
                        SSwitch(isOn: Binding(
                            get: { awake.isLidClosedActive },
                            set: { awake.setLidClosedActive($0) }
                        ))
                        .accessibilityLabel(L10n.s("Lid-closed awake"))
                    }
                }
            }
            SComingLaterNotice(notice: ComingLater.lockScreen)
                .padding(.bottom, 18)
            SSection(title: L10n.s("Design preview — coming later"), subtitle: L10n.s("Everything below is disabled because this build does not draw on the secure lock screen."), trailingSpace: 11) { EmptyView() }
            Group {
                VStack(spacing: 10) {
                    SCard {
                        SToggleRow(L10n.s("High Alert"), key: "lock.highAlert", on: true)
                        SToggleRow(L10n.s("Fullscreen animated artwork"), key: "lock.artwork", on: true)
                    }
                    SCard {
                        // A disabled row still has to be seen; the old link
                        // drew nothing because it had no destination.
                        SRow(title: L10n.s("Now Playing"), subtitle: L10n.s("The media card on the lock screen and its position.")) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(SettingsMetrics.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .padding(.bottom, 29)
                SSection(title: L10n.s("Edge sliders")) {
                    SCard {
                        SToggleRow(L10n.s("Volume slider"), key: "lock.volume", on: true, help: L10n.s("Slide along the edge to change volume."), symbol: "speaker.wave.2.fill")
                        SToggleRow(L10n.s("Brightness slider"), key: "lock.brightness", on: true, help: L10n.s("Slide along the edge to change brightness."), symbol: "sun.max.fill")
                    }
                }
                SSection(title: L10n.s("Behavior")) {
                    SCard {
                        SToggleRow(L10n.s("Keep visible during screensaver"), key: "lock.screensaver", help: L10n.s("Stay on screen while the screensaver runs."))
                        SSliderRow(L10n.s("Keep screen awake"), key: "lock.awake", range: 0...60, initial: 0, snap: 5) { value in
                            value == 0 ? L10n.s("Off") : "\(Int(value))m"
                        }
                    }
                }
                SSection(title: L10n.s("Widget backgrounds")) {
                    SCard {
                        SToggleRow(L10n.s("Darker timer background"), key: "lock.darkTimer", symbol: "circle.lefthalf.filled")
                        SToggleRow(L10n.s("Darker high alert background"), key: "lock.darkAlert", symbol: "circle.lefthalf.filled")
                    }
                }
                SSection(title: L10n.s("Small widgets"), trailingSpace: 0) {
                    SCard { SToggleRow(L10n.s("Status widgets row"), key: "lock.statusRow", help: L10n.s("Battery and connection icons in one row."), symbol: "square.grid.2x2.fill") }
                }
            }
            // No reader exists for any lock.* key; the rows are kept for later
            // but must not offer a switch that pretends to do something. The
            // section subtitle says why, so the labels stay readable instead of
            // fading the whole preview to grey.
            .disabled(true)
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

    var page: Color { scheme == .dark ? SettingsMetrics.background : DroppyUI.Palette.settingsLightPage }
    var card: Color { scheme == .dark ? SettingsMetrics.card : Color.white }
    var cardStroke: Color { scheme == .dark ? .white.opacity(0.035) : .black.opacity(0.08) }
    var separator: Color { scheme == .dark ? SettingsMetrics.separator : .black.opacity(0.08) }
    var secondary: Color { scheme == .dark ? SettingsMetrics.secondary : .black.opacity(Self.lightSecondaryOpacity) }
    var tertiary: Color { scheme == .dark ? SettingsMetrics.tertiary : .black.opacity(Self.lightTertiaryOpacity) }
    var success: Color { scheme == .dark ? DroppyUI.mint : DroppyUI.Palette.lightSuccessGreen }
    var warning: Color { scheme == .dark ? DroppyUI.amber : DroppyUI.Palette.lightWarningOrange }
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
                .font(.system(size: 16, weight: .medium))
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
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
                    .font(.system(size: 13, weight: .semibold))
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
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.tertiary)
            }
            .padding(.horizontal, 10)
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
                        .font(.system(size: 10, weight: .semibold))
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
                    .font(.system(size: 12))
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
                .font(.system(size: 11))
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

private struct ShortcutPulseCard: View {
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
