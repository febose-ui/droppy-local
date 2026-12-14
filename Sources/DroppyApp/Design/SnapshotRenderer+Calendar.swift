import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderCalendarScenes(scene: Scene) {
        let store = scene.store
        let island = scene.island
        let screenModel = scene.screenModel
        let url = scene.url

        let previewCalendar = CalendarService()
        let today = SnapshotRenderer.fixtureNow
        let samples: [(String, Int, Int, String, String)] = [
            ("Computer Science", 8, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF"),
            ("Global Perspectives", 10, 0, "Z2.08 · Miss Lourenço", "#FF9F0A"),
            ("Lunch", 13, 0, "", "#FF2D92"),
            ("Geography", 14, 0, "Z2.04 · Miss D'agostino", "#32D74B"),
            ("Free Period", 15, 0, "", "#8B5CF6"),
        ]
        var sample: [CalendarEntry] = []
        for (index, item) in samples.enumerated() {
            guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: today) else { continue }
            let minutes = item.0 == "Computer Science" || item.0 == "Geography" ? 90 : 60
            sample.append(CalendarEntry(
                id: "sample-\(index)", title: item.0, start: start, end: start.addingTimeInterval(Double(minutes) * 60),
                isAllDay: false, calendarName: "School", colorHex: item.4,
                location: item.3.isEmpty ? nil : item.3,
                link: item.0 == "Geography" ? URL(string: "https://teams.microsoft.com/l/meetup-join/1") : nil
            ))
        }
        // The rest of the week too, so the week grid and the day list both have content.
        let lessons: [(String, Int, Int, String, String)] = [
            ("Maths", 9, 0, "Z2.10 · Mr Amado", "#8B5CF6"),
            ("Physics", 10, 15, "Lab 3", "#FF453A"),
            ("Break", 11, 30, "", "#5E5CE6"),
            ("English Literature", 12, 0, "Z1.02", "#FFD60A"),
            ("Chemistry", 13, 30, "Lab 1", "#64D2FF"),
            ("Geography", 14, 45, "Z2.04 · Miss D'agostino", "#32D74B"),
            ("Computer Science", 15, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF"),
        ]
        for offset in 1...6 {
            guard let dayStart = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: today)) else { continue }
            // Some days are full enough to hit the grid's "+N more", others are light.
            for (index, item) in lessons.prefix(offset % 3 == 0 ? 3 : lessons.count).enumerated() {
                guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: dayStart) else { continue }
                sample.append(CalendarEntry(
                    id: "week-\(offset)-\(index)", title: item.0, start: start, end: start.addingTimeInterval(3600),
                    isAllDay: false, calendarName: "School", colorHex: item.4,
                    location: item.3.isEmpty ? nil : item.3
                ))
            }
        }
        previewCalendar.seedForPreview(sample)
        render(
            IslandTodayView(store: store, calendar: previewCalendar, open: { _ in })
                .padding(14)
                .background(IslandBackground(finish: .dynamic, cornerRadius: 24)),
            size: CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28),
            to: url.appendingPathComponent("calendar-day.png")
        )
        // A day with something in every category.
        let categoriesCalendar = CalendarService()
        let categorised: [(String, Int, Int, String?, String, String)] = [
            ("Computer Science", 8, 30, "Z2.09", "#0A84FF", "sch-computer-science"),
            ("Maths Cycle Test", 10, 0, "Hall", "#FF453A", "exams"),
            ("Break", 11, 0, nil, "#5E5CE6", "sch-break"),
            ("Geography", 11, 30, "Z2.04", "#32D74B", "sch-geography"),
            ("Lunch", 13, 0, nil, "#FF2D92", "sch-lunch"),
            ("Rivers essay draft [Grade 11 A Level Geography]", 17, 0, nil, "#FF9F0A", "canvas-homework"),
            ("Problem Set 3 [Grade 11 A Level Computer Science]", 23, 0, nil, "#FF9F0A", "canvas-homework"),
        ]
        categoriesCalendar.seedForPreview(categorised.enumerated().compactMap { index, item in
            guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: today) else { return nil }
            return CalendarEntry(
                id: "category-\(index)", title: item.0, start: start, end: start.addingTimeInterval(3600),
                isAllDay: false, calendarName: "School", colorHex: item.4, location: item.3, category: item.5
            )
        })
        render(
            IslandTodayView(store: store, calendar: categoriesCalendar, open: { _ in })
                .padding(14)
                .background(IslandBackground(finish: .dynamic, cornerRadius: 24)),
            size: CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28),
            to: url.appendingPathComponent("today-categories.png")
        )
        // Browsing another day: the header reads "Schedule" and offers a way back to today.
        if let wednesday = Calendar.current.date(byAdding: .day, value: 2, to: today) {
            render(
                IslandTodayView(store: store, calendar: previewCalendar, open: { _ in }, initialDay: wednesday)
                    .padding(14)
                    .background(IslandBackground(finish: .dynamic, cornerRadius: 24)),
                size: CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28),
                to: url.appendingPathComponent("schedule-day.png")
            )
        }

        // School views: a ticked-off homework item, and Today after school with
        // the next day's timetable (seeded, so it renders at any time of day).
        CalendarService.shared.seedForPreview(categoriesCalendar.entries)
        if let first = CalendarService.shared.homework.first {
            store.toggleDone(first)
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .homework),
                size: notchSize(),
                to: url.appendingPathComponent("notch-homework-done.png")
            )
            store.toggleDone(first)
        }
        let eveningCalendar = CalendarService()
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: today)) {
            let lessons: [(String, Int, Int, String, String, String)] = [
                ("Tutor Time", 8, 0, "Z2.08 · Mr Banad", "#3B5BDB", "sch-tutor-time"),
                ("Computer Science", 8, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF", "sch-computer-science"),
                ("Break", 11, 0, "", "#5E5CE6", "sch-break"),
                ("Maths", 11, 30, "Z2.10 · Mr Amado", "#8B5CF6", "sch-maths"),
                ("Geography", 14, 0, "Z2.04 · Miss D'agostino", "#32D74B", "sch-geography"),
            ]
            eveningCalendar.seedForPreview(lessons.enumerated().compactMap { index, item in
                guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: tomorrow) else { return nil }
                return CalendarEntry(
                    id: "evening-\(index)", title: item.0, start: start, end: start.addingTimeInterval(3600),
                    isAllDay: false, calendarName: "School", colorHex: item.4,
                    location: item.3.isEmpty ? nil : item.3, category: item.5
                )
            })
        }
        render(
            IslandTodayView(store: store, calendar: eveningCalendar, open: { _ in })
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: CGSize(width: 460, height: 420),
            to: url.appendingPathComponent("today-after-school.png")
        )

        // After the last lesson of a school day: "Done for today" and what
        // tomorrow starts with, one tap away (today's lessons are placed just
        // behind the clock so they have ended at any time of day).
        let doneCalendar = CalendarService()
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: today)) {
            let dayStart = Calendar.current.startOfDay(for: today)
            let earlier = max(dayStart.addingTimeInterval(60), today.addingTimeInterval(-2 * 3600))
            let later = max(dayStart.addingTimeInterval(120), today.addingTimeInterval(-1 * 3600))
            var slots: [(String, Date, TimeInterval, String, String, String)] = [
                ("Maths", earlier, 1800, "Z2.10", "#8B5CF6", "sch-maths"),
                ("Geography", later, 1500, "Z2.04", "#32D74B", "sch-geography"),
            ]
            if let first = Calendar.current.date(bySettingHour: 8, minute: 30, second: 0, of: tomorrow) {
                slots.append(("Computer Science", first, 3600, "Z2.09", "#0A84FF", "sch-computer-science"))
            }
            doneCalendar.seedForPreview(slots.enumerated().map { index, slot in
                CalendarEntry(
                    id: "done-\(index)", title: slot.0, start: slot.1, end: slot.1.addingTimeInterval(slot.2),
                    isAllDay: false, calendarName: "School", colorHex: slot.4, location: slot.3, category: slot.5
                )
            })
        }
        render(
            IslandTodayView(store: store, calendar: doneCalendar, open: { _ in })
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: CGSize(width: 460, height: 420),
            to: url.appendingPathComponent("today-done-for-today.png")
        )
    }
}
