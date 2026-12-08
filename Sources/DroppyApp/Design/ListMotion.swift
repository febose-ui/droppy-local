import SwiftUI

/// One set of motion for the island's list pages (Homework, Schedule, Notes),
/// so a row arriving, leaving or moving feels the same everywhere.
///
/// A row only animates if two things are true: the change happens inside an
/// animation, and the row says how to arrive and leave (`ListMotion.row`).
/// Data that refreshes in the background (homework read from StudyEnhanced)
/// isn't wrapped in `withAnimation`, so `.listMotion(value:)` supplies the
/// animation keyed on the list's identity. Reduce Motion drops it to nothing.
enum ListMotion {
    /// Settles quickly without overshoot: a list should feel placed, not bounced.
    static let spring = DroppyMotion.move(response: DroppyMotion.slow, dampingFraction: 0.88)
    /// For small state changes: a hover, a filter chip, a count.
    static let quick = DroppyMotion.state(DroppyMotion.fast)

    /// A row slides down a few points as it fades in, and shrinks toward its
    /// leading edge as it fades out.
    static let row: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .offset(y: -5)),
        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .leading))
    )

    /// A section header or note that appears in place, without travelling.
    static let fade: AnyTransition = .opacity

    /// The animation to use, or `nil` when the user has asked for less motion.
    static func animation(_ animation: Animation = spring, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }

    /// Direction a day or page slides when stepping: forward enters from the
    /// trailing edge, back from the leading edge.
    static func slide(forward: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(x: forward ? 14 : -14)),
            removal: .opacity.combined(with: .offset(x: forward ? -14 : 14))
        )
    }
}

private struct ListMotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(ListMotion.animation(animation, reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// Animates this view's rows arriving, leaving and moving whenever `value`
    /// (the list's identity, e.g. its row ids) changes, and nothing else.
    func listMotion<Value: Equatable>(value: Value, animation: Animation = ListMotion.spring) -> some View {
        modifier(ListMotionModifier(animation: animation, value: value))
    }
}
