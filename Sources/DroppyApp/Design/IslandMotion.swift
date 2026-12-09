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

    /// Menu presentation timing in seconds. The floating player still uses it
    /// for AppKit frame animation; the menu popup uses the SwiftUI animation
    /// below so its window never has to resize through the presentation.
    static func menuDuration(reduceMotion: Bool) -> TimeInterval { reduceMotion ? 0.01 : 0.24 }
    /// Dismissal is shorter than arrival: the menu leaves promptly, but not as
    /// a hard cut, so an outside click feels continuous rather than flickering.
    static func menuDismissalDuration(reduceMotion: Bool) -> TimeInterval { reduceMotion ? 0.01 : 0.16 }
    /// Unmounting exactly when the transaction is scheduled can cut off its
    /// final compositor frame, because the animation starts on the next frame
    /// rather than at the moment `hideMenu` runs. One 60 Hz frame of slack is
    /// invisible once the menu has faded out, but lets the morph truly finish.
    static func menuDismissalUnmountDelay(reduceMotion: Bool) -> TimeInterval {
        menuDismissalDuration(reduceMotion: reduceMotion) + (reduceMotion ? 0 : 1.0 / 60.0)
    }
    static func menuStartScale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : 0.965 }
    static func menuStartOpacity(reduceMotion: Bool) -> Double { reduceMotion ? 1 : 0 }
    /// A small upward drift makes the popup feel attached to the menu bar:
    /// it settles down into place on arrival and lifts back out when leaving.
    /// This is still a compositor transform, not a window-frame animation.
    static func menuHiddenYOffset(reduceMotion: Bool) -> CGFloat { reduceMotion ? 0 : -7 }

    /// The menu popup's compositor-scale presentation. Scaling the SwiftUI
    /// content inside an already final-sized transparent window keeps presentation
    /// out of the layout path: AppKit does not resize the window and SwiftUI does
    /// not relayout the whole menu once per animation frame.
    static func menuPresentationAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .linear(duration: menuDuration(reduceMotion: true))
            : .timingCurve(0.18, 0.9, 0.24, 1, duration: menuDuration(reduceMotion: false))
    }

    /// Transient HUD cards (screenshot recognition, charging) arrive with a
    /// spring and leave on an ease-out. Both are positional motion a
    /// vestibular-sensitive user never asked for, so Reduce Motion collapses
    /// them to a near-instant change, the same treatment panel morphs get.
    static func hudAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.01) : .spring(response: 0.35, dampingFraction: 0.8)
    }

    static func hudDismissalAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.01) : .easeOut(duration: 0.2)
    }

    /// Ease into the exit rather than mirroring the springy arrival. The same
    /// compositor scale/opacity properties are animated, so closing stays out
    /// of the window layout path exactly like opening does.
    static func menuDismissalAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .linear(duration: menuDismissalDuration(reduceMotion: true))
            : .timingCurve(0.45, 0, 0.8, 0.4, duration: menuDismissalDuration(reduceMotion: false))
    }

}
