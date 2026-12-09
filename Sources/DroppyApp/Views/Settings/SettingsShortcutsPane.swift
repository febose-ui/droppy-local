import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
    var secondary: Color { scheme == .dark ? SettingsMetrics.secondary : .black.opacity(ShortcutSettingsPalette.lightSecondaryOpacity) }
    var tertiary: Color { scheme == .dark ? SettingsMetrics.tertiary : .black.opacity(ShortcutSettingsPalette.lightTertiaryOpacity) }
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
