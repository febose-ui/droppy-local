import Foundation

/// Splits the priority queue across the notch. With two or more simultaneous
/// activities the first keeps the left side and the second gets the right,
/// instead of crowding every side pill into one wing.
enum DualLiveActivityLayout {
    static func split(_ activities: [LiveActivityCenter.Activity]) -> (left: LiveActivityCenter.Activity?, right: LiveActivityCenter.Activity?) {
        guard let first = activities.first else { return (nil, nil) }
        // The queue already dedupes by id; skip a duplicate anyway so one card
        // can never be seated on both sides of the notch.
        return (first, activities.dropFirst().first { $0.id != first.id })
    }
}
