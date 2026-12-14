import AppKit
import EventKit
import Foundation

/// Keep synchronous EventKit queries and object traversal off the UI executor.
actor EventKitReader {
    /// Pure projection of one EventKit event into the app's calendar row.
    /// The whitespace rule is behaviour: blank locations become nil rather
    /// than rendering as empty metadata.
    nonisolated static func entry(id: String, title: String, start: Date, end: Date,
                                  isAllDay: Bool, calendarName: String,
                                  colorHex: String?, location: String?) -> CalendarEntry {
        let trimmed = location?.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalendarEntry(
            id: id, title: title, start: start, end: end,
            isAllDay: isAllDay, calendarName: calendarName,
            colorHex: colorHex,
            location: trimmed?.isEmpty == false ? trimmed : nil
        )
    }

    private let store = EKEventStore()

    func events(from start: Date, to end: Date) -> [CalendarEntry] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map { event in
            Self.entry(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                isAllDay: event.isAllDay, calendarName: event.calendar?.title ?? "",
                colorHex: event.calendar.flatMap { NSColorHex.string(from: $0.cgColor) },
                location: event.location
            )
        }
    }
}
