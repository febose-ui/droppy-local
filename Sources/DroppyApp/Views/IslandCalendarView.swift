import AppKit
import SwiftUI

/// A compact calendar for the island formatted with IslandPageTemplate:
/// Hero Card (Week strip & next up event) and Secondary Card (Day schedule).
struct IslandCalendarView: View {
    var accent: Color = DroppyUI.accent
    @ObservedObject var calendar: CalendarService

    @State private var selected = Date()

    private let calendarSystem = Calendar.current
    private var weekStart: Date { Self.monday(of: selected) }
    private var weekDays: [Date] {
        (0..<7).compactMap { calendarSystem.date(byAdding: .day, value: $0, to: weekStart) }
    }

    private var dayEvents: [CalendarEntry] {
        calendar.events(on: selected).filter { $0.category != "canvas-homework" }
    }

    private var allDayEvents: [CalendarEntry] {
        dayEvents.filter(\.isAllDay)
    }

    private var timedEvents: [CalendarEntry] {
        dayEvents.filter { !$0.isAllDay }
    }

    private var isPastDay: Bool {
        calendarSystem.startOfDay(for: selected) < calendarSystem.startOfDay(for: Date())
    }

    private var nextUp: CalendarEntry? {
        let now = Date()
        if calendarSystem.isDateInToday(selected) {
            return timedEvents.first { $0.end > now }
        }
        return timedEvents.first
    }

    var body: some View {
        IslandPageTemplate(
            icon: "calendar",
            iconTint: Color(hex: 0x3B82F6),
            title: "Calendar & Schedule",
            subtitle: selected.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)),
            trailingHeader: {
                if !calendarSystem.isDateInToday(selected) {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) { selected = Date() }
                    } label: {
                        Text("Today")
                            .font(DroppyUI.font(8, .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                }
            },
            hero: {
                VStack(spacing: 8) {
                    // Week Days Strip
                    HStack(spacing: 4) {
                        ForEach(weekDays, id: \.self) { day in
                            dayPill(day)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Next Event or Summary
                    if let nextUp {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: nextUp.colorHex ?? "#3B82F6"))
                                .frame(width: 6, height: 6)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(nextUp.title)
                                    .font(DroppyUI.font(11, .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if let loc = nextUp.location, !loc.isEmpty {
                                    Text(loc)
                                        .font(DroppyUI.font(8.5))
                                        .foregroundStyle(DroppyUI.textSecondary)
                                }
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(islandShortTime(nextUp.start)) – \(islandShortTime(nextUp.end))")
                                    .font(DroppyUI.font(9, .medium))
                                    .foregroundStyle(DroppyUI.textSecondary)
                                Text("Next event")
                                    .font(DroppyUI.font(7.5, .bold))
                                    .foregroundStyle(Color(hex: 0x3B82F6))
                            }
                        }
                        .padding(8)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(spacing: 4) {
                            Spacer(minLength: 0)
                            Text("No upcoming events for this day")
                                .font(DroppyUI.font(9.5))
                                .foregroundStyle(DroppyUI.textTertiary)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            },
            secondary: {
                if dayEvents.isEmpty {
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Image(systemName: "calendar")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(DroppyUI.textTertiary)
                        Text("No schedule for \(selected.formatted(.dateTime.weekday(.wide)))")
                            .font(DroppyUI.font(11, .semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 5) {
                            ForEach(dayEvents) { event in
                                eventRow(event)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        )
        .task(id: weekStart) {
            await calendar.refresh(weekContaining: selected)
        }
        .onChange(of: calendar.accessGranted) { _, granted in
            guard granted else { return }
            Task { await calendar.refresh(weekContaining: selected) }
        }
    }

    private func dayPill(_ day: Date) -> some View {
        let isToday = calendarSystem.isDateInToday(day)
        let isSelected = calendarSystem.isDate(day, inSameDayAs: selected)
        let dayLetter = day.formatted(.dateTime.weekday(.narrow))
        let dayNumber = calendarSystem.component(.day, from: day)

        return Button {
            withAnimation(.easeOut(duration: 0.15)) { selected = day }
        } label: {
            VStack(spacing: 2) {
                Text(dayLetter)
                    .font(DroppyUI.font(7.5, .bold))
                    .foregroundStyle(isSelected ? .white : DroppyUI.textTertiary)
                Text("\(dayNumber)")
                    .font(DroppyUI.font(10, isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? .white : (isToday ? accent : .white.opacity(0.8)))
                Circle()
                    .fill(isToday ? accent : Color.clear)
                    .frame(width: 3, height: 3)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(
                isSelected ? Color.white.opacity(0.18) : Color.white.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 6)
            )
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func eventRow(_ event: CalendarEntry) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color(hex: event.colorHex ?? "#3B82F6"))
                .frame(width: 4, height: 4)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(DroppyUI.font(9.5, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let loc = event.location, !loc.isEmpty {
                    Text(loc)
                        .font(DroppyUI.font(7.5))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            }

            Spacer()

            Text("\(islandShortTime(event.start)) – \(islandShortTime(event.end))")
                .font(DroppyUI.font(8))
                .foregroundStyle(DroppyUI.textSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
    }

    private static func monday(of date: Date) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        comps.weekday = 2
        return cal.date(from: comps) ?? date
    }
}
