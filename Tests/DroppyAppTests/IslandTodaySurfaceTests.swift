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
