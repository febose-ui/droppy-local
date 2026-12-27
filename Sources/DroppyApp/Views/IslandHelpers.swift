import SwiftUI

// MARK: - Shared helpers

func islandClock(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let clamped = min(seconds, Double(Int32.max - 1))
    let total = Int(clamped.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

func islandShortTime(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

/// "<1m", "23m", "1h 5m", "2h": time left until a lesson ends or starts.
func islandTimeLeft(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds > 0 else { return "<1m" }
    let clamped = min(seconds, Double(Int32.max - 1))
    let minutes = Int((clamped / 60).rounded(.up))
    if minutes < 1 { return "<1m" }
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60, rest = minutes % 60
    return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
}

/// "Today 9:00", "Tomorrow 9:00", "Wed 9:00": homework spans ten days, so a
/// bare time doesn't say when something is due.
func islandDueLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let time = islandShortTime(date)
    if calendar.isDate(date, inSameDayAs: now) { return L10n.f("Today %@", time) }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
        return L10n.f("Tomorrow %@", time)
    }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
        return L10n.f("Yesterday %@", time)
    }
    // Overdue work stays listed for 30 days and the feed reaches ten ahead,
    // so "Fri 17:00" could be any of three Fridays: outside this week's
    // window the date replaces the time.
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    if days < 0 || days >= 7 {
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
    return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
}

extension CalendarService {
    func upcomingEvent(after date: Date) -> CalendarEntry? {
        entries.first { $0.end > date }
    }

    /// What the closed pill says about the school day at `now`.
    func pillSchedule(now: Date) -> PillSchedule {
        let (current, next) = nowAndNext(on: now, now: now)
        return PillSchedule(current: current, next: next, now: now)
    }
}

/// The closed pill's school-day wing: the lesson you're in with how far through
/// it you are, or a countdown to the next one. It used to show the first entry
/// that hadn't ended, so mid-lesson it read "9:30 Maths" at 10:15, and Tutor
/// Time (hidden everywhere else) led the morning.
enum PillSchedule: Equatable {
    /// In `entry`: `progress` 0…1 through it, `left` until it ends.
    case inLesson(CalendarEntry, progress: Double, left: TimeInterval)
    /// `entry` is next; `startsIn` while it is under an hour away, else nil.
    case upcoming(CalendarEntry, startsIn: TimeInterval?)
    case none

    /// Under this, the next lesson shows as a countdown instead of a clock time.
    static let countdownWindow: TimeInterval = 3600

    init(current: CalendarEntry?, next: CalendarEntry?, now: Date) {
        if let current {
            let length = max(1, current.end.timeIntervalSince(current.start))
            let progress = min(1, max(0, now.timeIntervalSince(current.start) / length))
            self = .inLesson(current, progress: progress, left: max(0, current.end.timeIntervalSince(now)))
        } else if let next {
            let wait = next.start.timeIntervalSince(now)
            self = .upcoming(next, startsIn: wait < Self.countdownWindow ? max(0, wait) : nil)
        } else {
            self = .none
        }
    }

    var entry: CalendarEntry? {
        switch self {
        case .inLesson(let entry, _, _), .upcoming(let entry, _): entry
        case .none: nil
        }
    }

    /// "12m left", "in 8m" or "14:00": what fits beside a homework badge.
    var shortText: String {
        switch self {
        case .inLesson(_, _, let left): L10n.f("%@ left", islandTimeLeft(left))
        case .upcoming(let entry, let startsIn):
            startsIn.map { L10n.f("in %@", islandTimeLeft($0)) } ?? islandShortTime(entry.start)
        case .none: ""
        }
    }

    /// "Maths · 12m", "Geography in 8m", "14:00 Geography".
    var longText: String {
        switch self {
        case .inLesson(let entry, _, let left): L10n.f("%@ \u{00B7} %@", entry.title, islandTimeLeft(left))
        case .upcoming(let entry, let startsIn):
            startsIn.map { L10n.f("%@ in %@", entry.title, islandTimeLeft($0)) }
                ?? L10n.f("%@ %@", islandShortTime(entry.start), entry.title)
        case .none: ""
        }
    }
}

// MARK: - Small clock and date for the wings

struct IslandClock: View {
    @Environment(\.snapshotNow) private var snapshotNow

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            Text((snapshotNow ?? context.date).formatted(date: .omitted, time: .shortened))
                .font(DroppyUI.captionFont(.medium))
                .monospacedDigit()
                .foregroundStyle(DroppyUI.whiteForeground(0.78))
        }
    }
}

struct NotchContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

@MainActor
final class IslandScreenModel: ObservableObject {
    @Published var screen: NSScreen

    init(screen: NSScreen) {
        self.screen = screen
    }
}

extension View {
    /// A list cut by the page's bottom edge fades out instead of ending
    /// mid-row. Shared by the Agents, Schedule and Homework lists.
    @ViewBuilder
    func bottomScrollFade(_ height: CGFloat = 22) -> some View {
        if height > 0 {
            mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: height)
                }
            }
        } else {
            self
        }
    }
}
