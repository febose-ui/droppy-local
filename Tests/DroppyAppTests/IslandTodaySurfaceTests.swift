import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class IslandTodaySurfaceTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testMixedHomeworkUrgencyKeepsOverdueAndDueSoonVisible() {
        let segments = ScheduleHomeworkUrgency.segments(overdue: 2, dueSoon: 3)
        XCTAssertEqual(segments.map(\.kind), [.overdue, .dueSoon])
        XCTAssertEqual(segments.map(\.count), [2, 3])
        XCTAssertEqual(segments.map(\.icon), ["exclamationmark.circle.fill", "clock"])
        XCTAssertEqual(
            ScheduleHomeworkUrgency.accessibilityLabel(overdue: 2, dueSoon: 3),
            L10n.f("%lld overdue · %lld due soon, open Homework", 2, 3)
        )
    }

    func testSingleHomeworkUrgencyKeepsItsDistinctMeaning() {
        XCTAssertEqual(
            ScheduleHomeworkUrgency.segments(overdue: 2, dueSoon: 0).map(\.kind),
            [.overdue]
        )
        XCTAssertEqual(
            ScheduleHomeworkUrgency.segments(overdue: 0, dueSoon: 1).map(\.kind),
            [.dueSoon]
        )
        XCTAssertEqual(
            ScheduleHomeworkUrgency.accessibilityLabel(overdue: 2, dueSoon: 0),
            L10n.f("%lld overdue, open Homework", 2)
        )
        XCTAssertEqual(
            ScheduleHomeworkUrgency.accessibilityLabel(overdue: 0, dueSoon: 1),
            L10n.f("%lld due soon, open Homework", 1)
        )
        XCTAssertNil(ScheduleHomeworkUrgency.accessibilityLabel(overdue: 0, dueSoon: 0))
    }


    func testDayStepButtonsUsePlainArrowKeyShortcuts() throws {
        var directory = URL(fileURLWithPath: String(describing: #filePath)).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        let source = try String(contentsOf: directory.appendingPathComponent("Sources/DroppyApp/Views/IslandTodayView.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains(".keyboardShortcut(days < 0 ? .leftArrow : .rightArrow, modifiers: [])"))
    }

    func testDayNavigationTargetsStayComfortableAtCompactWidth() {
        XCTAssertGreaterThanOrEqual(ScheduleDayNavigationLayout.targetSize, 26)
        XCTAssertGreaterThanOrEqual(ScheduleDayNavigationLayout.spacing, 8)
        XCTAssertGreaterThanOrEqual(ScheduleDayNavigationLayout.returnTargetHeight, 24)
    }


    func testScheduleLoadStatePrioritisesPermissionRecoveryThenLoading() {
        XCTAssertEqual(
            ScheduleLoadState(accessDenied: true, isLoading: true, hasLoadedRange: false),
            .permissionDenied
        )
        XCTAssertEqual(
            ScheduleLoadState(accessDenied: false, isLoading: true, hasLoadedRange: true),
            .loading
        )
        XCTAssertEqual(
            ScheduleLoadState(accessDenied: false, isLoading: false, hasLoadedRange: false),
            .loading
        )
        XCTAssertEqual(
            ScheduleLoadState(accessDenied: false, isLoading: false, hasLoadedRange: true),
            .ready
        )
    }

    func testSeededSchedulePreviewIsReadyRatherThanStuckLoading() {
        let service = CalendarService()
        service.seedForPreview([])
        XCTAssertEqual(
            ScheduleLoadState(accessDenied: service.accessDenied,
                              isLoading: service.isLoading,
                              hasLoadedRange: service.loadedRange != nil),
            .ready
        )
    }

    func testPinnedSyntheticSurfaceRendersAtRealColumnWidth() throws {
        let calendar = Calendar.current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 20)))
        let start = calendar.startOfDay(for: now)
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
        }
        let entries = [
            CalendarEntry(id: "current", title: "A Level Mathematics — Pure Mathematics: Advanced Trigonometry, Functions and Modelling",
                          start: at(9, 40), end: at(10, 35), isAllDay: false, calendarName: "Synthetic School",
                          colorHex: "#8B5CF6", location: "Z2.10", category: "sch-maths"),
            CalendarEntry(id: "next", title: "A Level Computer Science — Data Structures, Algorithms and Advanced Programming Project",
                          start: at(10, 45), end: at(11, 35), isAllDay: false, calendarName: "Synthetic School",
                          colorHex: "#0A84FF", location: "Z2.09", category: "sch-computer-science"),
        ]
        let service = CalendarService()
        service.seedForPreview(entries)
        let store = DroppyStore(defaults: TestDefaults.make().defaults)
        let view = IslandTodayView(store: store, calendar: service, open: { _ in }, previewNow: now)
            .frame(width: ShelfMetrics.schoolWidth - ShelfMetrics.schoolInset * 2,
                   height: IslandPageMetrics.totalHeight)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.nsImage)
        XCTAssertEqual(image.size.width, ShelfMetrics.schoolWidth - ShelfMetrics.schoolInset * 2)
        XCTAssertEqual(image.size.height, IslandPageMetrics.totalHeight)
        XCTAssertEqual(service.nowAndNext(on: now, now: now).current?.id, "current")
        XCTAssertEqual(service.nowAndNext(on: now, now: now).next?.id, "next")
    }

    func testLocationSplitsRoomBadgeAndTeacherCleanly() {
        let full = IslandDayList.splitLocation("Z2.09 · Miss Gjorgjev")
        XCTAssertEqual(full.room, "Z2.09")
        XCTAssertEqual(full.detail, "Miss Gjorgjev")

        let roomOnly = IslandDayList.splitLocation("Lab 3")
        XCTAssertEqual(roomOnly.room, "Lab 3")
        XCTAssertNil(roomOnly.detail)

        let longDetail = IslandDayList.splitLocation("Main Sports Complex Auditorium")
        XCTAssertNil(longDetail.room)
        XCTAssertEqual(longDetail.detail, "Main Sports Complex Auditorium")
    }

    func testHexColorFastParserMatchesRGBAndRGBA() {
        let sixDigit = NSColor(Color(hex: "#FF8040")).usingColorSpace(.sRGB)!
        XCTAssertEqual(sixDigit.redComponent, 1.0, accuracy: 0.005)
        XCTAssertEqual(sixDigit.greenComponent, 128.0 / 255.0, accuracy: 0.005)
        XCTAssertEqual(sixDigit.blueComponent, 64.0 / 255.0, accuracy: 0.005)
        XCTAssertEqual(sixDigit.alphaComponent, 1.0, accuracy: 0.005)

        let eightDigit = NSColor(Color(hex: " 11223380 ")).usingColorSpace(.sRGB)!
        XCTAssertEqual(eightDigit.redComponent, 0x11 / 255.0, accuracy: 0.005)
        XCTAssertEqual(eightDigit.greenComponent, 0x22 / 255.0, accuracy: 0.005)
        XCTAssertEqual(eightDigit.blueComponent, 0x33 / 255.0, accuracy: 0.005)
        XCTAssertEqual(eightDigit.alphaComponent, 0x80 / 255.0, accuracy: 0.005)
    }

    func testCalendarDayIndexMatchesOccursAcrossSingleMultiDayAndMidnightBounds() throws {
        let calendar = Calendar.current
        let day1 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 0, minute: 0)))
        let day2 = calendar.date(byAdding: .day, value: 1, to: day1)!
        let day3 = calendar.date(byAdding: .day, value: 2, to: day1)!
        let day4 = calendar.date(byAdding: .day, value: 3, to: day1)!

        let midnightEnding = CalendarEntry(
            id: "midnight", title: "All Day Mon",
            start: day1, end: day2, isAllDay: true,
            calendarName: "School", colorHex: nil, location: nil
        )
        let multiDay = CalendarEntry(
            id: "multi", title: "Field Trip",
            start: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day1)!,
            end: calendar.date(bySettingHour: 15, minute: 0, second: 0, of: day3)!,
            isAllDay: false, calendarName: "School", colorHex: nil, location: nil
        )
        let timed = CalendarEntry(
            id: "timed", title: "Physics",
            start: calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day2)!,
            end: calendar.date(bySettingHour: 11, minute: 0, second: 0, of: day2)!,
            isAllDay: false, calendarName: "School", colorHex: nil, location: nil
        )

        let service = CalendarService()
        service.seedForPreview([timed, multiDay, midnightEnding])

        XCTAssertEqual(service.events(on: day1).map(\.id), ["midnight", "multi"])
        XCTAssertEqual(service.events(on: day2).map(\.id), ["multi", "timed"])
        XCTAssertEqual(service.events(on: day3).map(\.id), ["multi"])
        XCTAssertTrue(service.events(on: day4).isEmpty)
        XCTAssertTrue(service.hasEvents(on: day2))
        XCTAssertFalse(service.hasEvents(on: day4))
    }

    func testZeroAllocAssessmentDetectionMatchesExactWordsOnly() {
        let now = Date()
        func entry(_ title: String, category: String? = "canvas-homework") -> CalendarEntry {
            CalendarEntry(id: title, title: title, start: now, end: now.addingTimeInterval(3600),
                          isAllDay: false, calendarName: "School", colorHex: nil, location: nil, category: category)
        }
        XCTAssertTrue(entry("Maths Cycle Test [Grade 11 Maths]").isAssessment)
        XCTAssertTrue(entry("Unit 4 Quiz").isAssessment)
        XCTAssertTrue(entry("Mock Paper 1").isAssessment)
        XCTAssertTrue(entry("Summer EXAMS").isAssessment)
        XCTAssertTrue(entry("Physics", category: "exams").isAssessment)

        XCTAssertFalse(entry("Testing hypothesis worksheet").isAssessment)
        XCTAssertFalse(entry("Essay Contest Entry").isAssessment)
        XCTAssertFalse(entry("Revision sheet [Exam Prep]").isAssessment)
    }
}

