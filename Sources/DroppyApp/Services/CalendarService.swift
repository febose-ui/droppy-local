import AppKit
import EventKit
import Foundation

struct CalendarEntry: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarName: String
    let colorHex: String?
    let location: String?
    var category: String? = nil
    var link: URL? = nil
    /// What the assignment asks for, from Canvas. Shown under a homework row.
    var notes: String? = nil
}

/// Reads events from EventKit for the island calendar.
@MainActor
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    @Published private(set) var entries: [CalendarEntry] = []
    @Published private(set) var monthEntries: [CalendarEntry] = []
    /// The full set of today's entries (all-day and homework included), kept
    /// separately from `monthEntries`. Browsing the Schedule to another week
    /// replaces `monthEntries` with that week, but Home's Now / Next and
    /// "Later today" still ask for *today* — they must not go blank.
    private var fullTodayEntries: [CalendarEntry] = []
    @Published private(set) var homework: [CalendarEntry] = []
    /// The week after today, whatever range the Schedule is browsing, so "next
    /// school day" and tomorrow's first lesson are known on a Friday evening or
    /// a weekend. Timetable only: EventKit isn't queried a second time for it.
    @Published private(set) var lookahead: [CalendarEntry] = []
    @Published private(set) var accessGranted = false
    @Published private(set) var accessDenied = false
    @Published private(set) var isLoading = false
    @Published private(set) var loadedRange: DateInterval?

    private let store = EKEventStore()
    private let timetable: TimetableSource

    init(timetable: TimetableSource = .shared) { self.timetable = timetable }
    private let eventReader = EventKitReader()
    private var requestID = 0
    private var requestedRange: DateInterval?
    private var accessRequest: Task<Bool, Never>?
    private var lastRefresh: Date?
    /// The timetable read (`TimetableSource.generation`) the published lists
    /// came from; a newer read lifts the 20s skip in `load`.
    private var publishedGeneration = -1
    private var previewMode = false
    private struct DayEventsCacheKey: Hashable {
        let startOfDay: Date
        let usesFullToday: Bool
        let calendarIdentifier: Calendar.Identifier
        let timeZoneIdentifier: String
    }
    private var dayEventsCache: [DayEventsCacheKey: [CalendarEntry]] = [:]
    private var dayScheduleGroupsCache: [DayEventsCacheKey: [(category: ScheduleCategory, entries: [CalendarEntry])]] = [:]

    private func invalidateDayCaches() {
        dayEventsCache.removeAll(keepingCapacity: true)
        dayScheduleGroupsCache.removeAll(keepingCapacity: true)
    }

    /// Pre-indexed day buckets for O(1) `events(on:)` / `hasEvents(on:)` lookups
    /// instead of scanning and re-sorting `monthEntries` on every SwiftUI render.
    private struct DayIndex {
        var buckets: [Date: [CalendarEntry]] = [:]
        var longSpan: [CalendarEntry] = []
    }
    private var monthIndex = DayIndex()
    private var todayIndex = DayIndex()
    private var indexedCalendarID: Calendar.Identifier = Calendar.current.identifier
    private var indexedTimeZone: TimeZone = Calendar.current.timeZone

    /// Test seam: awaited after a refresh has fetched its data but before it
    /// publishes. Production never sets it; a test holds a refresh here to
    /// prove a newer range request invalidates the older one.
    var beforePublish: (@Sendable () async -> Void)?

    var isAuthorized: Bool {
        get async {
            await timetable.reloadIfNeeded()
            if await timetable.available { return true }
            return EKEventStore.authorizationStatus(for: .event) == .fullAccess
        }
    }

    func refresh() async {
        await refresh(month: Date())
    }

    /// Refreshes only when Calendar access is already granted, so the app never
    /// prompts just because it launched.
    func refreshIfAuthorized() async {
        guard !previewMode, await isAuthorized else { return }
        if let range = requestedRange ?? loadedRange {
            await load(from: range.start, to: range.end)
        } else {
            await refresh(month: Date())
        }
    }

    func refresh(month: Date) async {
        guard !previewMode else { return }
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return }
        let start = calendar.date(byAdding: .day, value: -7, to: interval.start) ?? interval.start
        let end = calendar.date(byAdding: .day, value: 7, to: interval.end) ?? interval.end
        await load(from: start, to: end)
    }

    func refresh(weekContaining date: Date) async {
        guard !previewMode else { return }
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: date) else { return }
        await load(from: interval.start, to: interval.end)
    }

    func events(on day: Date) -> [CalendarEntry] {
        let calendar = Calendar.current
        rebuildIndexesIfCalendarChanged(calendar)
        let useTodaySnapshot = Self.usesTodaySnapshot(for: day, loadedRange: loadedRange, now: Date(), calendar: calendar)
        let index = useTodaySnapshot ? todayIndex : monthIndex
        let dayStart = calendar.startOfDay(for: day)
        let bucket = index.buckets[dayStart] ?? []
        guard !index.longSpan.isEmpty,
              let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart)
        else {
            return bucket
        }
        let extra = index.longSpan.filter { $0.occurs(in: dayStart..<nextDay) }
        guard !extra.isEmpty else { return bucket }
        return (bucket + extra).sorted(by: Self.eventOrder)
    }

    /// Home asks for today even while the Schedule is showing a different week.
    /// In that case the browsed range (`monthEntries`) cannot answer: fall back
    /// to today's own snapshot, which every load refreshes regardless of range.
    private static func usesTodaySnapshot(for day: Date, loadedRange: DateInterval?, now: Date, calendar: Calendar) -> Bool {
        guard calendar.isDate(day, inSameDayAs: now),
              let range = loadedRange, now < range.start || now >= range.end else { return false }
        return true
    }

    private static func eventOrder(_ lhs: CalendarEntry, _ rhs: CalendarEntry) -> Bool {
        if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
        return lhs.start < rhs.start
    }

    private static func buildDayIndex(_ entries: [CalendarEntry], calendar: Calendar) -> DayIndex {
        guard !entries.isEmpty else { return DayIndex() }
        var buckets: [Date: [CalendarEntry]] = [:]
        var longSpan: [CalendarEntry] = []
        let maxIndexedDays = 90
        for entry in entries {
            let startDay = calendar.startOfDay(for: entry.start)
            let endDay = calendar.startOfDay(for: entry.end)
            if entry.end <= entry.start || endDay <= startDay {
                buckets[startDay, default: []].append(entry)
                continue
            }
            let dayDelta = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0
            if dayDelta > maxIndexedDays {
                longSpan.append(entry)
                continue
            }
            // An event ending exactly on midnight (end == endDay) does not occur on endDay
            // because `occurs(on:)` requires `end > startOfDay` when `start < startOfDay`.
            let lastOffset = entry.end > endDay ? dayDelta : max(0, dayDelta - 1)
            for offset in 0...lastOffset {
                if let bucketDay = offset == 0 ? startDay : calendar.date(byAdding: .day, value: offset, to: startDay) {
                    buckets[bucketDay, default: []].append(entry)
                }
            }
        }
        for key in buckets.keys {
            buckets[key]?.sort(by: eventOrder)
        }
        return DayIndex(buckets: buckets, longSpan: longSpan)
    }

    private func rebuildIndexesIfCalendarChanged(_ calendar: Calendar) {
        if calendar.identifier != indexedCalendarID || calendar.timeZone != indexedTimeZone {
            indexedCalendarID = calendar.identifier
            indexedTimeZone = calendar.timeZone
            monthIndex = Self.buildDayIndex(monthEntries, calendar: calendar)
            todayIndex = Self.buildDayIndex(fullTodayEntries, calendar: calendar)
        }
    }

    /// The day's timetable without homework deadlines.
    func school(on day: Date) -> [CalendarEntry] {
        events(on: day).filter { !$0.isAllDay && $0.category != "canvas-homework" }
    }

    /// The next day after `date` (within a week) that has anything timetabled.
    /// Looks at the browsed range *and* the days just ahead of today, so a
    /// Friday evening or a weekend still finds Monday although the Schedule
    /// only loaded that week.
    func nextSchoolDay(after date: Date) -> (day: Date, entries: [CalendarEntry])? {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        var seen = Set<String>()
        let pool = (monthEntries + lookahead).filter {
            !$0.isAllDay && $0.category != "canvas-homework" && seen.insert($0.id).inserted
        }
        for offset in 1...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            let entries = pool.filter { $0.occurs(startOfDay: day, nextDay: nextDay) }.sorted { $0.start < $1.start }
            if !entries.isEmpty { return (day, entries) }
        }
        return nil
    }

    /// Upcoming tests and exams, soonest first.
    func upcomingTests(after date: Date) -> [CalendarEntry] {
        var seen = Set<String>()
        return (homework + monthEntries)
            .filter { $0.isAssessment && $0.end > date }
            .sorted { $0.start < $1.start }
            .filter { seen.insert($0.id).inserted }
    }

    func hasEvents(on day: Date) -> Bool {
        let calendar = Calendar.current
        rebuildIndexesIfCalendarChanged(calendar)
        let dayStart = calendar.startOfDay(for: day)
        if let bucket = monthIndex.buckets[dayStart], !bucket.isEmpty {
            return true
        }
        guard !monthIndex.longSpan.isEmpty,
              let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart)
        else { return false }
        return monthIndex.longSpan.contains { $0.occurs(in: dayStart..<nextDay) }
    }

    private func calendarStartOfToday() -> Date { Calendar.current.startOfDay(for: Date()) }

    private func load(from start: Date, to end: Date) async {
        guard !previewMode else { return }
        requestID += 1
        let ticket = requestID
        requestedRange = DateInterval(start: start, end: end)
        // Switching back to the range already on screen shouldn't re-query
        // EventKit, but it must still invalidate an older in-flight load:
        // otherwise that stale request lands after the user has returned and
        // replaces the range they are looking at.
        // The 20s skip yields to a changed timetable: homework StudyEnhanced
        // just wrote must not wait out the throttle. Asking the source to look
        // first (a file stat unless something moved) means a change is seen
        // here even when nothing else has read the timetable since.
        await timetable.reloadIfNeeded()
        let generation = await timetable.generation
        if let loadedRange, loadedRange.start == start, loadedRange.end == end,
           let lastRefresh, Date().timeIntervalSince(lastRefresh) < 20, generation == publishedGeneration {
            return
        }

        isLoading = true
        defer {
            if ticket == requestID { isLoading = false }
        }
        guard await ensureAccess(), ticket == requestID, !Task.isCancelled else { return }
        let today = calendarStartOfToday()
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let todayContained = start <= today && end >= tomorrow
        let rangeEvents: [CalendarEntry]
        let todayEvents: [CalendarEntry]
        let assignments: [CalendarEntry]
        let ahead: [CalendarEntry]
        if await timetable.available {
            let weekAhead = calendar.date(byAdding: .day, value: 8, to: today) ?? tomorrow
            async let fetchedRange = timetable.events(from: start, to: end)
            async let fetchedAssignments = timetable.upcomingHomework()
            async let fetchedAhead = timetable.events(from: tomorrow, to: weekAhead)
            if todayContained {
                rangeEvents = await fetchedRange
                todayEvents = rangeEvents.filter { $0.occurs(in: today..<tomorrow) }
            } else {
                async let fetchedToday = timetable.events(from: today, to: tomorrow)
                rangeEvents = await fetchedRange
                todayEvents = await fetchedToday
            }
            assignments = await fetchedAssignments
            ahead = await fetchedAhead
        } else {
            if todayContained {
                rangeEvents = await eventReader.events(from: start, to: end)
                todayEvents = rangeEvents.filter { $0.occurs(in: today..<tomorrow) }
            } else {
                async let fetchedRange = eventReader.events(from: start, to: end)
                async let fetchedToday = eventReader.events(from: today, to: tomorrow)
                rangeEvents = await fetchedRange
                todayEvents = await fetchedToday
            }
            assignments = []
            ahead = []
        }
        if let beforePublish { await beforePublish() }
        guard ticket == requestID, !previewMode, !Task.isCancelled else { return }
        indexedCalendarID = calendar.identifier
        indexedTimeZone = calendar.timeZone
        if monthEntries != rangeEvents {
            monthEntries = rangeEvents
            monthIndex = Self.buildDayIndex(rangeEvents, calendar: calendar)
        }
        // Today's full set is refreshed on every load, whatever range was
        // requested, so Home stays correct after the Schedule browses elsewhere.
        if fullTodayEntries != todayEvents {
            fullTodayEntries = todayEvents
            todayIndex = Self.buildDayIndex(todayEvents, calendar: calendar)
        }
        if homework != assignments { homework = assignments }
        if lookahead != ahead { lookahead = ahead }
        let compact = todayEvents.filter { !$0.isAllDay && $0.category != "canvas-homework" }
        if entries != compact { entries = compact }
        loadedRange = DateInterval(start: start, end: end)
        invalidateDayCaches()
        lastRefresh = Date()
        publishedGeneration = generation
    }

    /// Fills the service with sample events for offscreen design snapshots.
    func seedForPreview(_ items: [CalendarEntry], accessDenied denied: Bool = false,
                        isLoading loading: Bool = false, hasLoadedRange: Bool = true) {
        previewMode = true
        let calendar = Calendar.current
        let sorted = items.sorted { $0.start < $1.start }
        monthEntries = sorted
        entries = items
        fullTodayEntries = items
        indexedCalendarID = calendar.identifier
        indexedTimeZone = calendar.timeZone
        monthIndex = Self.buildDayIndex(sorted, calendar: calendar)
        todayIndex = Self.buildDayIndex(items, calendar: calendar)
        // Homework lives in its own published list (fed by the timetable source
        // at refresh time), so previews must seed it too or they show live data.
        homework = items.filter { $0.category == "canvas-homework" }
        loadedRange = hasLoadedRange ? DateInterval(start: .distantPast, end: .distantFuture) : nil
        invalidateDayCaches()
        accessGranted = !denied
        accessDenied = denied
        isLoading = loading
    }

    private func ensureAccess() async -> Bool {
        if previewMode { return true }
        await timetable.reloadIfNeeded()
        if await timetable.available {
            accessGranted = true
            accessDenied = false
            return true
        }
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            accessGranted = true
            accessDenied = false
            return true
        }
        let request: Task<Bool, Never>
        if let accessRequest {
            request = accessRequest
        } else {
            request = Task { (try? await store.requestFullAccessToEvents()) ?? false }
            accessRequest = request
        }
        let granted = await request.value
        accessRequest = nil
        accessGranted = granted
        accessDenied = !granted
        return granted
    }
}

