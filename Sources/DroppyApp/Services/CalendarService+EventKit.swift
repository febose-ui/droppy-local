import AppKit
import EventKit
import Foundation

/// Keep synchronous EventKit queries and object traversal off the UI executor.
actor EventKitReader {
    private let store = EKEventStore()

    func events(from start: Date, to end: Date) -> [CalendarEntry] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map { event in
            CalendarEntry(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                isAllDay: event.isAllDay, calendarName: event.calendar?.title ?? "",
                colorHex: event.calendar.flatMap { NSColorHex.string(from: $0.cgColor) },
                location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }
}
