import SwiftUI

/// Keyboard movement through the visible Clips order. In the card grid a
/// vertical arrow crosses one row, so its step is the adaptive column count;
/// horizontal arrows move one card and are meaningless in a one-column layout
/// or the classic list. Movement clamps at the ends rather than wrapping, so
/// the edge of history is never mistaken for a new clip.
enum ClipKeyboardNavigation {
    static func step(for key: KeyEquivalent, columns: Int) -> Int? {
        let columns = max(1, columns)
        switch key {
        case .upArrow: return -columns
        case .downArrow: return columns
        case .leftArrow: return columns > 1 ? -1 : nil
        case .rightArrow: return columns > 1 ? 1 : nil
        default: return nil
        }
    }

    static func targetID(ids: [UUID], selected: UUID?, key: KeyEquivalent, columns: Int) -> UUID? {
        guard let step = step(for: key, columns: columns), !ids.isEmpty else { return nil }
        guard let selected, let index = ids.firstIndex(of: selected) else {
            return step > 0 ? ids.first : ids.last
        }
        return ids[max(0, min(ids.count - 1, index + step))]
    }
}
