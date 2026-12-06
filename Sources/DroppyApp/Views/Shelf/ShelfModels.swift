import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// The shelf's own pages. Only Music remains: the Tray and Widgets pages were
/// removed in NotchAgent Pass 1 (dropped files go to Clips), and Home (the day
/// strip and overview) was folded away in pass 23 so Music is the one page.
enum ShelfPage: String, CaseIterable, Identifiable {
    case nowPlaying

    var id: String { rawValue }
    var symbol: String { "music.note" }
    var title: String { L10n.s("Now Playing") }
    /// The pager's name for this page.
    var caption: String { L10n.s("Music") }

    /// The page's width, and the height its player needs. The shape itself is
    /// always `ShelfMetrics.pageHeight`, the same as every page.
    var size: CGSize { CGSize(width: 432, height: 262) }
}

enum ShelfMetrics {
    static let windowWidth: CGFloat = 460
    static let pagerGap: CGFloat = 13
    static let pagerHeight: CGFloat = 40
    /// The window with a page open under a typical notch (inset 32). Only a
    /// starting guess; the measured height takes over once a page is drawn.
    static let windowHeight: CGFloat = schoolHeight(topInset: 32) + pagerGap + pagerHeight + 4
    static let cornerRadius: CGFloat = 36
    /// School pages share the shelf's shape, just taller.
    /// Music: where its content starts.
    static let musicTop: CGFloat = 40
    static let schoolWidth: CGFloat = 432
    static let schoolInset: CGFloat = 22
    static func schoolHeight(topInset: CGFloat) -> CGFloat {
        topInset + 8 + IslandPageMetrics.totalHeight + 22
    }
    /// Every page, Music included, is this tall, so switching tabs never
    /// resizes the panel. Content that needs more room scrolls inside.
    static func pageHeight(topInset: CGFloat) -> CGFloat { schoolHeight(topInset: topInset) }
}

/// One entry in the island's only page control.
struct IslandNavItem: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let caption: String
    var badge = false
    /// The page's colour, used for the active tab's glow.
    var tint: Color = DroppyUI.accent
    let action: () -> Void
}
