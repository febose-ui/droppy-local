import Foundation

/// Spoken names for the island's icon-only controls.
///
/// Most of these controls are drawn as a glyph, a tint or a fill fraction, so
/// VoiceOver would otherwise announce an SF Symbol name (or nothing at all).
/// Keeping the wording here makes it testable and keeps the same action worded
/// the same way on every page.
enum IslandAccessibility {
    /// Tick-off for a note, homework item or schedule deadline.
    static func doneToggle(isDone: Bool, subject: String) -> String {
        let verb = isDone ? "Mark as not done" : "Mark as done"
        return subject.isEmpty ? verb : "\(verb): \(subject)"
    }

    /// Star / unstar, naming the note so a starred row is identifiable.
    static func starToggle(isStarred: Bool, subject: String) -> String {
        let verb = isStarred ? "Unstar" : "Star"
        return subject.isEmpty ? verb : "\(verb) note: \(subject)"
    }

    static func pinToggle(isPinned: Bool) -> String {
        isPinned ? "Unpin" : "Pin"
    }

    static func clipboardPause(isPaused: Bool) -> String {
        isPaused ? "Resume clipboard history" : "Pause clipboard tracking"
    }

    /// The pager's amber dot otherwise says "needs attention" only by colour.
    static func pager(caption: String, badge: Bool) -> String {
        badge ? "\(caption), needs attention" : caption
    }

    /// A clip's tap-to-copy action, folding state that's otherwise icon-only.
    static func clip(kind: String, ago: String, pinned: Bool, starred: Bool) -> String {
        var parts = ["\(kind) clip"]
        if starred { parts.append("starred") }
        if pinned { parts.append("pinned") }
        parts.append(ago)
        return parts.joined(separator: ", ")
    }
}
