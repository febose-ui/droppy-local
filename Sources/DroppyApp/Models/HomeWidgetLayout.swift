import Foundation
import SwiftUI

/// A tile on the Home overview. Raw values are stable so a saved layout keeps
/// loading if a label or symbol is reworded. The six cases are the six tiles
/// Home has always shown; the layout lets the owner move and favourite them.
enum HomeWidget: String, CaseIterable, Identifiable, Codable {
    case schedule
    case homework
    case agents
    case notes
    case clips
    case mac

    var id: String { rawValue }

    var label: String {
        switch self {
        case .schedule: "Schedule"
        case .homework: "Homework"
        case .agents: "Agents"
        case .notes: "Notes"
        case .clips: "Clips"
        case .mac: "Mac"
        }
    }

    var symbol: String {
        switch self {
        case .schedule: "calendar"
        case .homework: "checklist"
        case .agents: "sparkles"
        case .notes: "note.text"
        case .clips: "doc.on.clipboard"
        case .mac: "cpu"
        }
    }

    /// Kept as a string so the model stays plain data; the view turns it into
    /// a `Color`. These are our own muted tokens, not a vendor's palette.
    var tintHex: String {
        switch self {
        case .schedule: "#6E7BF2"
        case .homework: "#FF9F0A"
        case .agents: "#A78BFA"
        case .notes: "#34D399"
        case .clips: "#64D2FF"
        case .mac: "#8E8E93"
        }
    }

    var tint: Color { Color(hex: tintHex) }
}

/// Which widgets live on which page, and which ones are starred for the
/// favourites strip. All edits go through the pure helpers below so a layout
/// can never hold a duplicate, an overfull page or a dangling favourite.
struct HomeWidgetLayout: Codable, Equatable {
    /// Two rows of two tiles: the page fits the island's fixed height.
    static let maximumWidgetsPerPage = 4

    var pages: [[HomeWidget]]
    var favorites: [HomeWidget]

    /// The six tiles in their original order, split the way the old 2x3 grid
    /// read: four on the first page, two on the second.
    static let `default` = HomeWidgetLayout(
        pages: [[.schedule, .homework, .agents, .notes], [.clips, .mac]],
        favorites: []
    )

    /// Every placed widget, page by page.
    var placed: [HomeWidget] { pages.flatMap { $0 } }

    /// True when the layout can be rendered: at least one page, no repeated
    /// widget, no page over the cap, and favourites only naming placed tiles.
    var isValid: Bool {
        guard !pages.isEmpty else { return false }
        let all = placed
        guard Set(all).count == all.count else { return false }
        guard pages.allSatisfy({ $0.count <= Self.maximumWidgetsPerPage }) else { return false }
        guard Set(favorites).count == favorites.count else { return false }
        return favorites.allSatisfy { all.contains($0) }
    }

    /// Where a widget sits, for drag reordering.
    func position(of widget: HomeWidget) -> (page: Int, index: Int)? {
        for (page, widgets) in pages.enumerated() {
            if let index = widgets.firstIndex(of: widget) { return (page, index) }
        }
        return nil
    }

    /// A widget can be added once it is off every page. A full page is not a
    /// reason to refuse: `adding(_:toPage:)` starts a new one when needed.
    func canAdd(_ widget: HomeWidget) -> Bool { !placed.contains(widget) }

    /// Add a widget to `page`, or to a new trailing page when `page` is full.
    /// Returns nil if the widget is already placed or the page is out of range.
    func adding(_ widget: HomeWidget, toPage page: Int) -> HomeWidgetLayout? {
        guard canAdd(widget), page >= 0, page < pages.count else { return nil }
        var copy = self
        if copy.pages[page].count < Self.maximumWidgetsPerPage {
            copy.pages[page].append(widget)
        } else {
            copy.pages.append([widget])
        }
        return copy
    }

    /// Drop pages emptied by a removal or a move; keep at least one so the
    /// layout still renders (and stays `isValid`) when every widget is gone.
    var compacted: HomeWidgetLayout {
        var copy = self
        copy.pages = copy.pages.filter { !$0.isEmpty }
        if copy.pages.isEmpty { copy.pages = [[]] }
        return copy
    }

    /// Take a widget off every page and out of favourites. Pages emptied by
    /// the removal are dropped — a dead blank page would keep its dot in the
    /// page control. Returns nil when the widget was not there, so callers can
    /// skip a pointless save.
    func removing(_ widget: HomeWidget) -> HomeWidgetLayout? {
        var copy = self
        var found = false
        copy.pages = copy.pages.map { page in
            let kept = page.filter { $0 != widget }
            if kept.count != page.count { found = true }
            return kept
        }
        if copy.favorites.contains(widget) {
            copy.favorites.removeAll { $0 == widget }
            found = true
        }
        return found ? copy.compacted : nil
    }

    /// Move a tile. `toIndex` is the destination index in the *destination*
    /// page (the source is removed first), and may equal that page's count to
    /// append. Cross-page moves refuse a page that is already at the cap.
    func moving(fromPage: Int, fromIndex: Int, toPage: Int, toIndex: Int) -> HomeWidgetLayout? {
        guard fromPage >= 0, fromPage < pages.count,
              fromIndex >= 0, fromIndex < pages[fromPage].count,
              toPage >= 0, toPage < pages.count else { return nil }
        var copy = self
        let widget = copy.pages[fromPage].remove(at: fromIndex)
        // Same-page moves have already freed a slot; other pages must have room.
        guard copy.pages[toPage].count < Self.maximumWidgetsPerPage else { return nil }
        let destination = max(0, min(toIndex, copy.pages[toPage].count))
        copy.pages[toPage].insert(widget, at: destination)
        return copy.compacted
    }

    /// Star or unstar a placed widget. An unplaced widget cannot be a favourite.
    func togglingFavorite(_ widget: HomeWidget) -> HomeWidgetLayout? {
        guard placed.contains(widget) else { return nil }
        var copy = self
        if let index = copy.favorites.firstIndex(of: widget) {
            copy.favorites.remove(at: index)
        } else {
            copy.favorites.append(widget)
        }
        return copy
    }
}
