import AppKit
import SwiftUI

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

    @State var notesExpanded = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    static let minRowHeight: CGFloat = 38
    static let maxRowHeight: CGFloat = 44
    static let breakRowHeight: CGFloat = 26
    static let headerHeight: CGFloat = 17
    static let sectionGap: CGFloat = 8
    static let rowSpacing: CGFloat = 5
    /// One time column and one marker column for every row, so titles start at
    /// the same x whatever the row is (deadline, lesson or event).
    static let timeColumnWidth: CGFloat = 46
    static let markerColumnWidth: CGFloat = 22
    static let rowInset: CGFloat = 10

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
                        .accessibilityHidden(true)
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
                        Image(systemName: "checklist")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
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

}