extension IslandTodaySurfaceTests {
    /// The next-school-day preview's time gutter is 38pt at the default scale,
    /// sized for "11:30". At accessibility type that width wrapped the digits
    /// onto two lines ("11:3" / "0"), so it now scales with the type size.
    func testNextDayPreviewTimeGutterScalesWithType() {
        XCTAssertEqual(IslandDayList.lessonTimeColumnWidth(scale: 1.0), 38)
        XCTAssertEqual(IslandDayList.lessonTimeColumnWidth(scale: 1.47), 38 * 1.47, accuracy: 0.001)
        XCTAssertGreaterThan(IslandDayList.lessonTimeColumnWidth(scale: 1.47), 55)
    }
}

extension IslandTodaySurfaceTests {
    /// "Done for today" is three scaled lines in a box that used to be a fixed
    /// 44pt tall; at accessibility type it overflowed upward into the day
    /// navigation bar. It now grows with the type scale.
    func testDoneForTodayStripHeightScalesWithType() {
        XCTAssertEqual(IslandDayList.doneStripHeight(scale: 1.0), 44)
        XCTAssertEqual(IslandDayList.doneStripHeight(scale: 1.47), 44 * 1.47, accuracy: 0.001)
        XCTAssertGreaterThan(IslandDayList.doneStripHeight(scale: 1.47), 60)
    }
}
