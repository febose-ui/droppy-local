import XCTest
@testable import DroppyApp

/// Pass 5: the Homework page's sorting, buckets, quick add and local tasks,
/// and Schedule's Now / Next.
@MainActor
final class HomeworkScheduleTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }

    /// Wednesday 11 Nov 2026, 10:00 London.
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

    func testHeaderSubtitleDropsDuplicatedCountsWhenOverduePillIsShown() {
        XCTAssertEqual(
            HomeworkBoard.headerSubtitle(pending: 10, overdue: 9, done: 0),
            L10n.f("%lld to do", 10)
        )
        XCTAssertEqual(
            HomeworkBoard.headerSubtitle(pending: 3, overdue: 0, done: 2),
            L10n.f("%lld to do", 3) + " \u{00B7} " + L10n.f("%lld done", 2)
        )
    }

    func testBucketsSplitOverdueTodayTomorrowWeekAndLater() {
        let now = wednesday
        XCTAssertEqual(HomeworkBoard.bucket(at(0, 9), now: now, calendar: cal), .overdue)
        XCTAssertEqual(HomeworkBoard.bucket(at(-2, 17), now: now, calendar: cal), .overdue)
        XCTAssertEqual(HomeworkBoard.bucket(at(0, 17), now: now, calendar: cal), .today)
        XCTAssertEqual(HomeworkBoard.bucket(at(1, 9), now: now, calendar: cal), .tomorrow)
        XCTAssertEqual(HomeworkBoard.bucket(at(6, 23), now: now, calendar: cal), .thisWeek)
        XCTAssertEqual(HomeworkBoard.bucket(at(7, 9), now: now, calendar: cal), .later)
    }

    func testGroupsAreSoonestFirstAndCountThisWeekIncludesOverdue() {
        let items = [homework("later", at(9, 17)), homework("tomorrow", at(1, 17)),
                     homework("late", at(-1, 17)), homework("today", at(0, 16)), homework("fri", at(2, 17))]
        let groups = HomeworkBoard.groups(items, now: wednesday, calendar: cal)
        XCTAssertEqual(groups.map(\.bucket), [.overdue, .today, .tomorrow, .thisWeek, .later])
        XCTAssertEqual(groups.flatMap(\.items).map(\.id), ["late", "today", "tomorrow", "fri", "later"])
        XCTAssertEqual(HomeworkBoard.dueThisWeek(items, now: wednesday, calendar: cal), 4)
        XCTAssertEqual(HomeworkBoard.overdueCount(items, now: wednesday), 1)
    }

    /// Schedule's header pill: this morning's 8:30 deadline is overdue by the
    /// evening, never "due soon"; due soon runs to the end of tomorrow.
    func testDueSoonLeavesOverdueWorkOut() {
        let items = [homework("morning", at(0, 8, 30)), homework("late", at(-1, 17)),
                     homework("tonight", at(0, 17)), homework("tomorrow", at(1, 23, 59)),
                     homework("fri", at(2, 9))]
        XCTAssertEqual(HomeworkBoard.dueSoonCount(items, now: wednesday, calendar: cal), 2)
        XCTAssertEqual(HomeworkBoard.overdueCount(items, now: wednesday), 2)
        let evening = at(0, 20, 47)
        XCTAssertEqual(HomeworkBoard.dueSoonCount(items, now: evening, calendar: cal), 1)
        XCTAssertEqual(HomeworkBoard.overdueCount(items, now: evening), 3)
    }

    func testQuickAddReadsDayWordAndSubjectTag() throws {
        let fri = try XCTUnwrap(HomeworkBoard.parseQuickAdd("Essay plan fri #Geography", now: wednesday, calendar: cal))
        XCTAssertEqual(fri.title, "Essay plan")
        XCTAssertEqual(fri.subject, "Geography")
        XCTAssertEqual(fri.due, at(2, 17))

        let plain = try XCTUnwrap(HomeworkBoard.parseQuickAdd("Read chapter 4", now: wednesday, calendar: cal))
        XCTAssertEqual(plain.due, at(1, 17), "no day word means tomorrow")
        XCTAssertNil(plain.subject)

        // Today's own weekday is today, not next week.
        let wed = try XCTUnwrap(HomeworkBoard.parseQuickAdd("Quiz prep Wednesday", now: wednesday, calendar: cal))
        XCTAssertEqual(wed.due, at(0, 17))

        // Past 17:00 the task is due at 23:59 instead of already overdue.
        let evening = at(0, 19)
        let tonight = try XCTUnwrap(HomeworkBoard.parseQuickAdd("tonight Past_paper #Computer_Science", now: evening, calendar: cal))
        XCTAssertEqual(tonight.due, at(0, 23, 59))
        XCTAssertEqual(tonight.subject, "Computer Science")

        XCTAssertNil(HomeworkBoard.parseQuickAdd("  tomorrow #Maths ", now: wednesday, calendar: cal), "no title")
    }

    func testSubjectColoursDontCrossMatch() {
        XCTAssertEqual(HomeworkBoard.colorHex(forSubject: "Physics"), "#64D2FF")
        XCTAssertEqual(HomeworkBoard.colorHex(forSubject: "Computer Science"), "#0A84FF")
        XCTAssertEqual(HomeworkBoard.colorHex(forSubject: "Politics"), "#FF9F0A")
    }

    func testLocalTasksPersistMergeAndDeleteWithTheirTick() throws {
        let defaults = TestDefaults.make().defaults
        let store = DroppyStore(defaults: defaults)
        let task = try XCTUnwrap(store.addLocalTask(from: "Lab write-up mon #Biology", now: wednesday))
        let canvas = homework("canvas", at(1, 17))

        let merged = store.allHomework([canvas])
        XCTAssertEqual(merged.map(\.id), ["canvas", "local-\(task.id.uuidString)"])
        let local = merged[1]
        XCTAssertTrue(HomeworkBoard.isLocal(local))
        XCTAssertEqual(local.homeworkDisplayTitle, "Lab write-up")
        XCTAssertEqual(local.homeworkParts.subject, "Biology")
        XCTAssertTrue(local.isHomeworkDeadline)

        store.toggleHomeworkDone(local)
        let reloaded = DroppyStore(defaults: defaults)
        XCTAssertEqual(reloaded.localTasks, [task])
        XCTAssertTrue(reloaded.isDone(local))

        reloaded.removeLocalTask(local)
        XCTAssertTrue(reloaded.localTasks.isEmpty)
        XCTAssertFalse(reloaded.isDone(local))
        reloaded.removeLocalTask(canvas) // Canvas work can't be deleted
        XCTAssertEqual(DroppyStore(defaults: defaults).localTasks, [])
    }

    func testNowAndNextSkipDeadlinesAndAllDayEvents() {
        // Noon, so nothing here crosses midnight whenever the suite runs.
        let day = Calendar.current.startOfDay(for: Date())
        let now = day.addingTimeInterval(12 * 3600)
        func event(_ id: String, _ start: TimeInterval, _ end: TimeInterval, allDay: Bool = false, category: String? = "sch-lesson") -> CalendarEntry {
            CalendarEntry(id: id, title: id, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end),
                          isAllDay: allDay, calendarName: "School", colorHex: nil, location: "R4", category: category)
        }
        let service = CalendarService()
        service.seedForPreview([
            event("ended", -7200, -3600),
            event("maths", -600, 1200),
            event("deadline", 300, 300, category: "canvas-homework"),
            event("geog", 1800, 4800),
            CalendarEntry(id: "trip", title: "trip", start: day, end: day.addingTimeInterval(86_400), isAllDay: true,
                          calendarName: "School", colorHex: nil, location: nil, category: nil),
        ])
        let slots = service.nowAndNext(on: now, now: now)
        XCTAssertEqual(slots.current?.id, "maths")
        XCTAssertEqual(slots.next?.id, "geog")
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        XCTAssertNil(service.nowAndNext(on: tomorrow, now: now).current)
    }

    func testTimeLeftLabels() {
        XCTAssertEqual(islandTimeLeft(20), "1m")
        XCTAssertEqual(islandTimeLeft(0), "<1m")
        XCTAssertEqual(islandTimeLeft(23 * 60), "23m")
        XCTAssertEqual(islandTimeLeft(65 * 60), "1h 5m")
        XCTAssertEqual(islandTimeLeft(120 * 60), "2h")
        for invalid in [-10.0, -.infinity, .infinity, .nan] {
            XCTAssertEqual(islandTimeLeft(invalid), "<1m")
            XCTAssertEqual(islandClock(invalid), "0:00")
        }
        XCTAssertEqual(islandClock(125), "2:05")
        XCTAssertFalse(islandTimeLeft(1e20).isEmpty)
        XCTAssertFalse(islandClock(1e20).isEmpty)
    }

    func testScheduleAndHomeworkQueryThroughput() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var month: [CalendarEntry] = []
        for dayOffset in -10..<20 {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: today)!
            for lesson in 0..<8 {
                let start = calendar.date(bySettingHour: 8 + lesson, minute: 0, second: 0, of: day)!
                let end = calendar.date(bySettingHour: 8 + lesson, minute: 50, second: 0, of: day)!
                month.append(CalendarEntry(
                    id: "e-\(dayOffset)-\(lesson)",
                    title: "Lesson \(lesson) [Mathematics]",
                    start: start,
                    end: end,
                    isAllDay: false,
                    calendarName: "School",
                    colorHex: "#3B82F6",
                    location: "Room \(lesson)",
                    category: lesson == 3 ? "sch-break" : "sch-maths"
                ))
            }
            month.append(CalendarEntry(
                id: "hw-\(dayOffset)",
                title: "Practice sheet \(dayOffset) [Physics]",
                start: calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day)!,
                end: calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day)!,
                isAllDay: false,
                calendarName: "School",
                colorHex: nil,
                location: nil,
                category: "canvas-homework"
            ))
        }
        let service = CalendarService()
        service.seedForPreview(month)
        let store = DroppyStore(defaults: TestDefaults.make().defaults)
        for idx in 0..<10 {
            _ = store.addLocalTask(from: "Task \(idx) tomorrow #Maths", now: today)
        }
        let canvasHW = month.filter { $0.category == "canvas-homework" }
        let noon = calendar.date(bySettingHour: 12, minute: 15, second: 0, of: today)!

        var totalRows = 0
        let scheduleMs = PerfBudget.measureMinWallMs {
            totalRows = 0
            for _ in 0..<200 {
                let groups = service.scheduleGroups(on: today)
                let slots = service.nowAndNext(on: today, now: noon)
                totalRows += groups.reduce(0) { $0 + $1.entries.count } + (slots.current != nil ? 1 : 0)
            }
        }
        var hwCount = 0
        let homeworkMs = PerfBudget.measureMinWallMs {
            hwCount = 0
            for _ in 0..<200 {
                hwCount += store.allHomework(canvasHW).count
            }
        }
        print(String(format: "SCHEDULE_HOMEWORK_BENCH schedule200_ms=%.2f homework200_ms=%.2f rows=%d hw=%d",
                     scheduleMs, homeworkMs, totalRows, hwCount))
        XCTAssertGreaterThan(totalRows, 0)
        XCTAssertGreaterThan(hwCount, 0)
    }
}
