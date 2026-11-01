import AppKit
import SwiftUI

/// A compact calendar for the island: the week strip, the next class, and the
/// selected day's schedule. No giant grid — just what's on and what's next.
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

    private var listedEvents: [CalendarEntry] {
        guard !isPastDay, let nextUp else { return timedEvents }
        return timedEvents.filter { $0.id != nextUp.id }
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
        VStack(spacing: 8) {
            header
            weekStrip

            if calendar.accessDenied {
                accessMessage
            } else {
                if !isPastDay, let nextUp {
                    nextCard(nextUp)
                }
                schedule
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: weekStart) {
            await calendar.refresh(weekContaining: selected)
        }
        .onChange(of: calendar.accessGranted) { _, granted in
            guard granted else { return }
            Task { await calendar.refresh(weekContaining: selected) }
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
            Task { await calendar.refresh(weekContaining: selected) }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Text(selected.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(DroppyUI.font(10.5, .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            if !calendarSystem.isDateInToday(selected) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { selected = Date() }
                } label: {
                    Text("Today")
                        .font(DroppyUI.font(8, .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 7)
                        .frame(height: 17)
                        .background(.white.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .modifier(HoverSheen(radius: 99, amount: 0.06))
            }

            Spacer(minLength: 6)

            Button {
                withAnimation(.easeOut(duration: 0.14)) { shiftWeek(-1) }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 17, height: 17)
                    .background(.white.opacity(0.055), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .modifier(HoverSheen(radius: 99, amount: 0.06))

            Button {
                withAnimation(.easeOut(duration: 0.14)) { shiftWeek(1) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 17, height: 17)
                    .background(.white.opacity(0.055), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .modifier(HoverSheen(radius: 99, amount: 0.06))
        }
    }

    private var weekStrip: some View {
        HStack(spacing: 3) {
            ForEach(weekDays, id: \.self) { day in
                let isToday = calendarSystem.isDateInToday(day)
                let isSelected = calendarSystem.isDate(day, inSameDayAs: selected)
                let hasEvents = calendar.hasEvents(on: day)

                Button {
                    withAnimation(.easeOut(duration: 0.14)) { selected = day }
                } label: {
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.narrow)).uppercased())
                            .font(DroppyUI.font(7, .semibold))
                            .foregroundStyle(isToday ? accent : .white.opacity(0.35))
                        Text(day.formatted(.dateTime.day()))
                            .font(.system(size: 10, weight: isSelected || isToday ? .bold : .medium, design: .rounded))
                            .foregroundStyle(isToday || isSelected ? .white : .white.opacity(0.75))
                        Circle()
                            .fill(hasEvents ? (isToday ? accent : .white.opacity(0.55)) : .clear)
                            .frame(width: 3, height: 3)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? accent.opacity(0.22) : Color.white.opacity(0.035))
                    }
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .modifier(HoverSheen(radius: 8, amount: 0.05))
            }
        }
    }

    // MARK: Next up

    private func nextCard(_ event: CalendarEntry) -> some View {
        let color = Color(hex: event.colorHex ?? "#0A84FF")
        let startsIn = event.start.timeIntervalSinceNow
        let inProgress = event.start <= Date() && event.end > Date()
        let countdown: String = {
            if inProgress {
                let remaining = Int(event.end.timeIntervalSinceNow / 60)
                return remaining <= 1 ? "ending" : "ends in \(remaining)m"
            }
            guard calendarSystem.isDateInToday(selected) else {
                return "at \(event.start.formatted(date: .omitted, time: .shortened))"
            }
            let minutes = Int(startsIn / 60)
            if minutes <= 0 { return "now" }
            if minutes < 60 { return "in \(minutes)m" }
            if minutes < 24 * 60 { return "in \(minutes / 60)h \(minutes % 60)m" }
            return "in \(minutes / (24 * 60))d"
        }()

        return HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 3, height: 34)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(inProgress ? "ON NOW" : "NEXT")
                        .font(DroppyUI.font(7, .bold))
                        .tracking(0.5)
                        .foregroundStyle(color)
                    if !countdown.isEmpty {
                        Text(countdown)
                            .font(DroppyUI.font(8, .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                Text(event.title)
                    .font(DroppyUI.font(11.5, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(detail(event))
                    .font(DroppyUI.font(8.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(DroppyUI.cardRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
    }

    // MARK: Schedule

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 3) {
            if dayEvents.isEmpty {
                VStack(spacing: 8) {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        Circle().fill(.white.opacity(0.25)).frame(width: 4, height: 4)
                        Text("No classes — a free day.")
                            .font(DroppyUI.font(9.5))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if !allDayEvents.isEmpty {
                            HStack(spacing: 5) {
                                Text("ALL DAY")
                                    .font(DroppyUI.font(7, .bold))
                                    .foregroundStyle(.white.opacity(0.35))
                                Text(allDayEvents.map(\.title).joined(separator: " · "))
                                    .font(DroppyUI.font(9))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .lineLimit(1)
                            }
                            .padding(.bottom, 1)
                        }

                        ForEach(listedEvents) { event in
                            row(event)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ event: CalendarEntry) -> some View {
        let color = Color(hex: event.colorHex ?? "#0A84FF")
        let now = Date()
        let isPast = event.end < now && calendarSystem.isDateInToday(selected)
        let isNow = event.start <= now && event.end > now && calendarSystem.isDateInToday(selected)

        return HStack(spacing: 7) {
            Text(event.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 8, weight: .medium, design: .monospaced))
                .foregroundStyle(isNow ? color : .white.opacity(0.4))
                .frame(width: 38, alignment: .leading)

            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 2.5, height: 18)

            VStack(alignment: .leading, spacing: 0) {
                Text(event.title)
                    .font(DroppyUI.font(9.5, .semibold))
                    .foregroundStyle(.white.opacity(isPast ? 0.45 : 0.9))
                    .lineLimit(1)
                if let location = event.location, !location.isEmpty {
                    Text(location)
                        .font(DroppyUI.font(8))
                        .foregroundStyle(.white.opacity(isPast ? 0.25 : 0.4))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if isNow {
                Text("now")
                    .font(DroppyUI.font(7.5, .semibold))
                    .foregroundStyle(color)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .modifier(HoverRowStyle(base: isNow ? 0.06 : 0.03, radius: 6))
        .opacity(isPast ? 0.75 : 1)
        .onTapGesture {
            NSWorkspace.shared.open(URL(string: "ical://")!)
        }
    }

    // MARK: Access

    private var accessMessage: some View {
        VStack(spacing: 6) {
            Text("Calendar access is off.")
                .font(DroppyUI.font(9.5, .medium))
                .foregroundStyle(.white.opacity(0.55))
            Button {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            } label: {
                Text("Open Settings")
                    .font(DroppyUI.font(8.5, .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 9)
                    .frame(height: 19)
                    .background(accent.opacity(0.35), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .modifier(HoverSheen(radius: 99, amount: 0.08))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 70)
    }

    // MARK: Helpers

    private func detail(_ event: CalendarEntry) -> String {
        var parts = [timeRange(event)]
        if let location = event.location, !location.isEmpty {
            parts.append(location)
        }
        return parts.joined(separator: " · ")
    }

    private func timeRange(_ event: CalendarEntry) -> String {
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }

    private func shiftWeek(_ delta: Int) {
        guard let next = calendarSystem.date(byAdding: .weekOfYear, value: delta, to: selected) else { return }
        selected = next
    }

    static func monday(of date: Date) -> Date {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }
}
