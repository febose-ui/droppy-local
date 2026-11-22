import Foundation

/// Why an activity is on the rail. The agent approvals posted elsewhere in
/// the app carry no explicit kind, so the rank also recognises their symbol.
enum ActivityKind: String, Equatable, Sendable {
    case download
    case screenRecording
    case waitingApproval
    case generic
}

/// A public action the compact card can render. Only cases with a real public
/// mechanism exist; an external app's recording has no stop, so it is described
/// in the detail instead of offered as a dead button.
enum ActivityAction: Equatable, Sendable {
    case eject(URL)
    case openSettings
    case stopScreenRecording

    /// The button title on the closed pill. Routed through `L10n` so a
    /// Portuguese UI never falls back to these English literals.
    var localizedLabel: String {
        switch self {
        case .eject: return L10n.s("Eject")
        case .openSettings: return L10n.s("Settings")
        case .stopScreenRecording: return L10n.s("Stop")
        }
    }
}

/// Pure ordering for the closed pill: landed downloads, an active recording
/// and a waiting approval outrank ordinary announcements. Equal ranks keep
/// their original order so a burst does not shuffle the rail.
enum LiveActivityPriority {
    static func rank(_ activity: LiveActivityCenter.Activity) -> Int {
        switch activity.kind {
        case .download, .screenRecording, .waitingApproval: return 2
        case .generic:
            return activity.symbol == "hand.raised.fill" ? 2 : 0
        }
    }

    static func ordered(_ activities: [LiveActivityCenter.Activity]) -> [LiveActivityCenter.Activity] {
        activities.enumerated()
            .sorted { lhs, rhs in
                let left = rank(lhs.element), right = rank(rhs.element)
                return left == right ? lhs.offset < rhs.offset : left > right
            }
            .map { $0.element }
    }
}

/// The centre owns one primary seat and at most three side pills. Inserting a
/// sixth activity drops the lowest-priority (then oldest) one, never the one
/// currently in the primary seat when a higher-priority activity arrives.
enum LiveActivityQueue {
    static func inserting(_ activity: LiveActivityCenter.Activity,
                          into queue: [LiveActivityCenter.Activity],
                          capacity: Int) -> [LiveActivityCenter.Activity] {
        guard capacity > 0 else { return [] }
        var next = queue.filter { $0.id != activity.id }
        next.append(activity)
        return Array(LiveActivityPriority.ordered(next).prefix(capacity))
    }
}
