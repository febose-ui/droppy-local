import AppKit
import SwiftUI

/// The island's motion vocabulary, kept in one place so the window, the shelf,
/// the floating player and the menu popup agree with each other and with
/// Reduce Motion. Springs are parameterized rather than chained timers: the
/// compositor can keep them on the display's refresh cadence.
enum IslandMotion {
    struct PanelTiming: Equatable {
        var response: Double
        var damping: Double
        var unmountDelay: TimeInterval
    }

    /// The owner's animation-speed setting is the base. Opening is given a
    /// little more travel time than closing: the panel arrives with weight and
    /// leaves promptly. These ratios are pure so the asymmetry is testable.
    static func panelTiming(baseResponse: Double, opening: Bool) -> PanelTiming {
        let response = max(0.12, baseResponse) * (opening ? 1.18 : 0.82)
        let damping = opening ? 0.86 : 0.9
        return PanelTiming(response: response, damping: damping, unmountDelay: response * 1.12)
    }

    static func panelAnimation(timing: PanelTiming, reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.01) : .spring(response: timing.response, dampingFraction: timing.damping)
    }

    static func panelAnimation(baseResponse: Double, opening: Bool, reduceMotion: Bool) -> Animation {
        panelAnimation(timing: panelTiming(baseResponse: baseResponse, opening: opening), reduceMotion: reduceMotion)
    }

    /// AppKit code cannot read SwiftUI's environment, so panel/window work uses
    /// the system accessibility value directly.
    static var systemReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// The floating player's resize morph. A high damping fraction avoids a
    /// rubbery bounce while keeping the size change weightless.
    static func playerAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.01) : .spring(response: 0.38, dampingFraction: 0.88)
    }

    static func playerTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.965, anchor: .top)),
                removal: .opacity.combined(with: .scale(scale: 1.025, anchor: .top))
            )
    }

    /// Menu presentation timing in seconds for AppKit frame/alpha animation.
    static func menuDuration(reduceMotion: Bool) -> TimeInterval { reduceMotion ? 0.01 : 0.24 }
    static func menuStartScale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : 0.965 }

    /// A small top-centred shrink for the menu's first frame. Scaling around
    /// its top edge makes it grow out of the menu bar rather than slide across
    /// the screen. Pure for tests.
    static func menuStartFrame(final: NSRect, reduceMotion: Bool) -> NSRect {
        let scale = menuStartScale(reduceMotion: reduceMotion)
        guard scale < 1 else { return final }
        let size = NSSize(width: final.width * scale, height: final.height * scale)
        return NSRect(x: final.midX - size.width / 2, y: final.maxY - size.height,
                      width: size.width, height: size.height)
    }

}
