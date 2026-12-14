import SwiftUI

// Orthogonal relay addition re-applied over main's design system:
// Dynamic Type scaling state and font convenience wrappers. These are
// purely additive to DroppyUI — main's DroppyDesign.swift carries the
// TextSize table and snapped font lookup; nothing here redeclares them.
extension DroppyUI {
    /// Dynamic Type response, as a multiplier on the point size. The island
    /// is fixed-geometry, so the response is gentler than iOS body scaling —
    /// roughly 60% of the platform delta, so accessibility sizes remain
    /// readable inside rows that cannot grow. Production macOS reads `.large`
    /// (1.0) unless the embedding context overrides it; the snapshot matrix
    /// injects accessibility3 to exercise the path. Set from the island and
    /// Settings roots via `DroppyUI.updateTypeScale(_:)`.
    nonisolated(unsafe) static var typeScale: CGFloat = 1.0

    static func typeScale(for category: DynamicTypeSize?) -> CGFloat {
        switch category {
        case nil, .large: 1.0
        case .xLarge: 1.07
        case .xxLarge: 1.14
        case .xxxLarge: 1.21
        case .accessibility1: 1.30
        case .accessibility2: 1.38
        case .accessibility3: 1.47
        case .accessibility4: 1.55
        case .accessibility5: 1.64
        default: 1.0
        }
    }

    @MainActor
    static func updateTypeScale(_ category: DynamicTypeSize) {
        typeScale = typeScale(for: category)
    }

    /// True from the first larger Dynamic Type step on (xLarge and up): the
    /// point where a secondary line may take a second row and a secondary hint
    /// makes room for the primary value.
    static func isLargeType(scale: CGFloat = typeScale) -> Bool {
        scale >= 1.2
    }

    /// Floating windows that grow with Dynamic Type cap at 1.5x the reference
    /// size, so an accessibility size can never make them take over the screen.
    static func windowScale(_ scale: CGFloat = typeScale) -> CGFloat {
        min(max(scale, 1), 1.5)
    }

    static func snappedTextSize(_ size: CGFloat) -> CGFloat {
        switch size {
        case ..<9: TextSize.caption
        case ..<10.75: size <= 9.5 ? TextSize.caption : TextSize.body
        case ..<12: TextSize.body
        case ..<13.5: TextSize.emphasis
        default: max(size, TextSize.title)
        }
    }

    static func scaled(_ size: CGFloat) -> CGFloat {
        size * typeScale
    }

    /// Monospaced values still follow the same size floor and scale; only the
    /// design differs, because Inter has no monospaced interface cut.

    enum SystemFontSize: CGFloat {
        case s8 = 8
        case s8_5 = 8.5
        case s9 = 9
        case s10 = 10
        case s10_5 = 10.5
        case s11 = 11
        case s12 = 12
        case s13 = 13
        case s15 = 15
        case s16 = 16
        case s18 = 18
        case s20 = 20
        case s22 = 22
    }

    static func systemFont(_ token: SystemFontSize, weight: Font.Weight = .regular) -> Font {
        systemScaled(token.rawValue, weight: weight)
    }

    static func systemScaled(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size * typeScale, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: snappedTextSize(size) * typeScale, weight: weight, design: .monospaced)
    }

    static func captionFont(_ weight: Font.Weight = .regular) -> Font {
        font(TextSize.caption, weight)
    }

    static func bodyFont(_ weight: Font.Weight = .regular) -> Font {
        font(TextSize.body, weight)
    }

    static func emphasisFont(_ weight: Font.Weight = .regular) -> Font {
        font(TextSize.emphasis, weight)
    }

    static func titleFont(_ weight: Font.Weight = .semibold) -> Font {
        font(TextSize.title, weight)
    }
}
