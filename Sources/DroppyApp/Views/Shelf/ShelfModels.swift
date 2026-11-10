import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

enum ShelfPage: String, CaseIterable, Identifiable {
    case nowPlaying, tray, widgets

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .nowPlaying: "house.fill"
        case .tray: "tray.fill"
        case .widgets: "square.grid.2x2.fill"
        }
    }

    var title: String {
        switch self {
        case .nowPlaying: "Home"
        case .tray: "File Tray"
        case .widgets: "Widgets"
        }
    }

    /// The pager's name for this page.
    var caption: String {
        switch self {
        case .nowPlaying: "Home"
        case .tray: "Tray"
        case .widgets: "Widgets"
        }
    }

    /// Black shape size. Tray is measured from the owner's recording; Home and
    /// Widgets are wider and taller to carry the school pages too.
    var size: CGSize {
        switch self {
        // Home adds Droppy's controls row under the scrubber.
        case .nowPlaying: CGSize(width: 432, height: 262)
        case .widgets: CGSize(width: 432, height: 226)
        case .tray: CGSize(width: 389, height: 153.5)
        }
    }
}

enum ShelfMetrics {
    static let windowWidth: CGFloat = 460
    static let pagerGap: CGFloat = 13
    static let pagerHeight: CGFloat = 40
    /// The Tray's, the page the notch opens on.
    static let windowHeight: CGFloat = ShelfPage.tray.size.height + pagerGap + pagerHeight + 4
    static let cornerRadius: CGFloat = 36
    /// School pages share the shelf's shape, just taller.
    /// Home: where its content starts, and where its controls row ends.
    static let homeTop: CGFloat = 40
    static let homeControlsBottom: CGFloat = homeTop + 48 + 10 + 14 + 6 + 32
    static let schoolWidth: CGFloat = 432
    static let schoolInset: CGFloat = 22
    static func schoolHeight(topInset: CGFloat) -> CGFloat {
        topInset + 8 + IslandPageMetrics.totalHeight + 22
    }
}

/// One entry in the island's only page control.
struct IslandNavItem: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let caption: String
    var badge = false
    let action: () -> Void
}
