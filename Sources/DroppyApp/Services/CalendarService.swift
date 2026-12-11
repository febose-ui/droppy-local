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
        let startOfDay = calendar.startOfDay(for: day)
        let now = Date()
        let usesFullToday = Self.usesFullToday(for: day, loadedRange: loadedRange, now: now, calendar: calendar)
        let key = DayEventsCacheKey(
            startOfDay: startOfDay,
            usesFullToday: usesFullToday,
            calendarIdentifier: calendar.identifier,
            timeZoneIdentifier: calendar.timeZone.identifier
        )
        if let cached = dayEventsCache[key] { return cached }
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return [] }
        let entriesSource = usesFullToday ? fullTodayEntries : monthEntries
        let sorted = entriesSource
            .filter { $0.occurs(startOfDay: startOfDay, nextDay: nextDay) }
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                return lhs.start < rhs.start
            }
        dayEventsCache[key] = sorted
        return sorted
    }

    /// Cached single-pass schedule grouping used by `CalendarService+Island`.
    func cachedScheduleGroups(on day: Date, build: ([CalendarEntry]) -> [(category: ScheduleCategory, entries: [CalendarEntry])]) -> [(category: ScheduleCategory, entries: [CalendarEntry])] {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: day)
        let usesFullToday = Self.usesFullToday(for: day, loadedRange: loadedRange, now: Date(), calendar: calendar)
        let key = DayEventsCacheKey(
            startOfDay: startOfDay,
            usesFullToday: usesFullToday,
            calendarIdentifier: calendar.identifier,
            timeZoneIdentifier: calendar.timeZone.identifier
        )
        if let cached = dayScheduleGroupsCache[key] { return cached }
        let built = build(events(on: day))
        dayScheduleGroupsCache[key] = built
        return built
    }

    /// Home asks for today even while the Schedule is showing a different week.
    /// In that case the browsed range (`monthEntries`) cannot answer: fall back
    /// to today's own snapshot, which every load refreshes regardless of range.
    private static func usesFullToday(for day: Date, loadedRange: DateInterval?, now: Date, calendar: Calendar) -> Bool {
        guard calendar.isDate(day, inSameDayAs: now),
              let range = loadedRange, now < range.start || now >= range.end else { return false }
        return true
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
        let startOfDay = calendar.startOfDay(for: day)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return false }
        return monthEntries.contains { $0.occurs(startOfDay: startOfDay, nextDay: nextDay) }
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
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        let rangeEvents: [CalendarEntry]
        let todayEvents: [CalendarEntry]
        let assignments: [CalendarEntry]
        let ahead: [CalendarEntry]
        if await timetable.available {
            rangeEvents = await timetable.events(from: start, to: end)
            todayEvents = await timetable.events(from: today, to: tomorrow)
            assignments = await timetable.upcomingHomework()
            let weekAhead = Calendar.current.date(byAdding: .day, value: 8, to: today) ?? tomorrow
            ahead = await timetable.events(from: tomorrow, to: weekAhead)
        } else {
            rangeEvents = await eventReader.events(from: start, to: end)
            todayEvents = await eventReader.events(from: today, to: tomorrow)
            assignments = []
            ahead = []
        }
        if let beforePublish { await beforePublish() }
        guard ticket == requestID, !previewMode, !Task.isCancelled else { return }
        if monthEntries != rangeEvents { monthEntries = rangeEvents }
        // Today's full set is refreshed on every load, whatever range was
        // requested, so Home stays correct after the Schedule browses elsewhere.
        if fullTodayEntries != todayEvents { fullTodayEntries = todayEvents }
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
        monthEntries = items.sorted { $0.start < $1.start }
        entries = items
        fullTodayEntries = items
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
    func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        let startOfDay = calendar.startOfDay(for: day)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return false }
        return occurs(startOfDay: startOfDay, nextDay: nextDay)
    }

    func occurs(startOfDay: Date, nextDay: Date) -> Bool {
        start < nextDay && (end > startOfDay || start >= startOfDay)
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
        let words = homeworkParts.title.split { !$0.isLetter }
        return words.contains { word in
            Self.assessmentKeywords.contains { word.caseInsensitiveCompare($0) == .orderedSame }
        }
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
