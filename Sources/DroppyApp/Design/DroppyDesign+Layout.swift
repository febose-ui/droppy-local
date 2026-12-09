import SwiftUI

// MARK: - Radius, spacing and motion tokens

extension DroppyUI {
    // Radii
    static let rWindow: CGFloat = 20
    static let rPanel: CGFloat = 22
    static let rCard: CGFloat = 18
    static let rTile: CGFloat = 14
    static let rSmall: CGFloat = 10

    /// Spacing: one even rhythm, so gaps inside cards and between them stay in step.
    enum Space {
        /// Between an icon and its label, or two lines of one block.
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        /// Between items in a row or rows in a list.
        static let s: CGFloat = 6
        static let sm: CGFloat = 8
        /// Inside a card, and between a card's sections.
        static let m: CGFloat = 10
        static let ml: CGFloat = 12
        /// Between cards and page sections.
        static let l: CGFloat = 14
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    enum Motion {
        static let quick = Animation.snappy(duration: 0.2)
        static let rowReorder = Animation.spring(response: 0.38, dampingFraction: 0.86)
        static let fade = Animation.easeInOut(duration: 0.25)

        static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : animation
        }
    }
}
