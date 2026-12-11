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

/// The selected day, sorted into Tests, Homework, Lessons and Breaks. Calm
/// typography, restrained surfaces, and zero-GeometryReader progress bars.
struct IslandDayList: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    let day: Date
    let now: Date
    /// The chip on show, owned by the page so it survives stepping to another day.
    @Binding var filter: ScheduleCategory?
    /// Asks the page to move to another day ("Next school day", "Tomorrow").
    var jump: (Date) -> Void = { _ in }

    @State private var notesExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let minRowHeight: CGFloat = 38
    private static let maxRowHeight: CGFloat = 44
    private static let breakRowHeight: CGFloat = 26
    private static let headerHeight: CGFloat = 17
    private static let sectionGap: CGFloat = 8
    private static let rowSpacing: CGFloat = 5
    /// One time column and one marker column for every row, so titles start at
    /// the same x whatever the row is (deadline, lesson or event).
    private static let timeColumnWidth: CGFloat = 46
    private static let markerColumnWidth: CGFloat = 22
    private static let rowInset: CGFloat = 10

    var body: some View {
        let groups = calendar.scheduleGroups(on: day)
        let active = groups.contains { $0.category == filter } ? filter : nil
        let notes = Self.notesDue(store.notes, on: day, now: now)

        if groups.isEmpty, !notes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                notesStrip(notes, forceExpanded: true)
                noSchedule
            }
        } else if groups.isEmpty {
            noSchedule
        } else {
            VStack(alignment: .leading, spacing: 8) {
                nowNextStrip
                if !notes.isEmpty { notesStrip(notes, forceExpanded: false) }
                if groups.count > 1 { chips(groups, active: active) }
                sections(
                    active == nil ? groups : groups.filter { $0.category == active },
                    showsHeaders: active == nil && groups.count > 1
                )
            }
        }
    }

    @ViewBuilder
    private var noSchedule: some View {
        if isLoadingTimetable {
            timetableLoading
        } else if !hasTimetable {
            noTimetable
        } else if let next = calendar.nextSchoolDay(after: day) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DroppyUI.amber)
                        .accessibilityHidden(true)
                    Text(L10n.f("No school on %@", day.formatted(.dateTime.weekday(.wide))))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(.white.opacity(0.86))
                }
                .padding(.horizontal, 2)
                nextDayPreview(next)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                Image(systemName: "calendar")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .accessibilityHidden(true)
                Text(L10n.f("No schedule for %@", day.formatted(.dateTime.weekday(.wide))))
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.textSecondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        }
    }

    /// Before the first read lands, say so instead of claiming there is no
    /// timetable. Once access is known (or a preview has seeded entries) the
    /// page is no longer "loading", so an empty preview never spins forever.
    private var isLoadingTimetable: Bool {
        calendar.loadedRange == nil
            && !calendar.accessDenied
            && !calendar.accessGranted
            && calendar.entries.isEmpty
            && calendar.monthEntries.isEmpty
            && calendar.lookahead.isEmpty
            && calendar.homework.isEmpty
    }

    private var hasTimetable: Bool {
        !calendar.monthEntries.isEmpty || !calendar.lookahead.isEmpty || !calendar.homework.isEmpty
    }

    private var timetableLoading: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 19, weight: .light))
                .foregroundStyle(DroppyUI.textTertiary)
                .accessibilityHidden(true)
            Text(L10n.s("Loading your timetable…"))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var noTimetable: some View {
        VStack(spacing: 7) {
            Spacer(minLength: 0)
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(DroppyUI.textTertiary)
                .accessibilityHidden(true)
            Text(L10n.s("No timetable yet"))
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(.white.opacity(0.86))
            Text(L10n.s("Set up your timetable, or allow calendar access in Settings › Permissions."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Lessons worth previewing: breaks, lunch and registration are left out.
    static func previewLessons(_ entries: [CalendarEntry]) -> [CalendarEntry] {
        entries.filter { !["sch-tutor-time", "sch-break", "sch-lunch"].contains($0.category ?? "") && !$0.isHomeworkDeadline }
    }

    private func nextDayPreview(_ next: (day: Date, entries: [CalendarEntry])) -> some View {
        let name = Self.dayName(next.day, relativeTo: day)
        let lessons = Self.previewLessons(next.entries)
        let shown = Array(lessons.prefix(5))
        let first = next.entries.first { $0.category != "sch-tutor-time" } ?? next.entries[0]
        let due = store.pendingHomework(store.allHomework(calendar.homework))
            .filter { Calendar.current.isDate($0.start, inSameDayAs: next.day) }
        return Button { jump(next.day) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.Palette.scheduleToday)
                    Text(L10n.f("from %@", islandShortTime(first.start)))
                        .font(DroppyUI.number(10.5, .regular))
                        .foregroundStyle(DroppyUI.textTertiary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                }

                VStack(spacing: 6) {
                    ForEach(shown) { lesson in
                        HStack(spacing: 8) {
                            Text(islandShortTime(lesson.start))
                                .font(DroppyUI.number(10.5, .medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(width: Self.timeColumnWidth, alignment: .leading)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(Color(hex: lesson.colorHex ?? DroppyUI.accentHex))
                                .frame(width: 2.5, height: 14)
                            Text(lesson.title)
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .layoutPriority(1)
                                .help(lesson.title)
                            Spacer(minLength: 4)
                            if let room = Self.roomBadge(from: lesson.location) {
                                Text(room)
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: 110, alignment: .trailing)
                                    .help(room)
                            }
                        }
                    }
                }

                if lessons.count > shown.count {
                    Text(L10n.f("+%lld more", lessons.count - shown.count))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .padding(.leading, Self.previewTextInset)
                }
                if !due.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "checklist").font(.system(size: 9, weight: .semibold))
                        Text(due.count == 1
                             ? L10n.f("Due %@: %@", name, due[0].homeworkDisplayTitle)
                             : L10n.f("%lld homework due %@", due.count, name))
                            .font(DroppyUI.bodyFont(.medium))
                            .lineLimit(1)
                            .help(due.count == 1 ? due[0].homeworkDisplayTitle : L10n.f("%lld homework due %@", due.count, name))
                    }
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.top, 2)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .notchSurface(corner: 12)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.f("Go to %@", name))
        .accessibilityHint(L10n.f("from %@", islandShortTime(first.start)))
        .help(L10n.f("Go to %@", name))
    }

    /// Where lesson titles begin in the next-day preview: time column, gap,
    /// subject bar, gap. "+N more" lines up under them.
    private static var previewTextInset: CGFloat {
        timeColumnWidth + 8 + 2.5 + 8
    }

    /// "Tomorrow" when `date` is the day after `reference`, else the weekday.
    static func dayName(_ date: Date, relativeTo reference: Date, calendar: Calendar = .current) -> String {
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: reference), calendar.isDate(date, inSameDayAs: tomorrow) {
            return L10n.s("Tomorrow")
        }
        return date.formatted(.dateTime.weekday(.wide))
    }

    /// Extracts the room/code prefix before " · " when a location carries both room and teacher.
    static func splitLocation(_ raw: String?) -> (room: String?, detail: String?) {
        guard let raw else { return (nil, nil) }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }
        let parts = trimmed.components(separatedBy: " \u{00B7} ")
        if parts.count >= 2 {
            let room = parts[0].trimmingCharacters(in: .whitespaces)
            let rest = parts.dropFirst().joined(separator: " \u{00B7} ").trimmingCharacters(in: .whitespaces)
            return (room.isEmpty ? nil : room, rest.isEmpty ? nil : rest)
        }
        if trimmed.count <= 10 {
            return (trimmed, nil)
        }
        return (nil, trimmed)
    }

    private static func roomBadge(from raw: String?) -> String? {
        let split = splitLocation(raw)
        return split.room ?? split.detail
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

    /// Quiet, collapsible 1-line notes-due strip on lesson days so the timetable stays primary.
    private func notesStrip(_ notes: [IslandNote], forceExpanded: Bool) -> some View {
        let isExpanded = forceExpanded || notesExpanded
        let lead = notes[0]

        return VStack(alignment: .leading, spacing: isExpanded ? 4 : 0) {
            if isExpanded {
                if forceExpanded {
                    notesHeader(notes, collapsible: false)
                } else {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.86)) {
                            notesExpanded.toggle()
                        }
                    } label: {
                        notesHeader(notes, collapsible: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(L10n.s("Expanded"))
                }

                ForEach(notes.prefix(3)) { note in
                    HStack(spacing: 7) {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { store.toggleNoteCompleted(note.id) }
                        } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.4))
                                .frame(width: 16, height: 19)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(IslandAccessibility.doneToggle(isDone: false, subject: note.text))
                        .accessibilityValue(L10n.s("To do"))
                        .help(L10n.s("Mark as done"))
                        Text(note.text)
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .help(note.text)
                        Spacer(minLength: 4)
                        if let label = NoteDue.label(note, now: now) {
                            DueChip(label: label, urgency: NoteDue.urgency(note, now: now))
                        }
                    }
                    .frame(height: 19)
                }
            } else {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.86)) {
                        notesExpanded = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "note.text")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(DroppyUI.amber)
                            .accessibilityHidden(true)
                        Text(lead.text)
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                        if notes.count > 1 {
                            Text("+\(notes.count - 1)")
                                .font(DroppyUI.number(9.5, .medium))
                                .foregroundStyle(DroppyUI.textTertiary)
                                .fixedSize()
                        }
                        Spacer(minLength: 4)
                        if let label = NoteDue.label(lead, now: now) {
                            Text(label)
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(NoteDue.urgency(lead, now: now) == .overdue ? DroppyUI.test : DroppyUI.amber)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(height: 18)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(L10n.s("Collapsed"))
                .help(lead.text)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .notchSurface(corner: 10)
    }

    private func notesHeader(_ notes: [IslandNote], collapsible: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "note.text")
                .font(.system(size: 9, weight: .medium))
                .accessibilityHidden(true)
            Text(L10n.s("Notes due"))
                .font(DroppyUI.bodyFont(.semibold))
            Text("\(notes.count)")
                .font(DroppyUI.number(10, .medium))
                .foregroundStyle(DroppyUI.amber.opacity(0.75))
            Spacer(minLength: 0)
            if collapsible {
                Image(systemName: "chevron.up")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(DroppyUI.amber)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Now / Next Card

    @ViewBuilder
    private var nowNextStrip: some View {
        let slots = calendar.nowAndNext(on: day, now: now)
        if let current = slots.current {
            liveHeroCard(current: current, next: slots.next)
        } else if let next = slots.next {
            upcomingHeroCard(next: next)
        } else if Calendar.current.isDate(day, inSameDayAs: now),
                  calendar.events(on: day).contains(where: { !$0.isHomeworkDeadline && !$0.isAllDay && $0.category != "sch-tutor-time" }),
                  let next = calendar.nextSchoolDay(after: day) {
            doneStrip(next)
        }
    }

    private func liveHeroCard(current: CalendarEntry, next: CalendarEntry?) -> some View {
        let tint = Color(hex: current.colorHex ?? DroppyUI.Palette.scheduleBlueHex)
        let pct = progress(current)
        let room = Self.splitLocation(current.location).room

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(tint)
                    .frame(width: 3, height: 14)

                Text(current.title)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .layoutPriority(1)

                if let room {
                    Text(room)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 100, alignment: .trailing)
                        .help(room)
                }

                Spacer(minLength: 4)

                Text(L10n.f("ends in %@", islandTimeLeft(current.end.timeIntervalSince(now))))
                    .font(DroppyUI.number(10.5, .medium))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .fixedSize()
            }

            HStack(spacing: 8) {
                Text(islandShortTime(current.start))
                    .font(DroppyUI.number(9.5, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize()

                CleanProgressBar(fraction: pct, tint: tint, height: 3.5)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: pct)

                Text(islandShortTime(current.end))
                    .font(DroppyUI.number(9.5, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize()
            }

            if let next {
                HStack(spacing: 6) {
                    // Without a fixed size this label was compressed to a
                    // sliver by a long lesson name, which read as a stray bar.
                    Text(L10n.s("Next"))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .fixedSize()
                    Text(next.title)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                        .layoutPriority(1)
                        .help(next.title)
                    Spacer(minLength: 4)
                    Text(L10n.f("%@ \u{00B7} in %@", islandShortTime(next.start), islandTimeLeft(next.start.timeIntervalSince(now))))
                        .font(DroppyUI.number(10, .regular))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.top, 1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: tint, highlighted: true, corner: 12)
        .help(current.title)
        .accessibilityElement(children: .combine)
    }

    private func upcomingHeroCard(next: CalendarEntry) -> some View {
        let tint = Color(hex: next.colorHex ?? DroppyUI.Palette.scheduleBlueHex)
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(tint)
                .frame(width: 3, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.s("Next"))
                    .font(DroppyUI.captionFont(.medium))
                    .foregroundStyle(DroppyUI.textTertiary)
                Text(next.title)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .layoutPriority(1)
            }

            Spacer(minLength: 6)

            Text(L10n.f("%@ \u{00B7} in %@", islandShortTime(next.start), islandTimeLeft(next.start.timeIntervalSince(now))))
                .font(DroppyUI.number(10.5, .medium))
                .foregroundStyle(tint)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: tint, highlighted: true, corner: 12)
        .help(next.title)
        .accessibilityElement(children: .combine)
    }

    private func doneStrip(_ next: (day: Date, entries: [CalendarEntry])) -> some View {
        let first = next.entries.first { $0.category != "sch-tutor-time" } ?? next.entries[0]
        let name = Self.dayName(next.day, relativeTo: day)
        return Button { jump(next.day) } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DroppyUI.mint)

                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s("Done for today"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.mint)
                    Text("\(first.title) · \(L10n.f("%@ \u{00B7} %@", name, islandShortTime(first.start)))")
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .notchSurface(tint: DroppyUI.mint, highlighted: true, corner: 12)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.f("Go to %@", name))
        .accessibilityHint(first.title)
        .help(first.title)
    }

    private func progress(_ event: CalendarEntry) -> Double {
        let total = event.end.timeIntervalSince(event.start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(event.start) / total))
    }

    // MARK: Category chips

    private func chips(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], active: ScheduleCategory?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                chip(L10n.s("All"), count: groups.reduce(0) { $0 + $1.entries.count }, tint: DroppyUI.Palette.scheduleBlue, value: nil, active: active)
                ForEach(groups, id: \.category) { group in
                    chip(L10n.s(group.category.title), count: group.entries.count, tint: tint(group.category), value: group.category, active: active)
                }
            }
            .padding(.horizontal, 1)
        }
        .frame(height: 21)
    }

    private func chip(_ title: String, count: Int, tint: Color, value: ScheduleCategory?, active: ScheduleCategory?) -> some View {
        let isOn = active == value
        return Button {
            withAnimation(reduceMotion ? nil : ListMotion.spring) { filter = value }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .foregroundStyle(isOn ? .white : DroppyUI.textSecondary)
                Text("\(count)")
                    .foregroundStyle(isOn ? .white.opacity(0.72) : DroppyUI.textTertiary)
            }
            .font(DroppyUI.bodyFont(isOn ? .semibold : .medium))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(height: 21)
            .background(isOn ? Color.white.opacity(0.13) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(L10n.f("%lld items", count))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Clean Timeline List

    private func sections(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], showsHeaders: Bool) -> some View {
        GeometryReader { proxy in
            let counts = groups.reduce(into: (regular: 0, breaks: 0)) { acc, g in
                if g.category == .breaks {
                    acc.breaks += g.entries.count
                } else {
                    acc.regular += g.entries.count
                }
            }
            let regularCount = CGFloat(counts.regular)
            let breakCount = CGFloat(counts.breaks)
            let totalRows = regularCount + breakCount
            let headers = showsHeaders ? CGFloat(groups.count) : 0
            let chrome = headers * Self.headerHeight
                + CGFloat(max(0, groups.count - 1)) * Self.sectionGap
                + Self.rowSpacing * max(0, totalRows - 1)
                + breakCount * Self.breakRowHeight
            let fitted = regularCount > 0 ? (proxy.size.height - chrome) / regularCount : Self.minRowHeight
            let rowHeight = min(Self.maxRowHeight, max(Self.minRowHeight, fitted))
            let upcoming = nextUp()

            ScrollViewReader { scroll in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: Self.sectionGap) {
                        ForEach(groups, id: \.category) { group in
                            let isBreakGroup = group.category == .breaks
                            VStack(alignment: .leading, spacing: Self.rowSpacing) {
                                if showsHeaders {
                                    Text(L10n.s(group.category.title))
                                        .font(DroppyUI.bodyFont(.semibold))
                                        .foregroundStyle(tint(group.category))
                                        .frame(height: Self.headerHeight)
                                        .padding(.leading, 2)
                                        .id("section-\(group.category.rawValue)")
                                        .transition(ListMotion.fade)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                ForEach(group.entries) { event in
                                    Group {
                                        if isBreakGroup {
                                            breakRow(event, isNext: event.id == upcoming?.id)
                                        } else {
                                            eventRow(event, isNext: event.id == upcoming?.id, height: rowHeight)
                                        }
                                    }
                                    .id(event.id)
                                    .transition(ListMotion.row)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 10)
                    .listMotion(value: groups.flatMap { $0.entries.map(\.id) } + [showsHeaders ? "headers" : "flat"])
                }
                .bottomScrollFade(fitted < Self.minRowHeight ? 16 : 0)
                .task(id: upcoming?.id) {
                    guard fitted < Self.minRowHeight,
                          let targetID = Self.autoScrollTarget(for: upcoming?.id, groups: groups, showsHeaders: showsHeaders) else {
                        return
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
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
        case .lesson: DroppyUI.Palette.scheduleBlue
        case .breaks, .event: .white.opacity(0.55)
        }
    }

    private func nextUp() -> CalendarEntry? {
        guard Calendar.current.isDate(day, inSameDayAs: now) else { return nil }
        return calendar.events(on: day)
            .filter { $0.category != "sch-tutor-time" && !$0.isHomeworkDeadline && !$0.isAllDay && $0.end > now }
            .min { $0.start < $1.start }
    }

    private func breakRow(_ event: CalendarEntry, isNext: Bool) -> some View {
        let isOver = !event.isAllDay && event.end <= now
        let isNow = isNext && event.start <= now

        return HStack(spacing: 8) {
            Text(islandShortTime(event.start))
                .font(DroppyUI.number(10, .regular))
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: Self.timeColumnWidth, alignment: .leading)

            Text(event.title)
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(isNow ? .white : DroppyUI.textTertiary)
                .lineLimit(1)
                .help(event.title)

            Spacer(minLength: 4)

            Text(L10n.f("%@ – %@", islandShortTime(event.start), islandShortTime(event.end)))
                .font(DroppyUI.number(10, .regular))
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize()
        }
        .padding(.horizontal, Self.rowInset)
        .frame(height: Self.breakRowHeight)
        .background(Color.white.opacity(isNext ? 0.06 : 0.025), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(isOver ? 0.42 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isNow ? L10n.s("Now") : (isOver ? L10n.s("Done") : ""))
    }

    private func eventRow(_ event: CalendarEntry, isNext: Bool, height: CGFloat) -> some View {
        let isDeadline = event.isHomeworkDeadline
        let isDone = isDeadline && store.isDone(event)
        let isOver = isDeadline ? isDone : !event.isAllDay && event.end <= now
        let isLate = isDeadline && !isDone && !event.isAllDay && event.start < now
        let isNow = isNext && event.start <= now
        let subjectTint = isDeadline ? DroppyUI.amber : Color(hex: event.colorHex ?? DroppyUI.Palette.scheduleBlueHex)
        let detail = isDeadline ? event.homeworkParts.subject : event.location
        let title = isDeadline ? event.homeworkDisplayTitle : event.title

        return HStack(spacing: 9) {
            // One fixed time column, so starts, ends and due times line up on
            // every row. Long 12-hour times scale instead of overflowing.
            VStack(alignment: .leading, spacing: 1) {
                if event.isAllDay {
                    Text(L10n.s("All day"))
                        .font(DroppyUI.captionFont(.medium))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                } else if isDeadline {
                    Text(isLate ? L10n.s("Late") : L10n.s("Due"))
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(isLate ? DroppyUI.test : DroppyUI.amber)
                        .lineLimit(1)
                    Text(islandShortTime(event.start))
                        .font(DroppyUI.number(10.5, .medium))
                        .foregroundStyle(isLate ? DroppyUI.test : DroppyUI.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    Text(islandShortTime(event.start))
                        .font(DroppyUI.number(11, .medium))
                        .foregroundStyle(isNext ? Color.white : Color.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(islandShortTime(event.end))
                        .font(DroppyUI.number(9.5, .regular))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(width: Self.timeColumnWidth, alignment: .leading)

            // One marker column for both the subject bar and the deadline
            // checkbox, so the title starts at the same x on every row.
            if isDeadline {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                        store.toggleHomeworkDone(event)
                    }
                } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13.5))
                        .foregroundStyle(isDone ? DroppyUI.mint : DroppyUI.amber.opacity(0.75))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: Self.markerColumnWidth, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.doneToggle(isDone: isDone, subject: event.homeworkDisplayTitle))
                .accessibilityValue(isDone ? L10n.s("Done") : L10n.s("To do"))
                .help(isDone ? L10n.s("Mark as not done") : L10n.s("Mark complete"))
            } else {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(subjectTint)
                    .frame(width: 2.5, height: max(18, height - 18))
                    .frame(width: Self.markerColumnWidth)
            }

            // Title & calm secondary detail
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .strikethrough(isDone)
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                    .help(title)

                if event.isAssessment || (detail?.isEmpty == false) {
                    HStack(spacing: 5) {
                        if event.isAssessment {
                            Text(L10n.s("TEST"))
                                .font(DroppyUI.captionFont(.bold))
                                .tracking(0.5)
                                .foregroundStyle(DroppyUI.test)
                                .fixedSize()
                        }
                        if let detail, !detail.isEmpty {
                            Text(detail)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.textSecondary)
                                .lineLimit(1)
                                .help(detail)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            if isNext {
                Text(isNow ? L10n.s("Now") : L10n.s("Next"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(isNow ? subjectTint : DroppyUI.Palette.scheduleToday)
                    .fixedSize()
            } else if isLate {
                Text(L10n.s("Overdue"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.test)
                    .fixedSize()
            }

            if let link = event.link, let provider = MeetingLinks.provider(for: link) {
                Button { MeetingLinks.join(link) } label: {
                    Text(L10n.s("Join"))
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .padding(.horizontal, 7)
                        .frame(height: 19)
                        .background(DroppyUI.mint.opacity(0.16), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Join %@ meeting: %@", provider, event.title))
                .help(L10n.f("Join %@ meeting", provider))
            }
        }
        .padding(.horizontal, Self.rowInset)
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: isNext ? subjectTint : nil, highlighted: isNext, corner: 10)
        .opacity(isOver ? 0.44 : 1)
        .animation(reduceMotion ? nil : ListMotion.quick, value: isNext)
        .animation(reduceMotion ? nil : ListMotion.quick, value: isOver)
        // Rows with a checkbox or a Join button keep their controls as separate
        // elements; plain rows read as one line.
        .accessibilityElement(children: isDeadline || event.link != nil ? .contain : .combine)
    }
}
