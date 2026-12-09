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

    /// The four speeds `SSpeedRow` stores as 0...3 (see `SettingsKey.springResponse`).
    /// Its icons are a tortoise, a walker, a hare and a bird, so the spoken names
    /// follow the same order. An unknown index falls back to the default, Normal.
    static func speedLabel(index: Int) -> String {
        switch index {
        case 0: "Slowest"
        case 2: "Fast"
        case 3: "Fastest"
        default: "Normal"
        }
    }

    /// The remove button on an app or folder row, naming the item it removes.
    static func removeItem(kind: String, name: String) -> String {
        name.isEmpty ? "Remove \(kind)" : "Remove \(kind): \(name)"
    }

    /// A date the note's text suggested, shown as a chip. Activating it keeps
    /// the phrase as plain text instead, which the hint says.
    static func suggestedDue(label: String) -> String {
        "Suggested due \(label)"
    }

    /// The button that opens an agent's session for a handed-off note. The
    /// status is state, so it is spoken after the tool name.
    static func openHandoff(tool: String, status: String) -> String {
        status.isEmpty ? "Open \(tool)" : "Open \(tool), \(status)"
    }

    /// One accent swatch among `count` presets, spoken by position because the
    /// colour names are not part of the palette.
    static func accentSwatch(index: Int, count: Int, selected: Bool) -> String {
        let base = "Accent colour \(index + 1) of \(count)"
        return selected ? "\(base), selected" : base
    }

    /// The Now Playing scrubber's step, as a fraction of the track. Used by
    /// both the VoiceOver adjust action and the arrow keys, so they match.
    static let seekStep = 0.05

    /// A seek target one step forward or back, clamped to the track.
    static func seekFraction(current: Double, forward: Bool, step: Double = seekStep) -> Double {
        min(1, max(0, current + (forward ? step : -step)))
    }

    static func basketUndoClear() -> String {
        L10n.s("Undo clear")
    }

    static func basketClose() -> String {
        L10n.s("Clear and close Basket")
    }

    static func basketClearAfterDrop(isOn: Bool) -> String {
        isOn ? L10n.s("Clear after drop, on") : L10n.s("Clear after drop, off")
    }

    static func basketDragAll(count: Int) -> String {
        L10n.f("Drag all %lld files out", count)
    }
}
