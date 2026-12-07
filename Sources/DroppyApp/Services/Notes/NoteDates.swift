import Foundation
import os

/// Finds a due date in a note as it's typed: "call mum tomorrow 5pm", "fri",
/// "in 2h", "next monday", "20 nov at 9", "tonight", "noon". The phrase is
/// removed from the title when the note is saved.
enum NoteDateParser {
    struct Match: Equatable {
        /// The text without the phrase (and a dangling "at"/"on"/"by"/"due").
        let title: String
        let dueAt: Date
        /// False for a day with no time ("fri", "next week").
        let hasTime: Bool
        /// The words that were read as the date, as typed.
        let phrase: String
    }

    private struct Piece {
        let range: NSRange
        var day: Date?
        var hour: Int?
        var minute = 0
        var exact: Date?      // "in 2h"
        /// A bare hour with no am/pm, so an evening day word can supply the PM.
        var bareHour = false
        /// A bare weekday that's today: if its time has already gone, it means next week's.
        var rollsWeekly = false
        /// A yearless calendar date, kept so a same-day time that has already
        /// gone can move to the next real occurrence rather than becoming overdue.
        var monthDay: (day: Int, month: Int)?
    }

    private static let weekdays: [(names: [String], weekday: Int)] = [
        (["sunday", "sun"], 1), (["monday", "mon"], 2), (["tuesday", "tues", "tue"], 3),
        (["wednesday", "wed"], 4), (["thursday", "thurs", "thur", "thu"], 5), (["friday", "fri"], 6), (["saturday", "sat"], 7),
    ]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    /// Gregorian leap days can sit eight years apart across a non-leap century
    /// (2096 to 2104); every other Gregorian month/day recurs yearly.
    private static let yearlessMonthDayLookaheadYears = 8
    private static let weekdayAlt = weekdays.flatMap(\.names).joined(separator: "|")
    private static let inDurationRegex = try! NSRegularExpression(pattern: #"\bin\s+(\d{1,3}|an?)\s*(m|mins?|minutes?|h|hrs?|hours?|d|days?|w|wks?|weeks?)\b"#, options: [.caseInsensitive])
    private static let relativeWordRegex = try! NSRegularExpression(pattern: #"\b(today|tonight|tomorrow|tmrw|tmr|next\s+week)\b"#, options: [.caseInsensitive])
    private static let weekdayRegex = try! NSRegularExpression(pattern: #"(?<!\bthe\s)\b(?:on\s+)?(next\s+|this\s+)?("# + weekdayAlt + #")\b"#, options: [.caseInsensitive])
    private static let dayMonthRegex = try! NSRegularExpression(pattern: #"\b(?:on\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\b"#, options: [.caseInsensitive])
    private static let monthDayRegex = try! NSRegularExpression(pattern: #"\b(?:on\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, options: [.caseInsensitive])
    private static let ampmTimeRegex = try! NSRegularExpression(pattern: #"\b(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b"#, options: [.caseInsensitive])
    private static let militaryTimeRegex = try! NSRegularExpression(pattern: #"\b(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)\b(?!\s*(?:am|pm))"#, options: [.caseInsensitive])
    private static let atHourRegex = try! NSRegularExpression(pattern: #"\bat\s+(\d{1,2})\b(?!\s*(?::|am|pm|\d|%|st|nd|rd|th))"#, options: [.caseInsensitive])
    private static let noonMidnightRegex = try! NSRegularExpression(pattern: #"\b(?:at\s+)?(noon|midday|midnight)\b"#, options: [.caseInsensitive])

    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Match? {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range).lowercased()
        }
        let today = calendar.startOfDay(for: now)
        var days: [Piece] = []
        var times: [Piece] = []

        // "in 2h", "in 30 min", "in 3 days", "in a week"
        for m in inDurationRegex.matches(in: text, range: full) {
            let amount = Int(group(m, 1) ?? "") ?? 1
            let unit = group(m, 2) ?? ""
            if unit.hasPrefix("m") {
                times.append(Piece(range: m.range, exact: now.addingTimeInterval(Double(amount) * 60)))
            } else if unit.hasPrefix("h") {
                times.append(Piece(range: m.range, exact: now.addingTimeInterval(Double(amount) * 3600)))
            } else {
                let count = unit.hasPrefix("w") ? amount * 7 : amount
                days.append(Piece(range: m.range, day: calendar.date(byAdding: .day, value: count, to: today)))
            }
        }
        // today / tonight / tomorrow / next week
        for m in relativeWordRegex.matches(in: text, range: full) {
            let word = group(m, 1) ?? ""
            if word == "tonight" {
                days.append(Piece(range: m.range, day: today, hour: 20))
            } else if word.hasPrefix("next") {
                let weekday = calendar.component(.weekday, from: today)
                let toMonday = (9 - weekday) % 7 == 0 ? 7 : (9 - weekday) % 7
                days.append(Piece(range: m.range, day: calendar.date(byAdding: .day, value: toMonday, to: today)))
            } else {
                days.append(Piece(range: m.range, day: word == "today" ? today : calendar.date(byAdding: .day, value: 1, to: today)))
            }
        }
        // (next) weekday, with an optional "on"; the short forms that are also
        // ordinary words ("sat", "sun", "wed") need not follow "the".
        for m in weekdayRegex.matches(in: text, range: full) {
            guard let name = group(m, 2), let weekday = weekdays.first(where: { $0.names.contains(name) })?.weekday else { continue }
            let matched = ns.substring(with: m.range).lowercased()
            if ["sat", "sun", "wed"].contains(name), group(m, 1) == nil, !matched.hasPrefix("on") {
                // "I sat the exam": these only count on their own at the end or before a time.
                let rest = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespaces).lowercased()
                guard rest.isEmpty || rest.first?.isNumber == true || rest.hasPrefix("at ") || rest.hasPrefix("noon") else { continue }
            }
            let current = calendar.component(.weekday, from: today)
            var ahead = (weekday - current + 7) % 7
            if (group(m, 1) ?? "").hasPrefix("next") {
                // Next week's one: the Monday-started week after this one.
                let mondayOffset = (current + 5) % 7
                ahead = 7 - mondayOffset + (weekday + 5) % 7
            }
            days.append(Piece(range: m.range, day: calendar.date(byAdding: .day, value: ahead, to: today), rollsWeekly: ahead == 0))
        }
        // "20 nov", "nov 20", "20th of november"
        for m in dayMonthRegex.matches(in: text, range: full) + monthDayRegex.matches(in: text, range: full) {
            let first = group(m, 1) ?? "", second = group(m, 2) ?? ""
            let (dayText, monthText) = Int(first) != nil ? (first, second) : (second, first)
            guard let dayNumber = Int(dayText), let month = months.firstIndex(where: { monthText.hasPrefix($0) }) else { continue }
            guard let date = nextMonthDay(day: dayNumber, month: month + 1, onOrAfter: today, calendar: calendar) else { continue }
            days.append(Piece(range: m.range, day: date, monthDay: (day: dayNumber, month: month + 1)))
        }
        // "5pm", "5:30 pm", "17:00", "at 9", "noon", "midnight"
        for m in ampmTimeRegex.matches(in: text, range: full) {
            guard var hour = Int(group(m, 1) ?? ""), hour >= 1, hour <= 12 else { continue }
            let minute = Int(group(m, 2) ?? "") ?? 0
            guard minute < 60 else { continue }
            if group(m, 3) == "pm", hour < 12 { hour += 12 }
            if group(m, 3) == "am", hour == 12 { hour = 0 }
            times.append(Piece(range: m.range, hour: hour, minute: minute))
        }
        for m in militaryTimeRegex.matches(in: text, range: full) {
            times.append(Piece(range: m.range, hour: Int(group(m, 1) ?? "") ?? 0, minute: Int(group(m, 2) ?? "") ?? 0, bareHour: true))
        }
        for m in atHourRegex.matches(in: text, range: full) {
            guard var hour = Int(group(m, 1) ?? ""), hour <= 23 else { continue }
            // "at 5" means the afternoon; nobody plans for 5 in the morning by default.
            if hour >= 1, hour <= 7 { hour += 12 }
            times.append(Piece(range: m.range, hour: hour, bareHour: true))
        }
        for m in noonMidnightRegex.matches(in: text, range: full) {
            times.append(Piece(range: m.range, hour: group(m, 1) == "midnight" ? 0 : 12))
        }

        // The last day word and the last time win; overlapping spans keep the longest.
        let day = longestLast(days)
        let time = longestLast(times.filter { t in day.map { NSIntersectionRange($0.range, t.range).length == 0 } ?? true })
        guard day != nil || time != nil else { return nil }

        let due: Date
        let hasTime: Bool
        if let exact = time?.exact {
            due = exact
            hasTime = true
        } else if let base = day?.day {
            if var hour = time?.hour ?? day?.hour {
                // "tonight" supplies an evening hint: a bare "8:30" or "at 11"
                // means 20:30 / 23:00, not a time that has already gone by.
                if day?.hour == 20, time?.bareHour == true, hour < 12 { hour += 12 }
                var timed = calendar.date(bySettingHour: hour, minute: time?.minute ?? 0, second: 0, of: base) ?? base
                if day?.rollsWeekly == true, timed <= now {
                    timed = calendar.date(byAdding: .day, value: 7, to: timed) ?? timed
                } else if timed <= now,
                          let monthDay = day?.monthDay,
                          let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
                          let rolledBase = nextMonthDay(day: monthDay.day, month: monthDay.month, onOrAfter: tomorrow, calendar: calendar) {
                    timed = calendar.date(bySettingHour: hour, minute: time?.minute ?? 0, second: 0, of: rolledBase) ?? rolledBase
                }
                due = timed
                hasTime = true
            } else {
                due = base
                hasTime = false
            }
        } else if let hour = time?.hour {
            let candidate = calendar.date(bySettingHour: hour, minute: time?.minute ?? 0, second: 0, of: today) ?? now
            due = candidate > now ? candidate : (calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate)
            hasTime = true
        } else {
            return nil
        }

        let ranges = [day?.range, time?.range].compactMap { $0 }.sorted { $0.location < $1.location }
        let phrase = ns.substring(with: NSUnionRange(ranges.first!, ranges.last!)).trimmingCharacters(in: .whitespaces)
        var title = text
        // Cut the later range first so the earlier one's offsets stay right.
        for range in ranges.reversed() {
            if let r = Range(range, in: title) { title.replaceSubrange(r, with: " ") }
        }
        return Match(title: tidy(title), dueAt: due, hasTime: hasTime, phrase: phrase)
    }

    /// The next month/day that really exists in `calendar`, without leniently
    /// normalizing impossible dates such as February 30 into a neighbouring month.
    private static func nextMonthDay(day: Int, month: Int, onOrAfter today: Date, calendar: Calendar) -> Date? {
        guard let firstYear = calendar.dateComponents([.year], from: today).year else { return nil }
        for offset in 0...yearlessMonthDayLookaheadYears {
            let year = firstYear + offset
            var parts = DateComponents()
            parts.year = year
            parts.month = month
            parts.day = day
            guard let candidate = calendar.date(from: parts) else { continue }
            let roundTrip = calendar.dateComponents([.year, .month, .day], from: candidate)
            guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else { continue }
            if candidate >= today { return candidate }
        }
        return nil
    }

    private static func longestLast(_ pieces: [Piece]) -> Piece? {
        pieces.max { a, b in
            if NSIntersectionRange(a.range, b.range).length > 0 { return a.range.length < b.range.length }
            return a.range.location < b.range.location
        }
    }

    /// Joins the words left around a removed phrase and drops a connector it left dangling.
    static func tidy(_ text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let dangling: Set<String> = ["at", "on", "by", "due", "for", "until", "before", "-", ",", "and"]
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        while let first = words.first, ["on", "at", "by", "-", ","].contains(first.lowercased()) { words.removeFirst() }
        var result = words.joined(separator: " ")
        while let last = result.last, ",;-".contains(last) { result.removeLast() }
        return result.trimmingCharacters(in: .whitespaces)
    }
}

/// How a due date reads on a row and where it sorts.
enum NoteDue {
    enum Urgency: Equatable { case overdue, today, soon, later }

    static func isOverdue(_ note: IslandNote, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let due = note.dueAt, !note.isCompleted else { return false }
        return note.dueHasTime ? due < now : calendar.startOfDay(for: due) < calendar.startOfDay(for: now)
    }

    static func urgency(_ note: IslandNote, now: Date = Date(), calendar: Calendar = .current) -> Urgency? {
        guard let due = note.dueAt else { return nil }
        if isOverdue(note, now: now, calendar: calendar) { return .overdue }
        if calendar.isDate(due, inSameDayAs: now) { return .today }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 99
        return days <= 2 ? .soon : .later
    }

    /// "Overdue", "Today 17:00", "Tomorrow", "Fri 09:30", "20 Nov".
    static func label(_ note: IslandNote, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let due = note.dueAt else { return nil }
        if isOverdue(note, now: now, calendar: calendar) { return "Overdue" }
        return label(due: due, hasTime: note.dueHasTime, now: now, calendar: calendar)
    }

    private static let dueDayFormatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        return OSAllocatedUnfairLock(initialState: formatter)
    }()

    static func label(due: Date, hasTime: Bool, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = hasTime ? " " + clock(due, calendar: calendar) : ""
        if calendar.isDate(due, inSameDayAs: now) { return "Today" + time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(due, inSameDayAs: tomorrow) { return "Tomorrow" + time }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 99
        let format = (0..<7).contains(days) ? "EEE" : "d MMM"
        let dayLabel = dueDayFormatterLock.withLock { formatter in
            if formatter.calendar != calendar { formatter.calendar = calendar }
            if formatter.timeZone != calendar.timeZone { formatter.timeZone = calendar.timeZone }
            if formatter.dateFormat != format { formatter.dateFormat = format }
            return formatter.string(from: due)
        }
        return dayLabel + time
    }

    /// 24-hour "17:00".
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// When the due date counts for ordering: a day-only date sorts after that day's timed ones.
    static func sortDate(_ note: IslandNote, calendar: Calendar = .current) -> Date? {
        guard let due = note.dueAt else { return nil }
        if note.dueHasTime { return due }
        return calendar.date(bySettingHour: 23, minute: 59, second: 0, of: due) ?? due
    }

    /// Pending notes: overdue and dated soonest first, then starred, then the
    /// rest in their hand order. Finished ones newest first.
    static func ordered(_ notes: [IslandNote], calendar: Calendar = .current) -> (pending: [IslandNote], done: [IslandNote]) {
        let pending = notes.filter { !$0.isCompleted }.sorted { a, b in
            let (da, db) = (sortDate(a, calendar: calendar), sortDate(b, calendar: calendar))
            if let da, let db, da != db { return da < db }
            if (da == nil) != (db == nil) { return da != nil }
            if a.isImportant != b.isImportant { return a.isImportant }
            if a.sortIndex != b.sortIndex { return a.sortIndex < b.sortIndex }
            return a.createdAt < b.createdAt
        }
        let done = notes.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        return (pending, done)
    }

    /// When a pending note is due, in the order the page lists the groups.
    enum Group: CaseIterable, Hashable {
        case overdue, today, upcoming, anytime
    }

    static func group(_ note: IslandNote, now: Date = Date(), calendar: Calendar = .current) -> Group {
        switch urgency(note, now: now, calendar: calendar) {
        case .overdue: .overdue
        case .today: .today
        case .soon, .later: .upcoming
        case nil: .anytime
        }
    }

    /// Pending notes (already in `ordered` order) split by when they are due.
    /// Groups with nothing in them are left out. The split keeps each note's
    /// place, so reading the groups top to bottom gives `ordered`'s order back.
    static func groups(_ pending: [IslandNote], now: Date = Date(), calendar: Calendar = .current) -> [(group: Group, notes: [IslandNote])] {
        let tagged = pending.map { ($0, group($0, now: now, calendar: calendar)) }
        return Group.allCases.compactMap { group in
            let notes = tagged.filter { $0.1 == group }.map(\.0)
            return notes.isEmpty ? nil : (group, notes)
        }
    }

    /// How many finished notes show before "Show N more": a long Done list
    /// would otherwise bury the page. Searching or filtering shows them all.
    static let doneShownByDefault = 3

    /// Which notes can be dragged among each other: undated pending notes,
    /// starred and plain apart. Dated ones follow their dates, finished ones their finish time.
    static func reorderGroup(_ note: IslandNote) -> Int? {
        guard !note.isCompleted, note.dueAt == nil else { return nil }
        return note.isImportant ? 1 : 2
    }

    /// Notes finished in the current calendar week (the locale's first weekday), by `completedAt`.
    static func doneThisWeek(_ notes: [IslandNote], now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return notes.filter { note in
            guard note.isCompleted, let done = note.completedAt else { return false }
            return week.contains(done)
        }.count
    }

    /// The Notes header tag: "3 to do", "All done", "Empty", followed by
    /// "N done this week" once anything was finished this week (number first,
    /// like the other pages' headers).
    static func headerTag(_ notes: [IslandNote], now: Date = Date(), calendar: Calendar = .current) -> String {
        let pending = notes.filter { !$0.isCompleted }.count
        let lead = pending == 0 ? (notes.isEmpty ? "Empty" : "All done") : "\(pending) to do"
        let done = doneThisWeek(notes, now: now, calendar: calendar)
        return done == 0 ? lead : "\(lead) · \(done) done this week"
    }

    /// "2h ago", "just now", "3d ago".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h ago" }
        return "\(Int(seconds / 86_400))d ago"
    }
}
