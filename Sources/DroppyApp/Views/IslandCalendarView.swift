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

    /// Everything on `day`, homework deadlines included, sorted into categories.
    /// Categories with nothing in them are left out. Tutor Time stays hidden.
    func scheduleGroups(on day: Date) -> [(category: ScheduleCategory, entries: [CalendarEntry])] {
        let entries = events(on: day).filter { $0.category != "sch-tutor-time" }
        return ScheduleCategory.allCases.compactMap { category in
            let matching = entries.filter { $0.scheduleCategory == category }
            return matching.isEmpty ? nil : (category, matching)
        }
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

/// The selected day, sorted into Tests, Homework, Lessons and Breaks. The chips
/// narrow it to one category. The in-progress entry reads "Now", the next timed
/// one "Next", and entries that have ended or been ticked off dim.
struct IslandDayList: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    let day: Date
    let now: Date

    @State private var filter: ScheduleCategory?

    /// Smallest row that still fits a time, a subject and a room.
    private static let minRowHeight: CGFloat = 34
    private static let maxRowHeight: CGFloat = 46
    private static let headerHeight: CGFloat = 18
    private static let sectionGap: CGFloat = 6
    /// How far the current row's highlight reaches past the text column.
    private static let highlightInset: CGFloat = 10

    var body: some View {
        let groups = calendar.scheduleGroups(on: day)
        // A category the newly browsed day doesn't have falls back to everything.
        let active = groups.contains { $0.category == filter } ? filter : nil

        if groups.isEmpty {
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: "calendar")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(DroppyUI.textTertiary)
                Text("No schedule for \(day.formatted(.dateTime.weekday(.wide)))")
                    .font(DroppyUI.font(11, .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if groups.count > 1 { chips(groups, active: active) }
                sections(active == nil ? groups : groups.filter { $0.category == active }, showsHeaders: active == nil)
            }
        }
    }

    private func chips(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], active: ScheduleCategory?) -> some View {
        HStack(spacing: 2) {
            chip("All", count: groups.reduce(0) { $0 + $1.entries.count }, tint: .white, value: nil, active: active)
            ForEach(groups, id: \.category) { group in
                chip(group.category.title, count: group.entries.count, tint: tint(group.category), value: group.category, active: active)
            }
        }
    }

    private func chip(_ title: String, count: Int, tint: Color, value: ScheduleCategory?, active: ScheduleCategory?) -> some View {
        let isOn = active == value
        return Button {
            withAnimation(.easeOut(duration: 0.14)) { filter = value }
        } label: {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(isOn ? .white : .white.opacity(0.55))
                Text("\(count)").foregroundStyle(isOn ? tint : .white.opacity(0.34))
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(isOn ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }

    /// Rows share the space when they fit, up to a comfortable height; past the
    /// minimum row height the list scrolls.
    private func sections(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], showsHeaders: Bool) -> some View {
        GeometryReader { proxy in
            let rows = CGFloat(groups.reduce(0) { $0 + $1.entries.count })
            let headers = showsHeaders ? CGFloat(groups.count) : 0
            let spacing: CGFloat = 2
            let chrome = headers * Self.headerHeight + CGFloat(groups.count - 1) * Self.sectionGap + spacing * max(0, rows - 1)
            let rowHeight = min(Self.maxRowHeight, max(Self.minRowHeight, (proxy.size.height - chrome) / rows))
            let upcoming = nextUp()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: Self.sectionGap) {
                    ForEach(groups, id: \.category) { group in
                        VStack(alignment: .leading, spacing: spacing) {
                            if showsHeaders {
                                Text(group.category.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(tint(group.category))
                                    .frame(height: Self.headerHeight)
                            }
                            ForEach(group.entries) { event in
                                eventRow(event, isNext: event.id == upcoming?.id, height: rowHeight)
                            }
                        }
                    }
                }
                .padding(.horizontal, Self.highlightInset)
            }
            // Widened so the highlight isn't clipped, while rows scrolling up still are.
            .padding(.horizontal, -Self.highlightInset)
        }
    }

    private func tint(_ category: ScheduleCategory) -> Color {
        switch category {
        case .test: DroppyUI.test
        case .homework: DroppyUI.amber
        case .lesson: Color(hex: 0x3B82F6)
        case .breaks, .event: .white.opacity(0.55)
        }
    }

    /// The first timed entry still to come. Only today has a "next", and a
    /// homework deadline isn't something you're in.
    private func nextUp() -> CalendarEntry? {
        guard Calendar.current.isDate(day, inSameDayAs: now) else { return nil }
        return calendar.events(on: day)
            .filter { $0.category != "sch-tutor-time" && !$0.isHomeworkDeadline && !$0.isAllDay && $0.end > now }
            .min { $0.start < $1.start }
    }

    private func eventRow(_ event: CalendarEntry, isNext: Bool, height: CGFloat) -> some View {
        let isDeadline = event.isHomeworkDeadline
        let isDone = isDeadline && store.isDone(event)
        let isOver = isDeadline ? isDone : !event.isAllDay && event.end <= now
        let detail = isDeadline ? event.homeworkParts.subject : event.location

        return HStack(spacing: 8) {
            Group {
                if isDeadline {
                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) { store.toggleHomeworkDone(event) }
                    } label: {
                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14))
                            .foregroundStyle(isDone ? DroppyUI.mint : .white.opacity(0.4))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(isDone ? "Mark as not done" : "Mark complete")
                } else {
                    Circle()
                        .fill(Color(hex: event.colorHex ?? "#3B82F6"))
                        .frame(width: 4, height: 4)
                }
            }
            .frame(width: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text(isDeadline ? event.homeworkDisplayTitle : event.title)
                    .font(.system(size: 13, weight: .medium))
                    .strikethrough(isDone)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if isNext {
                Text(event.start <= now ? "Now" : "Next")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x3B82F6))
            }

            Text(timeLabel(event, isDeadline: isDeadline))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize()
        }
        .padding(.horizontal, isNext ? Self.highlightInset : 0)
        .frame(height: height)
        .background(
            isNext ? Color.white.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .padding(.horizontal, isNext ? -Self.highlightInset : 0)
        .opacity(isOver ? 0.5 : 1)
    }

    private func timeLabel(_ event: CalendarEntry, isDeadline: Bool) -> String {
        if event.isAllDay { return "All day" }
        return isDeadline
            ? "Due \(islandShortTime(event.start))"
            : "\(islandShortTime(event.start)) – \(islandShortTime(event.end))"
    }
}
