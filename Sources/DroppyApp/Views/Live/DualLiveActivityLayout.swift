import Foundation

/// Splits the priority queue across the notch. With two or more simultaneous
/// activities the first keeps the left side and the second gets the right,
/// instead of crowding every side pill into one wing.
enum DualLiveActivityLayout {
    static func split(_ activities: [LiveActivityCenter.Activity]) -> (left: LiveActivityCenter.Activity?, right: LiveActivityCenter.Activity?) {
        guard let first = activities.first else { return (nil, nil) }
        return (first, activities.count > 1 ? activities[1] : nil)
    }
}
