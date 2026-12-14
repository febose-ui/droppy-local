import Foundation

/// The three states schedule-backed island pages can be in. Permission recovery
/// wins over loading: a spinner must never hide the reason no data can arrive.
enum ScheduleLoadState: Equatable {
    case loading
    case permissionDenied
    case ready

    init(accessDenied: Bool, isLoading: Bool, hasLoadedRange: Bool) {
        if accessDenied {
            self = .permissionDenied
        } else if isLoading || !hasLoadedRange {
            self = .loading
        } else {
            self = .ready
        }
    }
}
