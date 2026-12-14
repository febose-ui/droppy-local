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
    var cardStroke: Color { scheme == .dark ? .white.opacity(DroppyUI.Opacity.a035) : DroppyUI.blackForeground(DroppyUI.Opacity.a08) }
    var separator: Color { scheme == .dark ? SettingsMetrics.separator : DroppyUI.blackForeground(DroppyUI.Opacity.a08) }
    var secondary: Color { scheme == .dark ? SettingsMetrics.secondary : DroppyUI.blackForeground(Self.lightSecondaryOpacity) }
    var tertiary: Color { scheme == .dark ? SettingsMetrics.tertiary : DroppyUI.blackForeground(Self.lightTertiaryOpacity) }
    var success: Color { scheme == .dark ? DroppyUI.mint : DroppyUI.Palette.lightSuccessGreen }
    var warning: Color { scheme == .dark ? DroppyUI.amber : DroppyUI.Palette.lightWarningOrange }
    var iconTile: Color { scheme == .dark ? .white.opacity(DroppyUI.Opacity.a10) : DroppyUI.blackForeground(DroppyUI.Opacity.a06) }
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
