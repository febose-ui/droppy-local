import Foundation

// MARK: - Layout, pages and tiles

/// Height budget for the tile area. The popup used to reserve the maximum
/// 196 points even for a one-row page, leaving a large black hole before the
/// stats strip. These pure rules let the board hug small pages while keeping
/// the same maximum and scroll behavior for full pages.
enum CommandCenterMetrics {
    /// The board's own layout/page morph. Menu resizing waits for this only
    /// when shrinking; growing can reserve the final transparent window at once.
    static let layoutAnimationDuration: TimeInterval = 0.16
    static var maximumTileAreaHeight: CGFloat { maximumTileAreaHeight(scale: DroppyUI.typeScale, page: .playback) }

    /// The user's grid choice stays selected. At accessibility sizes a
    /// second column would leave less than a word beside the tile controls.
    static func gridColumns(scale: CGFloat) -> Int {
        DroppyUI.isLargeType(scale: scale) ? 1 : CommandCenterLayout.grid.columns
    }

    /// System and Tools tiles carry a two-line status, a detail and a control;
    /// their pages need more tile height than Playback's single-value cards.
    /// The list layout's rows are full-width and shorter, so its cap is a
    /// three-row height on every page.
    static func maximumTileAreaHeight(scale: CGFloat = DroppyUI.typeScale,
                                      page: CommandCenterPage = .playback,
                                      layout: CommandCenterLayout = .grid) -> CGFloat {
        if layout == .list { return 316 * scale }
        return (page == .playback ? 196 : 220) * scale
    }
    static var rowPitch: CGFloat { rowPitch(scale: DroppyUI.typeScale) }

    /// The tile width stays fixed while the text scales, so a large-type tile
    /// wraps onto more lines than a linear scale accounts for. Rows grow by an
    /// extra factor from 1.2× on; below that the reference pitch is exact.
    static func rowPitch(scale: CGFloat, page: CommandCenterPage = .playback,
                         layout: CommandCenterLayout = .grid) -> CGFloat {
        let base: CGFloat
        if layout == .list {
            // Full-width rows: one line of status rather than a wrapped card.
            base = 74
        } else {
            base = page == .playback ? 72 : 100
        }
        return base * scale * (scale >= 1.2 ? 1.35 : 1)
    }
    static var emptyHeight: CGFloat { 132 * DroppyUI.typeScale }
    static let pinnedChromeTopPadding: CGFloat = 2
    static let pinnedChromeBottomPadding: CGFloat = 4
    static var pinnedChromeRowHeight: CGFloat { 26 * DroppyUI.typeScale }
    static let pinnedChromeRowSpacing: CGFloat = 6
    /// Height reserved at the top of the scroll viewport for the pinned
    /// header/page strips. It is content padding, not a safe-area reservation,
    /// so tiles can travel underneath the strips once the user scrolls.
    static var pinnedChromeInset: CGFloat { pinnedChromeInset(scale: DroppyUI.typeScale) }

    static func pinnedChromeRowHeight(scale: CGFloat) -> CGFloat {
        26 * scale
    }

    static func pinnedChromeInset(scale: CGFloat) -> CGFloat {
        pinnedChromeTopPadding + pinnedChromeBottomPadding + (pinnedChromeRowHeight(scale: scale) * 2) + pinnedChromeRowSpacing
    }

    static func tileAreaHeight(tileCount: Int, layout: CommandCenterLayout,
                               scale: CGFloat = DroppyUI.typeScale,
                               page: CommandCenterPage = .playback) -> CGFloat {
        guard tileCount > 0 else { return 132 * scale }
        let rows: Int
        switch layout {
        case .list: rows = tileCount
        case .grid:
            let columns = gridColumns(scale: scale)
            rows = (tileCount + columns - 1) / columns
        case .focus: rows = 1
        }
        // The 8pt gaps between rows are part of the viewport; the old formula
        // left the last row a few points under the fold (most visible in the
        // list layout, where every row is short).
        let gaps = CGFloat(max(0, rows - 1)) * 8
        return min(maximumTileAreaHeight(scale: scale, page: page, layout: layout),
                   CGFloat(rows) * rowPitch(scale: scale, page: page, layout: layout) + gaps + 2)
    }

    /// Total scroll viewport height. Subtracting the pinned inset leaves the
    /// same visible tile height as before the glass overlay, preserving the
    /// short-page fit from round 2 while letting content pass underneath it.
    static func boardHeight(tileCount: Int, layout: CommandCenterLayout,
                            scale: CGFloat = DroppyUI.typeScale,
                            page: CommandCenterPage = .playback) -> CGFloat {
        tileAreaHeight(tileCount: tileCount, layout: layout, scale: scale, page: page) + pinnedChromeInset(scale: scale)
    }
}

/// Progressive opacity curve applied to the scrolling tiles inside the pinned
/// chrome zone. The system's `.scrollEdgeEffectStyle(.soft)` is a compositor
/// effect: it does not render into direct view bitmaps, does nothing on the
/// macOS 14–25 material fallback, and its strength is not ours to tune. This
/// curve is deterministic instead, so captures and every supported system show
/// the same thing: tiles dissolve as they travel under the glass, ghosted
/// enough that pinned labels stay legible yet present enough for the glass to
/// refract their motion. Locations are fractions of `height`; opacities are
/// the mask alpha at that point.
enum CommandCenterScrollFade {
    static let stops: [(location: CGFloat, opacity: Double)] = [
        (0.00, 0.00),
        (0.30, 0.008),
        (0.55, 0.015),
        (0.75, 0.03),
        (0.88, 0.06),
        (0.94, 0.14),
        (1.00, 1.00)
    ]

    /// The fade spans exactly the pinned inset: content is fully opaque by the
    /// time it exits the canopy, and invisible at the viewport's clipped top
    /// edge, so no hard-clipped glyph is ever visible.
    static var height: CGFloat { CommandCenterMetrics.pinnedChromeInset }

    /// Solid chrome hides moving tiles behind an opaque canopy already, so the
    /// mask (and its compositing pass) is only worth its cost when the chrome
    /// lets content show through.
    static func applies(to surface: CommandCenterChromeSurface) -> Bool {
        surface != .solid
    }
}

/// Which pinned chrome surface the board can use. Kept as a pure decision so
/// the accessibility and older-macOS fallbacks are testable without a window.
enum CommandCenterChromeSurface: Equatable, Sendable {
    case nativeGlass
    case material
    case solid

    static func choose(glassEnabled: Bool, reduceTransparency: Bool, supportsNativeGlass: Bool) -> CommandCenterChromeSurface {
        guard glassEnabled, !reduceTransparency else { return .solid }
        return supportsNativeGlass ? .nativeGlass : .material
    }

    /// The surface for the system the app is running on.
    static func current(glassEnabled: Bool, reduceTransparency: Bool) -> CommandCenterChromeSurface {
        var supportsNativeGlass = false
        if #available(macOS 26.0, *) { supportsNativeGlass = true }
        return choose(
            glassEnabled: glassEnabled,
            reduceTransparency: reduceTransparency,
            supportsNativeGlass: supportsNativeGlass
        )
    }
}
