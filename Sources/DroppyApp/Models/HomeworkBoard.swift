import Foundation

/// A task the user typed into the Homework page. Stored only on this Mac;
/// Droppy never writes it to StudyEnhanced or Canvas.
struct LocalTask: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var subject: String?
    var due: Date
}

/// Where a piece of homework sits on the page, soonest first.
enum HomeworkBucket: String, CaseIterable, Sendable {
    case overdue, today, tomorrow, thisWeek, later

    var title: String {
        switch self {
        case .overdue: "Overdue"
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .thisWeek: "This week"
        case .later: "Later"
        }
    }
}

/// The Homework page's rules, kept apart from the view so they can be tested:
/// sorting, buckets, the "due this week" count and quick-add parsing.
enum HomeworkBoard {
    static let localPrefix = "local-"

    /// A local task shaped like a Canvas deadline, so the page, the done
    /// tick-offs and the day list treat both the same way.
    static func entry(for task: LocalTask) -> CalendarEntry {
        let title = task.subject.map { "\(task.title) [\($0)]" } ?? task.title
        return CalendarEntry(
            id: localPrefix + task.id.uuidString,
            title: title, start: task.due, end: task.due,
            isAllDay: false, calendarName: "Droppy",
            colorHex: task.subject.map(colorHex(forSubject:)),
            location: nil, category: "canvas-homework"
        )
    }

    static func isLocal(_ entry: CalendarEntry) -> Bool { entry.id.hasPrefix(localPrefix) }

    static func localID(_ entry: CalendarEntry) -> UUID? {
        guard isLocal(entry) else { return nil }
        return UUID(uuidString: String(entry.id.dropFirst(localPrefix.count)))
    }

