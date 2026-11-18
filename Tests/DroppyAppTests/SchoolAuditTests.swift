import Foundation
import XCTest
@testable import DroppyApp

/// 2026-11-18 audit: school-area leads that were flagged as unconfirmed. Each
/// test pins the behaviour that source review established as correct, so a
/// future change cannot silently turn one of these leads into a real defect.
/// No existing test is skipped, deleted or loosened here.
@MainActor
final class SchoolAuditTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() async throws {
        TestDefaults.removeAll()
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories.removeAll()
        try await super.tearDown()
    }

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }

    private var wednesday: Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 10))!
    }

    private func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: wednesday))!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func homework(_ id: String, _ due: Date) -> CalendarEntry {
        CalendarEntry(id: id, title: "\(id) [Geography]", start: due, end: due, isAllDay: false,
                      calendarName: "School", colorHex: nil, location: nil, category: "canvas-homework")
    }

    /// Exact midnight boundaries: a deadline at 00:00 belongs to the calendar
    /// day it opens, never to the day before, and day 6 is the last "this week".
    func testBucketBoundariesAtExactMidnight() {
        XCTAssertEqual(HomeworkBoard.bucket(at(0, 0), now: wednesday, calendar: cal), .overdue,
                       "midnight today is already past by 10:00")
        XCTAssertEqual(HomeworkBoard.bucket(at(1, 0), now: wednesday, calendar: cal), .tomorrow)
        XCTAssertEqual(HomeworkBoard.bucket(at(2, 0), now: wednesday, calendar: cal), .thisWeek)
        XCTAssertEqual(HomeworkBoard.bucket(at(6, 0), now: wednesday, calendar: cal), .thisWeek)
        XCTAssertEqual(HomeworkBoard.bucket(at(7, 0), now: wednesday, calendar: cal), .later)
    }

    /// The pill (dueThisWeek), Schedule header (overdue/dueSoon) and Home
    /// (groups().overdue) must partition the same pending list without gaps or
    /// double counts at the boundaries.
    func testPageHeaderPillAndHomeCountsStayConsistent() {
        let items = [homework("old", at(-1, 17)), homework("early", at(0, 8)),
                     homework("late", at(0, 17)), homework("tmr", at(1, 23, 59)),
                     homework("fri", at(2, 17)), homework("far", at(9, 17))]
        let overdue = HomeworkBoard.overdueCount(items, now: wednesday)
        let soon = HomeworkBoard.dueSoonCount(items, now: wednesday, calendar: cal)
        let week = HomeworkBoard.dueThisWeek(items, now: wednesday, calendar: cal)
        let homeOverdue = HomeworkBoard.groups(items, now: wednesday, calendar: cal)
            .first { $0.bucket == .overdue }?.items.count ?? 0

        XCTAssertEqual(overdue, 2)
        XCTAssertEqual(soon, 2, "today and tomorrow still to come")
        XCTAssertEqual(week, 5, "overdue + today + tomorrow + this week")
        XCTAssertEqual(homeOverdue, overdue, "Home's group count is the header's overdue count")
        XCTAssertEqual(week, overdue + soon + 1, "the only remaining bucket item is Friday")
    }

    /// Now / Next must also ignore Tutor Time registration (the existing test
    /// covers deadlines, all-day and ended entries, but not the tutor category).
    func testNowAndNextSkipsTutorTimeAsWellAsDeadlinesAndAllDayEvents() {
        let day = Calendar.current.startOfDay(for: Date())
        let now = day.addingTimeInterval(12 * 3600)
        func event(_ id: String, _ start: TimeInterval, _ end: TimeInterval, category: String? = "sch-lesson") -> CalendarEntry {
            CalendarEntry(id: id, title: id, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end),
                          isAllDay: false, calendarName: "School", colorHex: nil, location: nil, category: category)
        }
        let service = CalendarService()
        service.seedForPreview([
            event("maths", -600, 1200),
            event("tutor", -300, 600, category: "sch-tutor-time"),
            event("deadline", 300, 300, category: "canvas-homework"),
            event("geog", 1800, 4800),
        ])
        let slots = service.nowAndNext(on: now, now: now)
        XCTAssertEqual(slots.current?.id, "maths")
        XCTAssertEqual(slots.next?.id, "geog")
    }

    /// A second day word and the "tonight" 23:59 fallback are documented quick
    /// add behaviour, not bugs; keep them pinned.
    func testQuickAddKeepsASecondDayWordAndUsesDocumentedTonightFallback() {
        let twoDays = try? XCTUnwrap(HomeworkBoard.parseQuickAdd("Read notes tomorrow fri #Geography", now: wednesday, calendar: cal))
        XCTAssertEqual(twoDays?.title, "Read notes fri", "the first day word wins; the second stays in the title")
        XCTAssertEqual(twoDays?.due, at(1, 17))

        let tonight = try? XCTUnwrap(HomeworkBoard.parseQuickAdd("Past paper tonight", now: at(0, 19), calendar: cal))
        XCTAssertEqual(tonight?.due, at(0, 23, 59))
    }

    /// A malformed stored value must leave the timetable unavailable with no
    /// entries, rather than crashing or publishing partial data.
    func testMalformedTimetableJSONFallsBackCleanly() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppySchoolAudit-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        let malformed = "{not json"
        let hex = malformed.data(using: .utf16LittleEndian)!.map { String(format: "%02x", $0) }.joined()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [
            database.path,
            "CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');",
        ]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let source = TimetableSource(storagePaths: [database.path])
        let events = await source.events(from: .distantPast, to: .distantFuture)
        let available = await source.available
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(available)
    }

    /// Notes due on a lesson-free day are shown in full order by the Schedule
    /// page model; the three-row visual cap is applied only by the view.
    func testNotesDueKeepsEveryDueNoteInOrderOnALessonFreeDay() {
        let today = cal.startOfDay(for: wednesday)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let notes = [
            IslandNote(text: "later", dueAt: cal.date(bySettingHour: 14, minute: 0, second: 0, of: tomorrow)!),
            IslandNote(text: "overdue", dueAt: cal.date(bySettingHour: 9, minute: 0, second: 0, of: today)!),
            IslandNote(text: "soon", dueAt: cal.date(bySettingHour: 16, minute: 0, second: 0, of: today)!),
            IslandNote(text: "no due date"),
        ]
        let todayDue = IslandDayList.notesDue(notes, on: today, now: at(0, 10), calendar: cal)
        XCTAssertEqual(todayDue.map(\.text), ["overdue", "soon"], "overdue and due-today notes, soonest first")

        let tomorrowDue = IslandDayList.notesDue(notes, on: tomorrow, now: at(0, 10), calendar: cal)
        XCTAssertEqual(tomorrowDue.map(\.text), ["later"], "overdue notes do not leak into a future day")
    }
}
