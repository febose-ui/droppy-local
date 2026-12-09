import SwiftUI

/// Order and direction for the compact three-page horizontal swipe journey.
enum IslandSwipeOrder {
    static let tabs: [NotchHUDView.Tab] = [.shelf, .files, .clipboard]

    enum Direction { case forward, backward }

    static func target(from current: NotchHUDView.Tab, horizontalTranslation: CGFloat, threshold: CGFloat = 48) -> (tab: NotchHUDView.Tab, direction: Direction)? {
        guard abs(horizontalTranslation) >= threshold, let index = tabs.firstIndex(of: current) else { return nil }
        if horizontalTranslation < 0, index + 1 < tabs.count { return (tabs[index + 1], .forward) }
        if horizontalTranslation > 0, index > 0 { return (tabs[index - 1], .backward) }
        return nil
    }

    static func insertionEdge(_ direction: Direction) -> Edge {
        direction == .forward ? .trailing : .leading
    }

    static func removalEdge(_ direction: Direction) -> Edge {
        direction == .forward ? .leading : .trailing
    }
}
