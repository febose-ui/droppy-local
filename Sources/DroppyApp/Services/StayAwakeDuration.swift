import Foundation

/// Amphetamine-style session lengths. Zero means the assertion has no timer.
enum StayAwakeDuration: Int, CaseIterable, Identifiable {
    case indefinite = 0
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case oneHour = 60
    case twoHours = 120
    case fourHours = 240

    var id: Int { rawValue }
    var minutes: Int { rawValue }

    init(minutes: Int) {
        self = Self(rawValue: minutes) ?? .indefinite
    }

    func endDate(from now: Date = Date()) -> Date? {
        guard minutes > 0 else { return nil }
        return now.addingTimeInterval(TimeInterval(minutes * 60))
    }

    var title: String {
        switch self {
        case .indefinite: L10n.s("Indefinitely")
        case .fifteenMinutes: L10n.s("15 minutes")
        case .thirtyMinutes: L10n.s("30 minutes")
        case .oneHour: L10n.s("1 hour")
        case .twoHours: L10n.s("2 hours")
        case .fourHours: L10n.s("4 hours")
        }
    }
}
