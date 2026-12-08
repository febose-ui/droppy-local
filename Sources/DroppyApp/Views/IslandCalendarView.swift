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

/// The selected day, sorted into Tests, Homework, Lessons and Breaks. The chips
/// narrow it to one category. The in-progress entry reads "Now", the next timed
/// one "Next", and entries that have ended or been ticked off dim.
struct IslandDayList: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    let day: Date
    let now: Date
    /// The chip on show, owned by the page so it survives stepping to another day.
    @Binding var filter: ScheduleCategory?
    /// Asks the page to move to another day ("Next school day", "Tomorrow").
    var jump: (Date) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

        let notes = Self.notesDue(store.notes, on: day, now: now)
        if groups.isEmpty, !notes.isEmpty {
            // Notes due on a day with no lessons used to leave the rest of
            // the page blank; say why under them.
            VStack(alignment: .leading, spacing: 8) {
                notesStrip(notes)
                noSchedule
            }
        } else if groups.isEmpty {
            noSchedule
        } else {
            VStack(alignment: .leading, spacing: 8) {
                nowNextStrip
                if !notes.isEmpty { notesStrip(notes) }
                if groups.count > 1 { chips(groups, active: active) }
                sections(active == nil ? groups : groups.filter { $0.category == active }, showsHeaders: active == nil)
            }
        }
    }

    @ViewBuilder
    private var noSchedule: some View {
        if let next = calendar.nextSchoolDay(after: day) {
            // A free day used to be an icon and one button in an empty page.
            // Show the day school resumes instead: what's on and what's due.
            VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                HStack(spacing: DroppyUI.Space.s) {
                    Image(systemName: "sun.max.fill")
                        .font(DroppyUI.font(.caption, .semibold))
                        .foregroundStyle(DroppyUI.amber)
                    Text(L10n.f("No school on %@", day.formatted(.dateTime.weekday(.wide))))
                        .font(DroppyUI.font(.body, .semibold))
                        .foregroundStyle(DroppyUI.text)
                }
                .padding(.leading, 2)
                nextDayPreview(next)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            VStack(spacing: DroppyUI.Space.s) {
                Spacer(minLength: 0)
                Image(systemName: "calendar")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(DroppyUI.textTertiary)
                Text(L10n.f("No schedule for %@", day.formatted(.dateTime.weekday(.wide))))
                    .font(DroppyUI.font(.body, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Lessons worth previewing: breaks, lunch and registration are left out.
    static func previewLessons(_ entries: [CalendarEntry]) -> [CalendarEntry] {
        entries.filter { !["sch-tutor-time", "sch-break", "sch-lunch"].contains($0.category ?? "") && !$0.isHomeworkDeadline }
    }

    /// The next school day at a glance: its lessons and the homework due on it.
    /// A tap anywhere goes to that day.
    private func nextDayPreview(_ next: (day: Date, entries: [CalendarEntry])) -> some View {
        let name = Self.dayName(next.day, relativeTo: day)
        let lessons = Self.previewLessons(next.entries)
        let shown = Array(lessons.prefix(5))
        let first = next.entries.first { $0.category != "sch-tutor-time" } ?? next.entries[0]
        let due = store.pendingHomework(store.allHomework(calendar.homework))
            .filter { Calendar.current.isDate($0.start, inSameDayAs: next.day) }
        return Button { jump(next.day) } label: {
            VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                HStack(spacing: DroppyUI.Space.s) {
                    Text(name.uppercased())
                        .font(DroppyUI.font(.micro, .bold))
                        .tracking(0.6)
                        .foregroundStyle(DroppyUI.indigo)
                    Text(L10n.f("from %@", islandShortTime(first.start)))
                        .font(DroppyUI.font(.caption, .medium))
                        .monospacedDigit()
                        .foregroundStyle(DroppyUI.textSecondary)
                    Spacer(minLength: DroppyUI.Space.xs)
                    Image(systemName: "chevron.right")
                        .font(DroppyUI.font(.micro, .bold))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                ForEach(shown) { lesson in
                    HStack(spacing: DroppyUI.Space.s) {
                        Text(islandShortTime(lesson.start))
                            .font(DroppyUI.font(.caption, .medium))
                            .monospacedDigit()
                            .foregroundStyle(DroppyUI.textSecondary)
                            .frame(width: 38, alignment: .leading)
                        Capsule(style: .continuous)
                            .fill(lesson.colorHex.map { Color(hex: $0) } ?? DroppyUI.accent)
                            .frame(width: 3, height: 14)
                        Text(lesson.title)
                            .font(DroppyUI.font(.body, .medium))
                            .foregroundStyle(DroppyUI.text)
                            .lineLimit(1)
                        Spacer(minLength: DroppyUI.Space.xs)
                        if let location = lesson.location {
                            Text(location.components(separatedBy: " \u{00B7} ").first ?? location)
                                .font(DroppyUI.font(.caption))
                                .foregroundStyle(DroppyUI.textTertiary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                if lessons.count > shown.count {
                    Text(L10n.f("+%lld more", lessons.count - shown.count))
                        .font(DroppyUI.font(.caption, .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .padding(.leading, 46)
                }
                if !due.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "checklist").font(DroppyUI.font(.micro, .bold))
                        Text(due.count == 1
                             ? L10n.f("Due %@: %@", name, due[0].homeworkDisplayTitle)
                             : L10n.f("%lld homework due %@", due.count, name))
                            .font(DroppyUI.font(.caption, .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.f("Go to %@", name))
    }

    /// A free day says where school resumes, one tap away, rather than leaving
    /// the page empty and the chevrons to find it. Tutor Time registration
    /// doesn't count as the day's start.
    private func nextDayButton(_ next: (day: Date, entries: [CalendarEntry])) -> some View {
        let first = next.entries.first { $0.category != "sch-tutor-time" } ?? next.entries[0]
        let name = Self.dayName(next.day, relativeTo: day)
        return Button { jump(next.day) } label: {
            HStack(spacing: 5) {
                Text(L10n.f("Next: %@ \u{00B7} from %@", name, islandShortTime(first.start)))
                    .font(DroppyUI.font(.caption, .semibold))
                Image(systemName: "chevron.right").font(DroppyUI.font(.micro, .bold))
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Color.white.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .padding(.top, 4)
        .accessibilityLabel(L10n.f("Go to %@", name))
    }

    /// "Tomorrow" when `date` is the day after `reference`, else the weekday.
    static func dayName(_ date: Date, relativeTo reference: Date, calendar: Calendar = .current) -> String {
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: reference), calendar.isDate(date, inSameDayAs: tomorrow) {
            return L10n.s("Tomorrow")
        }
        return date.formatted(.dateTime.weekday(.wide))
    }

    // MARK: Notes due

    /// Pending notes due on `day`; on today, overdue ones too. Soonest first.
    static func notesDue(_ notes: [IslandNote], on day: Date, now: Date, calendar: Calendar = .current) -> [IslandNote] {
        let isToday = calendar.isDate(day, inSameDayAs: now)
        return NoteDue.ordered(notes, calendar: calendar).pending.filter { note in
            guard let due = note.dueAt else { return false }
            return calendar.isDate(due, inSameDayAs: day) || (isToday && NoteDue.isOverdue(note, now: now, calendar: calendar))
        }
    }

    /// Up to three notes with a tick, then how many more wait on the Notes page.
    private func notesStrip(_ notes: [IslandNote]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "note.text").font(DroppyUI.font(.micro, .bold))
                Text(L10n.s("NOTES DUE")).font(DroppyUI.font(.micro, .bold)).tracking(0.6)
                if notes.count > 3 { Text(L10n.f("+%lld more", notes.count - 3)).font(DroppyUI.font(.micro, .semibold)).opacity(0.75) }
            }
            .foregroundStyle(DroppyUI.amber)
            ForEach(notes.prefix(3)) { note in
                HStack(spacing: 8) {
                    Button {
                        withAnimation(DroppyMotion.state(DroppyMotion.fast, reduceMotion: reduceMotion)) { store.toggleNoteCompleted(note.id) }
                    } label: {
                        Image(systemName: "circle").font(DroppyUI.font(.body)).foregroundStyle(DroppyUI.textTertiary)
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityLabel(IslandAccessibility.doneToggle(isDone: false, subject: note.text))
                    .help(L10n.s("Mark as done"))
                    Text(note.text)
                        .font(DroppyUI.font(.body, .medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let label = NoteDue.label(note, now: now) { DueChip(label: label, urgency: NoteDue.urgency(note, now: now)) }
                }
                .frame(height: 22)
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .padding(.vertical, 7)
        .background(DroppyUI.amber.opacity(0.06), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }

    // MARK: Now / Next

    /// "Now · Maths · ends in 23m" with a progress bar, and the lesson after
    /// it with how long until it starts. Only on today, only while there's
    /// something left.
    @ViewBuilder
    private var nowNextStrip: some View {
        let slots = calendar.nowAndNext(on: day, now: now)
        if slots.current != nil || slots.next != nil {
            VStack(spacing: 4) {
                if let current = slots.current {
                    slot(L10n.s("Now"), current, detail: L10n.f("ends in %@", islandTimeLeft(current.end.timeIntervalSince(now))),
                         progress: progress(current), emphasised: true)
                }
                if let next = slots.next {
                    slot(L10n.s("Next"), next, detail: L10n.f("%@ \u{00B7} in %@", islandShortTime(next.start), islandTimeLeft(next.start.timeIntervalSince(now))),
                         progress: nil, emphasised: slots.current == nil)
                }
            }
            .frame(height: 44)
        } else if Calendar.current.isDate(day, inSameDayAs: now),
                  calendar.events(on: day).contains(where: { !$0.isHomeworkDeadline && !$0.isAllDay && $0.category != "sch-tutor-time" }),
                  let next = calendar.nextSchoolDay(after: day) {
            // Every lesson is over: say so, and offer what comes next.
            doneStrip(next)
        }
    }

    /// "Done for today", then the first thing tomorrow (or Monday): a tap goes there.
    private func doneStrip(_ next: (day: Date, entries: [CalendarEntry])) -> some View {
        let first = next.entries.first { $0.category != "sch-tutor-time" } ?? next.entries[0]
        let name = Self.dayName(next.day, relativeTo: day)
        return Button { jump(next.day) } label: {
            HStack(spacing: 8) {
                Capsule(style: .continuous).fill(DroppyUI.mint).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Done for today").uppercased())
                        .font(DroppyUI.font(.micro, .bold))
                        .tracking(0.6)
                        .foregroundStyle(DroppyUI.mint)
                    Text(first.title)
                        .font(DroppyUI.font(.callout, .semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Text(L10n.f("%@ \u{00B7} %@", name, islandShortTime(first.start)))
                        .font(DroppyUI.font(.caption))
                        .monospacedDigit()
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(DroppyUI.font(.micro, .bold))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .frame(height: 44)
        .accessibilityLabel(L10n.f("Go to %@", name))
    }

    private func progress(_ event: CalendarEntry) -> Double {
        let total = event.end.timeIntervalSince(event.start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(event.start) / total))
    }

    private func slot(_ label: String, _ event: CalendarEntry, detail: String, progress: Double?, emphasised: Bool) -> some View {
        let tint = event.colorHex.map { Color(hex: $0) } ?? DroppyUI.indigo
        return HStack(spacing: 7) {
            Text(label.uppercased())
                .font(DroppyUI.font(.micro, .bold))
                .tracking(0.5)
                .foregroundStyle(label == L10n.s("Now") ? DroppyUI.indigo : DroppyUI.textTertiary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 36, alignment: .leading)
            Text(event.title)
                .font(DroppyUI.font(emphasised ? .callout : .body, .semibold))
                .foregroundStyle(DroppyUI.text)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            Text(detail)
                .font(DroppyUI.font(.caption, .medium))
                .monospacedDigit()
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(emphasised ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        .overlay(alignment: .bottom) {
            if let progress {
                GeometryReader { proxy in
                    Capsule().fill(Color.white.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule().fill(tint).frame(width: proxy.size.width * progress)
                        }
                }
                .frame(height: 2)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
                .animation(reduceMotion ? nil : DroppyMotion.state(DroppyMotion.slow, reduceMotion: reduceMotion), value: progress)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        .help(event.title)
    }

    private func chips(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], active: ScheduleCategory?) -> some View {
        HStack(spacing: 2) {
            chip(L10n.s("All"), count: groups.reduce(0) { $0 + $1.entries.count }, tint: .white, value: nil, active: active)
            ForEach(groups, id: \.category) { group in
                chip(group.category.title, count: group.entries.count, tint: tint(group.category), value: group.category, active: active)
            }
        }
    }

    private func chip(_ title: String, count: Int, tint: Color, value: ScheduleCategory?, active: ScheduleCategory?) -> some View {
        let isOn = active == value
        return Button {
            withAnimation(reduceMotion ? nil : ListMotion.spring) { filter = value }
        } label: {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(isOn ? DroppyUI.text : DroppyUI.textSecondary)
                Text("\(count)").foregroundStyle(isOn ? tint : DroppyUI.textTertiary)
            }
            .font(DroppyUI.font(.body, .medium))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(isOn ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Rows share the space when they fit, up to a comfortable height; past the
    /// minimum row height the list scrolls.
    private func sections(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], showsHeaders: Bool) -> some View {
        GeometryReader { proxy in
            let rows = CGFloat(groups.reduce(0) { $0 + $1.entries.count })
            let headers = showsHeaders ? CGFloat(groups.count) : 0
            let spacing: CGFloat = 2
            let chrome = headers * Self.headerHeight + CGFloat(groups.count - 1) * Self.sectionGap + spacing * max(0, rows - 1)
            let fitted = (proxy.size.height - chrome) / rows
            let rowHeight = min(Self.maxRowHeight, max(Self.minRowHeight, fitted))
            let upcoming = nextUp()

            ScrollViewReader { scroll in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: Self.sectionGap) {
                        ForEach(groups, id: \.category) { group in
                            VStack(alignment: .leading, spacing: spacing) {
                                if showsHeaders {
                                    Text(group.category.title)
                                        .font(DroppyUI.font(.body, .semibold))
                                        .foregroundStyle(tint(group.category))
                                        .frame(height: Self.headerHeight)
                                        .id("section-\(group.category.rawValue)")
                                        .transition(ListMotion.fade)
                                }
                                ForEach(group.entries) { event in
                                    eventRow(event, isNext: event.id == upcoming?.id, height: rowHeight)
                                        .id(event.id)
                                        .transition(ListMotion.row)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Self.highlightInset)
                    // A lesson added, moved or removed by a refresh, or a chip
                    // narrowing the day, eases rows in and out rather than popping.
                    .listMotion(value: groups.flatMap { $0.entries.map(\.id) } + [showsHeaders ? "headers" : "flat"])
                }
                // Widened so the highlight isn't clipped, while rows scrolling up still are.
                .padding(.horizontal, -Self.highlightInset)
                // Rows stretch to fill the page when they fit; fade only when
                // they don't, so a full-height last row isn't dimmed.
                .bottomScrollFade(fitted < Self.minRowHeight ? 22 : 0)
                // A long day opens at the lesson you're in or about to be in,
                // not at 08:30 with the afternoon out of sight.
                .task(id: upcoming?.id) {
                    guard fitted < Self.minRowHeight,
                          let targetID = Self.autoScrollTarget(for: upcoming?.id, groups: groups, showsHeaders: showsHeaders) else {
                        return
                    }
                    withAnimation(reduceMotion ? nil : DroppyMotion.state(DroppyMotion.slow, reduceMotion: reduceMotion)) {
                        scroll.scrollTo(targetID, anchor: .top)
                    }
                }
            }
        }
    }

    static func autoScrollTarget(
        for upcomingID: String?,
        groups: [(category: ScheduleCategory, entries: [CalendarEntry])],
        showsHeaders: Bool
    ) -> AnyHashable? {
        guard let id = upcomingID else { return nil }
        guard groups.first?.entries.first?.id != id else { return nil }
        if showsHeaders,
           let group = groups.first(where: { $0.entries.prefix(2).contains(where: { $0.id == id }) }) {
            return "section-\(group.category.rawValue)"
        }
        return id
    }

    private func tint(_ category: ScheduleCategory) -> Color {
        switch category {
        case .test: DroppyUI.test
        case .homework: DroppyUI.amber
        case .lesson: DroppyUI.indigo
        case .breaks, .event: DroppyUI.textSecondary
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
        let isLate = isDeadline && !isDone && !event.isAllDay && event.start < now
        let detail = isDeadline ? event.homeworkParts.subject : event.location

        return HStack(spacing: 8) {
            Group {
                if isDeadline {
                    Button {
                        withAnimation(DroppyMotion.move(reduceMotion: reduceMotion)) { store.toggleHomeworkDone(event) }
                    } label: {
                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                            .font(DroppyUI.font(.callout))
                            .foregroundStyle(isDone ? DroppyUI.mint : DroppyUI.textTertiary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityLabel(IslandAccessibility.doneToggle(isDone: isDone, subject: event.homeworkDisplayTitle))
                    .accessibilityValue(isDone ? L10n.s("Done") : L10n.s("To do"))
                    .help(isDone ? L10n.s("Mark as not done") : L10n.s("Mark complete"))
                } else {
                    Circle()
                        .fill(event.colorHex.map { Color(hex: $0) } ?? DroppyUI.indigo)
                        .frame(width: 4, height: 4)
                }
            }
            .frame(width: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text(isDeadline ? event.homeworkDisplayTitle : event.title)
                    .font(DroppyUI.font(.callout, .medium))
                    .strikethrough(isDone)
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(DroppyUI.font(.body))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if isNext {
                Text(event.start <= now ? L10n.s("Now") : L10n.s("Next"))
                    .font(DroppyUI.font(.body, .semibold))
                    .foregroundStyle(DroppyUI.indigo)
            }

            if let link = event.link, let provider = MeetingLinks.provider(for: link) {
                Button { MeetingLinks.join(link) } label: {
                    Text(L10n.s("Join"))
                        .font(DroppyUI.font(.micro, .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(DroppyUI.mint.opacity(0.16), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Join %@ meeting: %@", provider, event.title))
                .help(L10n.f("Join %@ meeting", provider))
            }

            Text(isLate ? L10n.f("Overdue \u{00B7} %@", islandShortTime(event.start)) : timeLabel(event, isDeadline: isDeadline))
                .font(DroppyUI.font(.body, isLate ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isLate ? DroppyUI.test : DroppyUI.textSecondary)
                .fixedSize()
        }
        .padding(.horizontal, isNext ? Self.highlightInset : 0)
        .frame(height: height)
        .background(
            isNext ? Color.white.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
        )
        .padding(.horizontal, isNext ? -Self.highlightInset : 0)
        .opacity(isOver ? 0.5 : 1)
        // The highlight and the dimming fade as the clock moves a lesson from
        // next to now to over, instead of switching on a tick.
        .animation(reduceMotion ? nil : ListMotion.quick, value: isNext)
        .animation(reduceMotion ? nil : ListMotion.quick, value: isOver)
    }

    private func timeLabel(_ event: CalendarEntry, isDeadline: Bool) -> String {
        if event.isAllDay { return L10n.s("All day") }
        return isDeadline
            ? L10n.f("Due %@", islandShortTime(event.start))
            : L10n.f("%@ – %@", islandShortTime(event.start), islandShortTime(event.end))
    }
}
