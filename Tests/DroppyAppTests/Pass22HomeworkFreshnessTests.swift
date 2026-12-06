import XCTest
@testable import DroppyApp

/// Homework has to follow StudyEnhanced within seconds, not after a throttle:
/// the timetable source notices a written store by its file stamps and rereads
/// only then, and the calendar service lets that fresh read through its own
/// 20-second skip. Also the Schedule's look-ahead and the Notes grouping added
/// in the same pass.
final class Pass22HomeworkFreshnessTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories = []
        super.tearDown()
    }

    // MARK: Helpers

    private func run(_ sql: String, on database: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, sql]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    /// Creates the store with `items`, or replaces the timetable value in an existing one.
    @discardableResult
    private func write(_ items: [[String: Any]], to existing: URL? = nil) throws -> URL {
        let hex = try JSONSerialization.data(withJSONObject: items).map { String(format: "%02x", $0) }.joined()
        if let existing {
            try run("UPDATE ItemTable SET value = X'\(hex)' WHERE key = 'cadence_curated_schedule_v11';", on: existing)
            return existing
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyPass22-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        try run("CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');", on: database)
        return database
    }

    private func day(_ offset: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let start = Calendar.current.startOfDay(for: Date())
        return formatter.string(from: Calendar.current.date(byAdding: .day, value: offset, to: start)!)
    }

    private func homework(_ id: String, daysAhead: Int = 1) -> [String: Any] {
        ["id": id, "date": day(daysAhead), "startTime": "09:00", "endTime": "09:30",
         "category": "canvas-homework", "title": "Essay \(id) [Grade 11 A Level Geography]"]
    }

    private func lesson(_ id: String, daysAhead: Int, start: String = "08:40") -> [String: Any] {
        ["id": id, "date": day(daysAhead), "startTime": start, "endTime": "09:30",
         "category": "sch-maths", "title": "Maths \(id)"]
    }

    // MARK: Timetable source

    func testUntouchedStoreIsNotReread() async throws {
        let database = try write([homework("a")])
        let source = TimetableSource(storagePaths: [database.path], changedReloadGap: 0)
        await source.reloadIfNeeded()
        await source.reloadIfNeeded()
        await source.reloadIfNeeded(maxAge: 0)
        let reads = await source.readCount
        XCTAssertEqual(reads, 1, "statting the files is enough while nothing has been written")
    }

    func testChangedStoreIsRereadWithoutWaitingOutMaxAge() async throws {
        let database = try write([homework("a")])
        let source = TimetableSource(storagePaths: [database.path], changedReloadGap: 0)
        await source.reloadIfNeeded()
        var events = await source.events
        XCTAssertEqual(events.map(\.id), ["a"])

        try write([homework("a"), homework("b")], to: database)
        await source.reloadIfNeeded() // the default 20s maxAge: the change must beat it
        events = await source.events
        XCTAssertEqual(Set(events.map(\.id)), ["a", "b"])
        let reads = await source.readCount
        XCTAssertEqual(reads, 2)
        let generation = await source.generation
        XCTAssertEqual(generation, 2)
    }

    func testBurstOfWritesIsReadOnceWithinTheGap() async throws {
        let database = try write([homework("a")])
        let source = TimetableSource(storagePaths: [database.path], changedReloadGap: 60)
        await source.reloadIfNeeded()
        try write([homework("a"), homework("b")], to: database)
        await source.reloadIfNeeded()
        let reads = await source.readCount
        XCTAssertEqual(reads, 1, "a change inside the gap waits for it, so WebKit's burst is one read")
    }

    func testFailedReadRetriesAtOnceEvenThoughNothingMoved() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyPass22-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        try Data("not a sqlite file".utf8).write(to: database)
        let source = TimetableSource(storagePaths: [database.path], changedReloadGap: 0)
        await source.reloadIfNeeded()
        await source.reloadIfNeeded()
        let reads = await source.readCount
        XCTAssertEqual(reads, 2, "an unreadable store is retried; only a good read earns the long cache")
        let generation = await source.generation
        XCTAssertEqual(generation, 0)
    }

    // MARK: Calendar service

    @MainActor
    func testNewHomeworkShowsThroughTheRefreshThrottle() async throws {
        let database = try write([homework("a")])
        let service = CalendarService(timetable: TimetableSource(storagePaths: [database.path], changedReloadGap: 0))
        await service.refresh(weekContaining: Date())
        XCTAssertEqual(service.homework.map(\.id), ["a"])

        // Same range, well inside the 20s window that used to swallow this.
        try write([homework("a"), homework("b")], to: database)
        await service.refreshIfAuthorized()
        XCTAssertEqual(Set(service.homework.map(\.id)), ["a", "b"])
    }

    @MainActor
    func testUnchangedStoreStillSkipsTheReload() async throws {
        let database = try write([homework("a")])
        let source = TimetableSource(storagePaths: [database.path], changedReloadGap: 0)
        let service = CalendarService(timetable: source)
        await service.refresh(weekContaining: Date())
        await service.refreshIfAuthorized()
        await service.refreshIfAuthorized()
        let reads = await source.readCount
        XCTAssertEqual(reads, 1)
    }

    @MainActor
    func testNextSchoolDayFindsTomorrowWhileBrowsingAnotherWeek() async throws {
        let database = try write([lesson("tomorrow", daysAhead: 1)])
        let service = CalendarService(timetable: TimetableSource(storagePaths: [database.path], changedReloadGap: 0))
        let farAway = Calendar.current.date(byAdding: .day, value: 28, to: Date())!
        await service.refresh(weekContaining: farAway)
        XCTAssertTrue(service.monthEntries.isEmpty, "the browsed week holds nothing")

        let next = service.nextSchoolDay(after: Calendar.current.startOfDay(for: Date()))
        XCTAssertEqual(next?.entries.map(\.id), ["tomorrow"], "the look-ahead week answers instead")
        XCTAssertEqual(next.map { Calendar.current.startOfDay(for: $0.day) },
                       Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())))
    }

    func testDayNameSaysTomorrowThenTheWeekday() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let later = calendar.date(byAdding: .day, value: 3, to: today)!
        XCTAssertEqual(IslandDayList.dayName(tomorrow, relativeTo: today), L10n.s("Tomorrow"))
        XCTAssertEqual(IslandDayList.dayName(later, relativeTo: today), later.formatted(.dateTime.weekday(.wide)))
    }

    // MARK: Notes grouping

    private func note(_ text: String, due: Date?, hasTime: Bool = true, starred: Bool = false) -> IslandNote {
        IslandNote(text: text, isImportant: starred, dueAt: due, dueHasTime: hasTime)
    }

    func testPendingNotesSplitByWhenTheyAreDue() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 12))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let tonight = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now)!
        let friday = calendar.date(byAdding: .day, value: 5, to: now)!
        let notes = [
            note("late", due: yesterday),
            note("tonight", due: tonight),
            note("later", due: friday),
            note("someday", due: nil),
        ]
        let pending = NoteDue.ordered(notes, calendar: calendar).pending
        let groups = NoteDue.groups(pending, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.group), [.overdue, .today, .upcoming, .anytime])
        XCTAssertEqual(groups.map { $0.notes.map(\.text) }, [["late"], ["tonight"], ["later"], ["someday"]])
        XCTAssertEqual(groups.flatMap(\.notes).map(\.text), pending.map(\.text), "grouping never reorders")
    }

    func testEmptyGroupsAreLeftOutAndOneGroupStaysOne() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 12))!
        let plain = [note("a", due: nil), note("b", due: nil, starred: true)]
        let groups = NoteDue.groups(NoteDue.ordered(plain, calendar: calendar).pending, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.group), [.anytime])
        XCTAssertTrue(NoteDue.groups([], now: now, calendar: calendar).isEmpty)
    }

    func testDayOnlyDueTodayIsTodayNotOverdue() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 15))!
        let dayOnly = note("today", due: calendar.startOfDay(for: now), hasTime: false)
        XCTAssertEqual(NoteDue.group(dayOnly, now: now, calendar: calendar), .today)
    }
}
