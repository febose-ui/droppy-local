import XCTest
@testable import DroppyApp

/// Home's greeting and its "Later today" list.
@MainActor
final class HomeOverviewTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: hour, minute: minute))!
    }

    func testGreetingFollowsTheTimeOfDay() {
        XCTAssertEqual(IslandMusicPanel.greeting(at: at(8), calendar: calendar), "Good morning")
        XCTAssertEqual(IslandMusicPanel.greeting(at: at(12), calendar: calendar), "Good afternoon")
        XCTAssertEqual(IslandMusicPanel.greeting(at: at(17, 59), calendar: calendar), "Good afternoon")
        XCTAssertEqual(IslandMusicPanel.greeting(at: at(18), calendar: calendar), "Good evening")
        XCTAssertEqual(IslandMusicPanel.greeting(at: at(2), calendar: calendar), "Good evening", "small hours read as evening")
    }

    func testLaterTodayKeepsTimedEntriesStillToFinish() {
        func entry(_ id: String, _ start: Int, _ end: Int, category: String? = nil, allDay: Bool = false) -> CalendarEntry {
            CalendarEntry(id: id, title: id, start: at(start), end: at(end), isAllDay: allDay, calendarName: "School",
                          colorHex: nil, location: nil, category: category)
        }
        let entries = [
            entry("later", 14, 15),
            entry("over", 8, 9),
            entry("now", 10, 12),
            entry("tutor", 13, 14, category: "sch-tutor-time"),
            entry("deadline", 11, 11, category: "canvas-homework"),
            entry("holiday", 0, 23, allDay: true),
        ]
        XCTAssertEqual(HomeAgenda.remaining(entries, now: at(11)).map(\.id), ["now", "later"])
        XCTAssertTrue(HomeAgenda.remaining(entries, now: at(16)).isEmpty, "nothing left after the last one")
    }

    /// Regression: an empty agenda used to draw one small line at the top and
    /// leave the fixed-height lower half of Home as a featureless void. The
    /// empty state is now a quiet surface filling that area, so the negative
    /// space reads as intentional instead of missing content.
    func testEmptyAgendaFillsItsAllottedArea() throws {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var source = ""
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("Sources/DroppyApp/Views/IslandHomeOverview.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                source = try String(contentsOf: candidate, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(source.isEmpty, "IslandHomeOverview source not found")
        guard let emptyRange = source.range(of: "if left.isEmpty") else {
            XCTFail("empty agenda branch missing")
            return
        }
        let branch = String(source[emptyRange.lowerBound...].prefix(1300))
        XCTAssertTrue(branch.contains(".frame(maxWidth: .infinity, maxHeight: .infinity)"),
                      "the empty state must fill the fixed-height area")
        XCTAssertTrue(branch.contains("checkmark.circle.fill"),
                      "the filled area needs a clear quiet-state affordance")
        XCTAssertLessThan(branch.range(of: ".frame(maxWidth: .infinity, maxHeight: .infinity)")!.lowerBound,
                          branch.range(of: ".background(Color.white.opacity(0.035)")!.lowerBound,
                          "the frame must expand before the background is drawn")
    }
}
