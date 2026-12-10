import SwiftUI

// The day timetable on the Today screen (`IslandTodayView`). It reads the shared
// `CalendarService` and takes `now` from Today's clock, so "Now", "Next" and
// dimming stay current. Rows and section layout live in IslandDayList+Rows.swift,
// the strips and category chips in IslandDayList+Strips.swift.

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

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// Smallest row that still fits a time, a subject and a room. The heights
    /// follow Dynamic Type: a row is two lines of scaled text, and SwiftUI
    /// text overflows a fixed frame instead of clipping — unscaled heights at
    /// accessibility sizes made adjacent rows collide. Taller rows mean fewer
    /// fit at once, which the list already handles by scrolling.
    static var minRowHeight: CGFloat { 34 * DroppyUI.typeScale }
    static var maxRowHeight: CGFloat { 46 * DroppyUI.typeScale }
    static var headerHeight: CGFloat { 18 * DroppyUI.typeScale }
    static let sectionGap: CGFloat = 6
    /// How far the current row's highlight reaches past the text column.
    static let highlightInset: CGFloat = 10

    var body: some View {
        let groups = calendar.scheduleGroups(on: day)
        // A category the newly browsed day doesn't have falls back to everything.
        let active = groups.contains { $0.category == filter } ? filter : nil

        let notes = Self.notesDue(store.notes, on: day, now: now)
        if groups.isEmpty {
            // A day with no lessons can still hold the "done for today" strip,
            // the notes due and the next school day's preview. At accessibility
            // type that is taller than the card, so it scrolls like the
            // timetable instead of overflowing into the day-navigation bar.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    if !notes.isEmpty { notesStrip(notes) }
                    noSchedule
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .bottomScrollFade(18)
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
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sun.max.fill")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.amber)
                    Text(L10n.f("No school on %@", day.formatted(.dateTime.weekday(.wide))))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.whiteForeground(0.85))
                }
                .padding(.leading, DroppyUI.Space.xxs)
                nextDayPreview(next)
            }
            .frame(maxWidth: .infinity, alignment: .top)
        } else {
            EmptyState(
                icon: "calendar",
                title: L10n.f("No schedule for %@", day.formatted(.dateTime.weekday(.wide)))
            )
        }
    }

    /// Lessons worth previewing: breaks, lunch and registration are left out.
    static func previewLessons(_ entries: [CalendarEntry]) -> [CalendarEntry] {
        entries.filter { !["sch-tutor-time", "sch-break", "sch-lunch"].contains($0.category ?? "") && !$0.isHomeworkDeadline }
    }

    /// The preview's time gutter. It is sized for a five-character "11:30", so
    /// it has to grow with Dynamic Type or the digits wrap onto two lines.
    static func lessonTimeColumnWidth(scale: CGFloat = DroppyUI.typeScale) -> CGFloat {
        38 * scale
    }

    /// "Done for today" is three lines of text; a fixed 44pt box clipped it
    /// into the day-navigation bar once the text scaled.
    static func doneStripHeight(scale: CGFloat = DroppyUI.typeScale) -> CGFloat {
        44 * scale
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
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(name.uppercased())
                        .font(DroppyUI.captionFont(.bold))
                        .tracking(0.6)
                        .foregroundStyle(DroppyUI.info)
                    Text(L10n.f("from %@", islandShortTime(first.start)))
                        .font(DroppyUI.bodyFont(.medium))
                        .monospacedDigit()
                        .foregroundStyle(DroppyUI.textSecondary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(DroppyUI.captionFont(.bold))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                ForEach(shown) { lesson in
                    HStack(spacing: 8) {
                        Text(islandShortTime(lesson.start))
                            .font(DroppyUI.bodyFont(.medium))
                            .monospacedDigit()
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                            .frame(width: Self.lessonTimeColumnWidth(), alignment: .leading)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color(hex: lesson.colorHex ?? DroppyUI.accentHex))
                            .frame(width: 3, height: 14)
                        Text(lesson.title)
                            .font(DroppyUI.emphasisFont(.medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let location = lesson.location {
                            Text(location.components(separatedBy: " \u{00B7} ").first ?? location)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.textTertiary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                if lessons.count > shown.count {
                    Text(L10n.f("+%lld more", lessons.count - shown.count))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .padding(.leading, 46)
                }
                if !due.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "checklist").font(DroppyUI.captionFont(.bold))
                        Text(due.count == 1
                             ? L10n.f("Due %@: %@", name, due[0].homeworkDisplayTitle)
                             : L10n.f("%lld homework due %@", due.count, name))
                            .font(DroppyUI.bodyFont(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.top, DroppyUI.Space.xxs)
                }
            }
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.vertical, DroppyUI.Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    .font(DroppyUI.bodyFont(.semibold))
                Image(systemName: "chevron.right").font(DroppyUI.captionFont(.bold))
            }
            .foregroundStyle(DroppyUI.whiteForeground(0.85))
            .padding(.horizontal, DroppyUI.Space.m)
            .frame(height: 24)
            .background(Color.white.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .padding(.top, DroppyUI.Space.xs)
        .accessibilityLabel(L10n.f("Go to %@", name))
    }

    /// "Tomorrow" when `date` is the day after `reference`, else the weekday.
    static func dayName(_ date: Date, relativeTo reference: Date, calendar: Calendar = .current) -> String {
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: reference), calendar.isDate(date, inSameDayAs: tomorrow) {
            return L10n.s("Tomorrow")
        }
        return date.formatted(.dateTime.weekday(.wide))
    }
}