enum NSColorHex {
    static func string(from color: CGColor) -> String? {
        guard let converted = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else { return nil }
        return String(
            format: "#%02X%02X%02X",
            Int(round(converted.redComponent * 255)),
            Int(round(converted.greenComponent * 255)),
            Int(round(converted.blueComponent * 255))
        )
    }
}


extension CalendarEntry {
    func occurs(in dayInterval: Range<Date>) -> Bool {
        start < dayInterval.upperBound && (end > dayInterval.lowerBound || start >= dayInterval.lowerBound)
    }

    func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        let startOfDay = calendar.startOfDay(for: day)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return false }
        return occurs(in: startOfDay..<nextDay)
    }

    /// "Home Learning Maths T1W8 [Grade 11 A Level Mathematics (Year 1)]"
    /// becomes ("Home Learning Maths T1W8", "Mathematics (Year 1)").
    var homeworkParts: (title: String, subject: String?) {
        guard title.hasSuffix("]"), let range = title.range(of: " [", options: .backwards) else {
            return (title, nil)
        }
        let name = String(title[..<range.lowerBound])
        var subject = String(title[range.upperBound...].dropLast())
        for prefix in ["Grade 11 A Level ", "Grade 11 ", "A Level "] {
            if subject.hasPrefix(prefix) { subject.removeFirst(prefix.count) }
        }
        return (name, subject.isEmpty ? nil : subject)
    }

    private static let assessmentKeywords = ["test", "tests", "exam", "exams", "quiz", "mock", "mocks"]

    /// Tests, exams and quizzes: a timetabled exam, or homework whose title
    /// names one ("Maths Cycle Test"). Practice for an assessment is not one.
    var isAssessment: Bool {
        if category == "exams" { return true }
        // Zero-allocation ASCII word scan over the title portion before " [...]".
        let titleSlice: Substring
        if title.hasSuffix("]"), let bracket = title.range(of: " [", options: .backwards) {
            titleSlice = title[..<bracket.lowerBound]
        } else {
            titleSlice = title[...]
        }
        let utf8 = titleSlice.utf8
        var idx = utf8.startIndex
        let end = utf8.endIndex
        @inline(__always)
        func isASCIILetter(_ b: UInt8) -> Bool {
            (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
        }
        while idx < end {
            while idx < end, !isASCIILetter(utf8[idx]) { utf8.formIndex(after: &idx) }
            let wordStart = idx
            while idx < end, isASCIILetter(utf8[idx]) { utf8.formIndex(after: &idx) }
            let len = utf8.distance(from: wordStart, to: idx)
            if len == 4 || len == 5 {
                if Self.matchesAssessmentWord(utf8, from: wordStart, length: len) {
                    return true
                }
            }
        }
        return false
    }

    private static func matchesAssessmentWord(
        _ utf8: Substring.UTF8View,
        from start: String.Index,
        length: Int
    ) -> Bool {
        @inline(__always)
        func lower(_ b: UInt8) -> UInt8 { (b >= 65 && b <= 90) ? (b &+ 32) : b }
        let i0 = start
        let i1 = utf8.index(after: i0)
        let i2 = utf8.index(after: i1)
        let i3 = utf8.index(after: i2)
        let c0 = lower(utf8[i0])
        let c1 = lower(utf8[i1])
        let c2 = lower(utf8[i2])
        let c3 = lower(utf8[i3])
        if length == 4 {
            // "test", "exam", "quiz", "mock"
            return (c0 == 116 && c1 == 101 && c2 == 115 && c3 == 116)
                || (c0 == 101 && c1 == 120 && c2 == 97 && c3 == 109)
                || (c0 == 113 && c1 == 117 && c2 == 105 && c3 == 122)
                || (c0 == 109 && c1 == 111 && c2 == 99 && c3 == 107)
        }
        let i4 = utf8.index(after: i3)
        let c4 = lower(utf8[i4])
        guard c4 == 115 else { return false } // trailing 's'
        // "tests", "exams", "mocks"
        return (c0 == 116 && c1 == 101 && c2 == 115 && c3 == 116)
            || (c0 == 101 && c1 == 120 && c2 == 97 && c3 == 109)
            || (c0 == 109 && c1 == 111 && c2 == 99 && c3 == 107)
    }

    /// A Canvas deadline, as opposed to something happening at a time. Canvas
    /// also files timetabled support lessons under homework; those aren't.
    var isHomeworkDeadline: Bool {
        category == "canvas-homework" && !TimetableSource.isSupportSession(title)
    }

    var scheduleCategory: ScheduleCategory {
        if isAssessment { return .test }
        if isHomeworkDeadline { return .homework }
        switch category {
        case "sch-break", "sch-lunch", "sch-free": return .breaks
        case nil: return .event
        default: return .lesson
        }
    }

    private static let classCodeSuffixRegex = try! NSRegularExpression(pattern: #"\s*\(\d{1,2}[A-Za-z]*/[^)]*\)\s*$"#)

    /// The title without the class code Canvas appends, "(11R/Geog-A/S)".
    var homeworkDisplayTitle: String {
        let title = homeworkParts.title
        guard title.contains("(") else { return title.trimmingCharacters(in: .whitespaces) }
        let nsRange = NSRange(location: 0, length: (title as NSString).length)
        return Self.classCodeSuffixRegex
            .stringByReplacingMatches(in: title, range: nsRange, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }

    var homeworkShortSubject: String? {
        homeworkParts.subject?.split(separator: " ").first.map(String.init)
    }
}

/// What a schedule entry is, in the order the day lists them.
enum ScheduleCategory: String, CaseIterable, Sendable {
    case test, homework, lesson, breaks, event

    var title: String {
        switch self {
        case .test: "Tests"
        case .homework: "Homework"
        case .lesson: "Lessons"
        case .breaks: "Breaks"
        case .event: "Events"
        }
    }
}

/// Keep synchronous EventKit queries and object traversal off the UI executor.
private actor EventKitReader {
    private let store = EKEventStore()

    func events(from start: Date, to end: Date) -> [CalendarEntry] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map { event in
            CalendarEntry(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                isAllDay: event.isAllDay, calendarName: event.calendar?.title ?? "",
                colorHex: event.calendar.flatMap { NSColorHex.string(from: $0.cgColor) },
                location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }
}
