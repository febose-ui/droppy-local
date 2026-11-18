import Foundation
import XCTest
@testable import DroppyApp

/// F3 (2026-11-18): the Homework "Tonight" filter and due-soon row treatment.
/// Fixed calendar fixtures with an injected `now` pin the midnight boundaries,
/// the filter's pure behaviour and the fact that no existing count moves.
@MainActor
final class HomeworkTonightTests: XCTestCase {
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

    /// Overdue is always in; 23:59 today is in; the start of tomorrow (exact
    /// midnight), 00:01 tomorrow and anything later are out. Soonest first.
    func testTonightMembershipAtMidnight2359OverdueAndFuture() {
        let items = [
            homework("fri", at(2, 17)),          // far future — out
            homework("late", at(0, 23, 59)),     // 23:59 today — in
            homework("after", at(1, 0, 1)),      // tomorrow 00:01 — out
            homework("old", at(-1, 17)),         // overdue — in
            homework("midnight", at(1, 0)),      // start of tomorrow — out
            homework("now", wednesday),           // due right now — in
            homework("morning", at(0, 9)),       // overdue earlier today — in
        ]
        XCTAssertEqual(
            HomeworkBoard.tonight(items, now: wednesday, calendar: cal).map(\.id),
            ["old", "morning", "now", "late"]
        )
    }

    /// Same sort contract as `sorted`: by due date, then title for ties.
    func testTonightIsSoonestFirstWithStableTitleTies() {
        let items = [
            homework("zebra", at(0, 17)),
            homework("early", at(0, 12)),
            homework("alpha", at(0, 17)),
        ]
        XCTAssertEqual(
            HomeworkBoard.tonight(items, now: wednesday, calendar: cal).map(\.id),
            ["early", "alpha", "zebra"]
        )
    }

    /// The chip is a pure switch over the same pending list: off shows all, on
    /// shows exactly the tonight set, a second tap restores the full list.
    func testVisiblePendingFollowsTheChipSelection() {
        let items = [
            homework("old", at(-1, 17)), homework("today", at(0, 17)), homework("fri", at(2, 17)),
        ]
        let off = HomeworkBoard.visiblePending(items, tonightOnly: false, now: wednesday, calendar: cal)
        XCTAssertEqual(off.map(\.id), items.map(\.id), "filter off leaves the full list in place")

        let on = HomeworkBoard.visiblePending(items, tonightOnly: true, now: wednesday, calendar: cal)
        XCTAssertEqual(on.map(\.id), ["old", "today"], "filter on shows the tonight set")

        let offAgain = HomeworkBoard.visiblePending(items, tonightOnly: false, now: wednesday, calendar: cal)
        XCTAssertEqual(offAgain.map(\.id), items.map(\.id), "a second tap restores every group")
    }

    /// Due soon is a strict 24-hour forward window that excludes overdue work.
    func testDueSoonBoundaryAt24HoursAndOverdueExclusion() {
        XCTAssertTrue(HomeworkBoard.isDueSoon(due: wednesday.addingTimeInterval(23 * 3600 + 59 * 60 + 59), now: wednesday),
                      "23:59:59 from now is due soon")
        XCTAssertTrue(HomeworkBoard.isDueSoon(due: wednesday.addingTimeInterval(24 * 3600), now: wednesday),
                      "exactly 24 hours is still within the window")
        XCTAssertFalse(HomeworkBoard.isDueSoon(due: wednesday.addingTimeInterval(24 * 3600 + 1), now: wednesday),
                       "24:00:01 is past the window")
        XCTAssertTrue(HomeworkBoard.isDueSoon(due: wednesday, now: wednesday), "due right now counts")
        XCTAssertFalse(HomeworkBoard.isDueSoon(due: at(-1, 17), now: wednesday), "overdue keeps its red treatment")
        XCTAssertFalse(HomeworkBoard.isDueSoon(due: at(2, 17), now: wednesday), "far-off work stays plain")
    }

    /// The pill (dueThisWeek), Schedule header (overdue/dueSoon) and Home
    /// (groups().overdue) must be untouched by the page's filter being on.
    func testFilterLeavesPillHeaderAndHomeCountsUnchanged() {
        let items = [
            homework("old", at(-1, 17)), homework("early", at(0, 8)), homework("late", at(0, 17)),
            homework("tmr", at(1, 23, 59)), homework("fri", at(2, 17)), homework("far", at(9, 17)),
        ]
        let overdue = HomeworkBoard.overdueCount(items, now: wednesday)
        let soon = HomeworkBoard.dueSoonCount(items, now: wednesday, calendar: cal)
        let week = HomeworkBoard.dueThisWeek(items, now: wednesday, calendar: cal)
        let homeOverdue = HomeworkBoard.groups(items, now: wednesday, calendar: cal)
            .first { $0.bucket == .overdue }?.items.count ?? 0

        XCTAssertEqual(overdue, 2)
        XCTAssertEqual(soon, 2)
        XCTAssertEqual(week, 5)
        XCTAssertEqual(homeOverdue, overdue)

        // Toggling the view's filter never touches the arrays those counts read.
        _ = HomeworkBoard.visiblePending(items, tonightOnly: true, now: wednesday, calendar: cal)
        XCTAssertEqual(HomeworkBoard.overdueCount(items, now: wednesday), overdue)
        XCTAssertEqual(HomeworkBoard.dueSoonCount(items, now: wednesday, calendar: cal), soon)
        XCTAssertEqual(HomeworkBoard.dueThisWeek(items, now: wednesday, calendar: cal), week)
        XCTAssertEqual(
            HomeworkBoard.groups(items, now: wednesday, calendar: cal)
                .first { $0.bucket == .overdue }?.items.count ?? 0,
            homeOverdue
        )
    }
}
