import Foundation

/// Keeps one visible way back into the app. The island itself can be hidden or
/// hard to discover, so Dock and menu bar visibility are allowed individually
/// but never both off at once.
enum AppVisibilityGuard {
    /// Droppy is a notch/menu-bar app first: a fresh install stays out of the
    /// Dock, while the menu bar item remains the visible way back in.
    static let dockIconVisibleByDefault = false

    enum Surface {
        case menuBar
        case dock
    }

    static func mayDisable(_ surface: Surface, menuBar: Bool, dock: Bool) -> Bool {
        switch surface {
        case .menuBar: return dock
        case .dock: return menuBar
        }
    }

    /// Repairs externally written contradictory preferences. The menu bar item
    /// is the smallest recovery path and does not re-add the Dock icon.
    static func resolved(menuBar: Bool, dock: Bool) -> (menuBar: Bool, dock: Bool, repaired: Bool) {
        guard !menuBar, !dock else { return (menuBar, dock, false) }
        return (true, false, true)
    }
}