    /// Anything due before now is overdue, even earlier today.
    static func bucket(_ due: Date, now: Date, calendar: Calendar = .current) -> HomeworkBucket {
        if due < now { return .overdue }
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .tomorrow
        case 2...6: return .thisWeek
        default: return .later
        }
    }

    private struct BucketBounds {
        let now: Date
        let startOfTomorrow: Date
        let startOfDayAfterTomorrow: Date
        let startOfNextWeek: Date

        init(now: Date, calendar: Calendar) {
            let today = calendar.startOfDay(for: now)
            self.now = now
            self.startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(24 * 3600)
            self.startOfDayAfterTomorrow = calendar.date(byAdding: .day, value: 2, to: today) ?? today.addingTimeInterval(48 * 3600)
            self.startOfNextWeek = calendar.date(byAdding: .day, value: 7, to: today) ?? today.addingTimeInterval(7 * 24 * 3600)
        }

        func bucket(_ due: Date) -> HomeworkBucket {
            if due < now { return .overdue }
            if due < startOfTomorrow { return .today }
            if due < startOfDayAfterTomorrow { return .tomorrow }
            if due < startOfNextWeek { return .thisWeek }
            return .later
        }
    }

    static func partition(_ items: [CalendarEntry], isDone: (CalendarEntry) -> Bool) -> (pending: [CalendarEntry], done: [CalendarEntry]) {
        var pending: [CalendarEntry] = []
        var done: [CalendarEntry] = []
        pending.reserveCapacity(items.count)
        for item in items {
            if isDone(item) {
                done.append(item)
            } else {
                pending.append(item)
            }
        }
        return (pending, done)
    }

    /// True when entries are already in `sorted(_:)` order — avoids redundant
    /// O(N log N) copies/sorts when `store.allHomework` already sorted them.
    private static func isAlreadySorted(_ items: [CalendarEntry]) -> Bool {
        guard items.count > 1 else { return true }
        for index in 1..<items.count {
            let lhs = items[index - 1]
            let rhs = items[index]
            if lhs.start > rhs.start { return false }
            if lhs.start == rhs.start && lhs.title > rhs.title { return false }
        }
        return true
    }

    /// Soonest first; ties keep a stable order by title.
    static func sorted(_ items: [CalendarEntry]) -> [CalendarEntry] {
        guard !isAlreadySorted(items) else { return items }
        return items.sorted { lhs, rhs in
            lhs.start != rhs.start ? lhs.start < rhs.start : lhs.title < rhs.title
        }
    }

    enum FlatRow: Identifiable, Sendable {
        case header(HomeworkBucket, count: Int)
        case entry(CalendarEntry)

        var id: String {
            switch self {
            case .header(let bucket, _): "hdr-\(bucket.rawValue)"
            case .entry(let entry): entry.id
            }
        }
    }

    struct BoardSnapshot {
        let pendingCount: Int
        let done: [CalendarEntry]
        let overdueCount: Int
        let dueThisWeekCount: Int
        let tonightCount: Int
        let visiblePendingIDs: [String]
        let visiblePendingCount: Int
        let flatRows: [FlatRow]
    }

    /// Single-pass partition, counts, grouping, and flat lazy-row projection
    /// for `IslandHomeworkView` so 300+ assignments never trigger repeated
    /// calendar/sort passes or nested SwiftUI `ForEach` eager materialization.
    static func snapshot(
        _ all: [CalendarEntry],
        isDone: (CalendarEntry) -> Bool,
        tonightOnly: Bool,
        now: Date,
        calendar: Calendar = .current
    ) -> BoardSnapshot {
        let ordered = sorted(all)
        let bounds = BucketBounds(now: now, calendar: calendar)
        var done: [CalendarEntry] = []
        var overdue: [CalendarEntry] = []
        var today: [CalendarEntry] = []
        var tomorrow: [CalendarEntry] = []
        var thisWeek: [CalendarEntry] = []
        var later: [CalendarEntry] = []
        var pendingCount = 0

        for item in ordered {
            if isDone(item) {
                done.append(item)
                continue
            }
            pendingCount += 1
            switch bounds.bucket(item.start) {
            case .overdue: overdue.append(item)
            case .today: today.append(item)
            case .tomorrow: tomorrow.append(item)
            case .thisWeek: thisWeek.append(item)
            case .later: later.append(item)
            }
        }

        let overdueCount = overdue.count
        let tonightCount = overdueCount + today.count
        let dueThisWeekCount = tonightCount + tomorrow.count + thisWeek.count
        let visiblePendingCount = tonightOnly ? tonightCount : pendingCount

        var flatRows: [FlatRow] = []
        var visiblePendingIDs: [String] = []
        flatRows.reserveCapacity(visiblePendingCount + 5)
        visiblePendingIDs.reserveCapacity(visiblePendingCount)

        func appendBucket(_ bucket: HomeworkBucket, _ entries: [CalendarEntry]) {
            guard !entries.isEmpty else { return }
            flatRows.append(.header(bucket, count: entries.count))
            for entry in entries {
                flatRows.append(.entry(entry))
                visiblePendingIDs.append(entry.id)
            }
        }

        appendBucket(.overdue, overdue)
        appendBucket(.today, today)
        if !tonightOnly {
            appendBucket(.tomorrow, tomorrow)
            appendBucket(.thisWeek, thisWeek)
            appendBucket(.later, later)
        }

        return BoardSnapshot(
            pendingCount: pendingCount,
            done: done,
            overdueCount: overdueCount,
            dueThisWeekCount: dueThisWeekCount,
            tonightCount: tonightCount,
            visiblePendingIDs: visiblePendingIDs,
            visiblePendingCount: visiblePendingCount,
            flatRows: flatRows
        )
    }

    static func hasTonight(_ pending: [CalendarEntry], now: Date, calendar: Calendar = .current) -> Bool {
        guard !pending.isEmpty else { return false }
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            ?? calendar.startOfDay(for: now).addingTimeInterval(24 * 3600)
        return pending.contains { $0.start < startOfTomorrow }
    }

    static func groups(_ pending: [CalendarEntry], now: Date, calendar: Calendar = .current) -> [(bucket: HomeworkBucket, items: [CalendarEntry])] {
        guard !pending.isEmpty else { return [] }
        let bounds = BucketBounds(now: now, calendar: calendar)
        let ordered = sorted(pending)
        var overdue: [CalendarEntry] = []
        var today: [CalendarEntry] = []
        var tomorrow: [CalendarEntry] = []
        var thisWeek: [CalendarEntry] = []
        var later: [CalendarEntry] = []
        for item in ordered {
            switch bounds.bucket(item.start) {
            case .overdue: overdue.append(item)
            case .today: today.append(item)
            case .tomorrow: tomorrow.append(item)
            case .thisWeek: thisWeek.append(item)
            case .later: later.append(item)
            }
        }
        var result: [(bucket: HomeworkBucket, items: [CalendarEntry])] = []
        result.reserveCapacity(5)
        if !overdue.isEmpty { result.append((.overdue, overdue)) }
        if !today.isEmpty { result.append((.today, today)) }
        if !tomorrow.isEmpty { result.append((.tomorrow, tomorrow)) }
        if !thisWeek.isEmpty { result.append((.thisWeek, thisWeek)) }
        if !later.isEmpty { result.append((.later, later)) }
        return result
    }

    /// Pending work due in the next seven days, overdue included: the number
    /// the pill and the page header show.
    static func dueThisWeek(_ pending: [CalendarEntry], now: Date, calendar: Calendar = .current) -> Int {
        guard !pending.isEmpty else { return 0 }
        let bounds = BucketBounds(now: now, calendar: calendar)
        return pending.reduce(0) { $0 + ($1.start < bounds.startOfNextWeek ? 1 : 0) }
    }

    static func overdueCount(_ pending: [CalendarEntry], now: Date) -> Int {
        pending.filter { $0.start < now }.count
    }

    /// The page header's small subtitle. When overdue work is present the red
    /// trailing pill already carries that count, so repeating it plus the done
    /// count crowds the fixed-width header into an unreadable truncation.
    static func headerSubtitle(pending: Int, overdue: Int, done: Int) -> String {
        var parts = [L10n.f("%lld to do", pending)]
        if overdue == 0 { parts.append(L10n.f("%lld done", done)) }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// Pending work still to come before the end of tomorrow. Overdue work is
    /// left out: it is counted as overdue, never as "due soon".
    static func dueSoonCount(_ pending: [CalendarEntry], now: Date, calendar: Calendar = .current) -> Int {
        let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now))
            ?? now.addingTimeInterval(48 * 3600)
        return pending.filter { $0.start >= now && $0.start < end }.count
    }

    // MARK: Tonight & due soon (Homework page filter and row treatment)

    /// The evening's workload: every pending item that is overdue or due before
    /// midnight tonight, soonest first. The bound is the *start of tomorrow*,
    /// so 23:59 today is in but 00:00 tomorrow is not (nor 00:01, nor later).
    /// `pending` is the caller's concern — done items never reach here.
    static func tonight(_ pending: [CalendarEntry], now: Date, calendar: Calendar = .current) -> [CalendarEntry] {
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            ?? calendar.startOfDay(for: now).addingTimeInterval(24 * 3600)
        return sorted(pending.filter { $0.start < startOfTomorrow })
    }

    /// The list the Homework page shows for a given chip selection. The filter
    /// is a pure switch: off keeps the full pending list, on narrows it to the
    /// tonight set. It never mutates the array the header/pill counts use.
    static func visiblePending(
        _ pending: [CalendarEntry], tonightOnly: Bool, now: Date, calendar: Calendar = .current
    ) -> [CalendarEntry] {
        tonightOnly ? tonight(pending, now: now, calendar: calendar) : pending
    }

    /// True when a deadline lands in the next 24 hours and is not yet overdue.
    /// Overdue work keeps its red treatment; a far-off deadline stays plain.
    static func isDueSoon(due: Date, now: Date) -> Bool {
        let interval = due.timeIntervalSince(now)
        return interval >= 0 && interval <= 24 * 3600
    }

    enum RowUrgency: String, Equatable, Sendable {
        case done, overdue, dueSoon, upcoming
    }

    static func rowUrgency(isDone: Bool, due: Date, now: Date) -> RowUrgency {
        if isDone { return .done }
        if due < now { return .overdue }
        return isDueSoon(due: due, now: now) ? .dueSoon : .upcoming
    }

    enum EmptyState: String, Equatable, Sendable {
        case noWork, filterEmpty, allComplete
    }

    static func emptyState(visiblePendingCount: Int, totalPendingCount: Int, doneCount: Int, tonightOnly: Bool) -> EmptyState? {
        guard visiblePendingCount == 0 else { return nil }
        if tonightOnly && totalPendingCount > 0 { return .filterEmpty }
        guard totalPendingCount == 0 else { return nil }
        return doneCount == 0 ? .noWork : .allComplete
    }

    // MARK: Quick add

    /// "Essay plan fri #Geography" → ("Essay plan", "Geography", Friday 17:00).
    /// A day word (today, tonight, tomorrow, tmrw, mon…sun) may sit anywhere;
    /// without one the task is due tomorrow. "#Subject" names the subject.
    /// Due times are 17:00, or 23:59 when 17:00 that day has already passed.
    static func parseQuickAdd(_ text: String, now: Date, calendar: Calendar = .current) -> LocalTask? {
        var words: [String] = []
        var subject: String?
        var dayOffset: Int?
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: now) // 1 = Sunday

        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        for (index, raw) in tokens.enumerated() {
            let lower = raw.lowercased()
            if raw.hasPrefix("#"), raw.count > 1 {
                subject = String(raw.dropFirst()).replacingOccurrences(of: "_", with: " ")
                continue
            }
            if dayOffset == nil, let offset = offset(for: lower, todayWeekday: weekday),
               !isOrdinaryWord(lower, at: index, in: tokens) {
                dayOffset = offset
                continue
            }
            words.append(raw)
        }

        let title = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty,
              let day = calendar.date(byAdding: .day, value: dayOffset ?? 1, to: today),
              let five = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day),
              let late = calendar.date(bySettingHour: 23, minute: 59, second: 0, of: day)
        else { return nil }
        return LocalTask(title: title, subject: subject, due: five > now ? five : late)
    }

    private static let weekdays: [[String]] = [
        ["sun", "sunday"], ["mon", "monday"], ["tue", "tues", "tuesday"], ["wed", "weds", "wednesday"],
        ["thu", "thur", "thurs", "thursday"], ["fri", "friday"], ["sat", "saturday"],
    ]

    /// "sun", "sat" and "wed" are also ordinary words ("Read sun and planets
    /// sheet"). As in Notes (`NoteDates`), they only name a day after "on" or
    /// as the last word before any #subject tags.
    private static func isOrdinaryWord(_ word: String, at index: Int, in tokens: [String]) -> Bool {
        guard ["sun", "sat", "wed"].contains(word) else { return false }
        if index > 0, tokens[index - 1].lowercased() == "on" { return false }
        let rest = tokens[(index + 1)...].filter { !$0.hasPrefix("#") }
        return !rest.isEmpty
    }

    private static func offset(for word: String, todayWeekday: Int) -> Int? {
        switch word {
        case "today", "tonight": return 0
        case "tomorrow", "tmrw", "tmr": return 1
        default: break
        }
        guard let index = weekdays.firstIndex(where: { $0.contains(word) }) else { return nil }
        // Today's own weekday means today, not a week away.
        return (index + 1 - todayWeekday + 7) % 7
    }

    // MARK: Colour

    /// One colour per subject, shared by Canvas deadlines and local tasks.
    static func colorHex(forSubject subject: String) -> String {
        let lower = subject.lowercased()
        if lower.contains("math") { return "#8B5CF6" }
        if lower.contains("computer") || lower == "cs" { return "#0A84FF" }
        if lower.contains("geog") { return "#32D74B" }
        if lower.contains("global") || lower.contains("perspectives") { return "#FF9F0A" }
        if lower.contains("physic") { return "#64D2FF" }
        if lower.contains("chem") { return "#FF375F" }
        if lower.contains("bio") { return "#30D158" }
        if lower.contains("english") || lower.contains("literature") { return "#BF5AF2" }
        if lower.contains("hist") { return "#AC8E68" }
        return "#FF9F0A"
    }
}
