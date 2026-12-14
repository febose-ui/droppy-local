import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderTodayScheduleFixtures(store: DroppyStore, to url: URL) {
        let calendar = Calendar.current
        guard let fixedNow = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 20)) else { return }
        let firstDay = calendar.startOfDay(for: fixedNow)

        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let dayStart = calendar.date(byAdding: .day, value: day, to: firstDay) ?? firstDay
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart) ?? dayStart
        }

        func lesson(_ id: String, _ title: String, day: Int = 0, start: (Int, Int), end: (Int, Int),
                    category: String, color: String, location: String? = nil) -> CalendarEntry {
            CalendarEntry(
                id: id, title: title,
                start: date(day, start.0, start.1), end: date(day, end.0, end.1),
                isAllDay: false, calendarName: "Synthetic School", colorHex: color,
                location: location, category: category
            )
        }

        func homework(_ id: String, _ title: String, subject: String, day: Int, _ hour: Int, _ minute: Int = 0) -> CalendarEntry {
            let due = date(day, hour, minute)
            return CalendarEntry(
                id: id, title: "\(title) [Grade 11 A Level \(subject)]",
                start: due, end: due,
                isAllDay: false, calendarName: "Synthetic School", colorHex: "#FF9F0A",
                location: nil, category: "canvas-homework"
            )
        }

        let longLessons = [
            lesson("fixture-physics", "Physics — Practical Investigation of Electric Potential, Capacitance and Circuits",
                   start: (8, 30), end: (9, 30), category: "sch-physics", color: "#FF453A", location: "Lab 3"),
            lesson("fixture-current", "A Level Mathematics — Pure Mathematics: Advanced Trigonometry, Functions and Modelling",
                   start: (9, 40), end: (10, 35), category: "sch-maths", color: "#8B5CF6", location: "Z2.10"),
            lesson("fixture-next", "A Level Computer Science — Data Structures, Algorithms and Advanced Programming Project",
                   start: (10, 45), end: (11, 35), category: "sch-computer-science", color: "#0A84FF", location: "Z2.09"),
            lesson("fixture-lunch", "Lunch", start: (12, 30), end: (13, 15), category: "sch-lunch", color: "#FF2D92"),
            lesson("fixture-geography", "Geography — Globalisation, Regeneration and Changing Places Fieldwork",
                   start: (14, 45), end: (15, 45), category: "sch-geography", color: "#32D74B", location: "Z2.04"),
        ]

        let mixedHomework = [
            homework("fixture-overdue-1", "Rivers essay final draft", subject: "Geography", day: 0, 8, 15),
            homework("fixture-overdue-2", "Trigonometry corrections", subject: "Mathematics (Year 1)", day: 0, 9, 50),
            homework("fixture-soon-1", "Programming project milestone", subject: "Computer Science", day: 0, 16, 30),
            homework("fixture-soon-2", "Case study comparison", subject: "Geography", day: 1, 9, 0),
            homework("fixture-soon-3", "Past paper timed section", subject: "Mathematics (Year 1)", day: 1, 17, 0),
        ]

        let dueSoonOnly = longLessons + [
            homework("fixture-one-soon", "Programming project milestone", subject: "Computer Science", day: 0, 16, 30)
        ]

        let emptyDayLookahead = [
            lesson("fixture-wed-maths", "Mathematics — Vectors and Proof", day: 2,
                   start: (8, 45), end: (9, 45), category: "sch-maths", color: "#8B5CF6", location: "Z2.10"),
            lesson("fixture-wed-physics", "Physics — Required Practical Analysis", day: 2,
                   start: (10, 0), end: (11, 0), category: "sch-physics", color: "#FF453A", location: "Lab 3"),
            lesson("fixture-wed-geography", "Geography — Changing Places", day: 2,
                   start: (11, 45), end: (12, 45), category: "sch-geography", color: "#32D74B", location: "Z2.04"),
        ]

        let topInset: CGFloat = 32
        let size = CGSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.pageHeight(topInset: topInset))
        func renderSchedule(_ name: String, entries: [CalendarEntry], day: Date,
                            accessDenied: Bool = false, isLoading: Bool = false) {
            let service = CalendarService()
            service.seedForPreview(entries, accessDenied: accessDenied, isLoading: isLoading)
            render(
                IslandTodayView(store: store, calendar: service, open: { _ in }, initialDay: day, previewNow: fixedNow)
                    .padding(.top, topInset + 8)
                    .padding(.horizontal, ShelfMetrics.schoolInset)
                    .padding(.bottom, 22)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .background(IslandBackground(finish: .dynamic, cornerRadius: 24)),
                size: size,
                to: url.appendingPathComponent(name)
            )
        }

        renderSchedule("schedule-today-mixed.png", entries: longLessons + mixedHomework, day: fixedNow)
        renderSchedule("schedule-today-due-soon.png", entries: dueSoonOnly, day: fixedNow)
        renderSchedule("schedule-empty-day.png", entries: emptyDayLookahead, day: date(1, 12))
        // The two reachable non-ready states, so their copy and recovery
        // actions are reviewed like the ready day rather than only in code.
        renderSchedule("schedule-permission.png", entries: [], day: fixedNow, accessDenied: true)
        renderSchedule("schedule-loading.png", entries: [], day: fixedNow, isLoading: true)
    }
}
