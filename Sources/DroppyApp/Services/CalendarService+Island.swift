import AppKit
import SwiftUI

// The day timetable on the Today screen (`IslandTodayView`). It reads the shared
// `CalendarService` and takes `now` from Today's clock, so "Now", "Next" and
// dimming stay current.

extension CalendarService {
    /// Everything on `day` except homework deadlines (they live in the Homework tab)
    /// and Tutor Time registration, which would otherwise repeat on every day.
    func islandSchedule(on day: Date) -> [CalendarEntry] {
        events(on: day).filter { $0.category != "canvas-homework" && $0.category != "sch-tutor-time" }
    }

    /// Lightweight presence check for the 7-day strip (zero ScheduleCategory allocations).
    func hasScheduleEvents(on day: Date) -> Bool {
        events(on: day).contains { $0.category != "sch-tutor-time" }
    }

    /// Everything on `day`, homework deadlines included, sorted into categories.
    /// Categories with nothing in them are left out. Tutor Time stays hidden.
    func scheduleGroups(on day: Date) -> [(category: ScheduleCategory, entries: [CalendarEntry])] {
        let entries = events(on: day).filter { $0.category != "sch-tutor-time" }
        return ScheduleCategory.allCases.compactMap { category in
            let matching = entries.filter { $0.scheduleCategory == category }
            return matching.isEmpty ? nil : (category, matching)
        }
    }

    /// The lesson you're in and the next one still to come on `day`. Only
    /// timed entries count: a homework deadline or all-day event isn't one
    /// you're "in". Tutor Time stays hidden as everywhere else.
    func nowAndNext(on day: Date, now: Date) -> (current: CalendarEntry?, next: CalendarEntry?) {
        guard Calendar.current.isDate(day, inSameDayAs: now) else { return (nil, nil) }
        let timed = events(on: day)
            .filter { $0.category != "sch-tutor-time" && !$0.isHomeworkDeadline && !$0.isAllDay && $0.end > now }
            .sorted { $0.start < $1.start }
        let current = timed.first { $0.start <= now }
        let next = timed.first { $0.start > now }
        return (current, next)
    }

    /// Monday of the week containing `date`, the range Today loads. Built on a
    /// Monday-first calendar: with a Sunday-first locale, asking for weekday 2 of a
    /// Sunday's week returned the *next* Monday, so the strip skipped the day you were on.
    static func islandWeekStart(containing date: Date) -> Date {
        var cal = Calendar.current
        cal.firstWeekday = 2
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
    }
}
