import SwiftUI

// The chrome above the timetable: notes due, the now/next strip, the done-for-today
// strip and the category chips. Members are internal because Swift scopes `private`
// to the file; the split would otherwise be impossible.

extension IslandDayList {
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
    func notesStrip(_ notes: [IslandNote]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "note.text").font(DroppyUI.captionFont(.bold))
                Text(L10n.s("NOTES DUE")).font(DroppyUI.captionFont(.bold)).tracking(0.6)
                if notes.count > 3 { Text(L10n.f("+%lld more", notes.count - 3)).font(DroppyUI.captionFont(.semibold)).opacity(0.7) }
            }
            .foregroundStyle(DroppyUI.amber)
            ForEach(notes.prefix(3)) { note in
                HStack(spacing: 8) {
                    Button {
                        withAnimation(DroppyUI.Motion.adaptive(.easeOut(duration: 0.15), reduceMotion: reduceMotion)) { store.toggleNoteCompleted(note.id) }
                    } label: {
                        Image(systemName: "circle").font(DroppyUI.emphasisFont()).foregroundStyle(DroppyUI.whiteForeground(0.4))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityLabel(IslandAccessibility.doneToggle(isDone: false, subject: note.text))
                    .help(L10n.s("Mark as done"))
                    Text(note.text)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let label = NoteDue.label(note, now: now) { DueChip(label: label, urgency: NoteDue.urgency(note, now: now)) }
                }
                .frame(height: 22)
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .padding(.vertical, DroppyUI.Space.sm)
        .background(DroppyUI.amber.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Now / Next

    /// "Now · Maths · ends in 23m" with a progress bar, and the lesson after
    /// it with how long until it starts. Only on today, only while there's
    /// something left.
    @ViewBuilder
    var nowNextStrip: some View {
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
    func doneStrip(_ next: (day: Date, entries: [CalendarEntry])) -> some View {
        let first = next.entries.first { $0.category != "sch-tutor-time" } ?? next.entries[0]
        let name = Self.dayName(next.day, relativeTo: day)
        return Button { jump(next.day) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(DroppyUI.mint).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Done for today").uppercased())
                        .font(DroppyUI.captionFont(.bold))
                        .tracking(0.6)
                        .foregroundStyle(DroppyUI.mint)
                    Text(first.title)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(L10n.f("%@ \u{00B7} %@", name, islandShortTime(first.start)))
                        .font(DroppyUI.bodyFont())
                        .monospacedDigit()
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .padding(.vertical, DroppyUI.Space.xs)
            .padding(.horizontal, DroppyUI.Space.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .frame(minHeight: IslandDayList.doneStripHeight())
        .accessibilityLabel(L10n.f("Go to %@", name))
    }

    func progress(_ event: CalendarEntry) -> Double {
        let total = event.end.timeIntervalSince(event.start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(event.start) / total))
    }

    func slot(_ label: String, _ event: CalendarEntry, detail: String, progress: Double?, emphasised: Bool) -> some View {
        let tint = Color(hex: event.colorHex ?? "#3B82F6")
        return HStack(spacing: 7) {
            Text(label.uppercased())
                .font(DroppyUI.captionFont(.bold))
                .tracking(0.5)
                .foregroundStyle(label == L10n.s("Now") ? DroppyUI.Palette.lessonBlue : DroppyUI.textTertiary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 36, alignment: .leading)
            Text(event.title)
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            Text(detail)
                .font(DroppyUI.bodyFont(.medium))
                .monospacedDigit()
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(emphasised ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .bottom) {
            if let progress {
                GeometryReader { proxy in
                    Capsule().fill(Color.white.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule().fill(tint).frame(width: proxy.size.width * progress)
                        }
                }
                .frame(height: 2)
                .padding(.horizontal, DroppyUI.Space.sm)
                .padding(.bottom, DroppyUI.Space.xxs)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: progress)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .help(event.title)
    }

    func chips(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], active: ScheduleCategory?) -> some View {
        HStack(spacing: 2) {
            chip(L10n.s("All"), count: groups.reduce(0) { $0 + $1.entries.count }, tint: .white, value: nil, active: active)
            ForEach(groups, id: \.category) { group in
                chip(group.category.title, count: group.entries.count, tint: tint(group.category), value: group.category, active: active)
            }
        }
    }

    func chip(_ title: String, count: Int, tint: Color, value: ScheduleCategory?, active: ScheduleCategory?) -> some View {
        let isOn = active == value
        return Button {
            withAnimation(reduceMotion ? nil : ListMotion.spring) { filter = value }
        } label: {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(isOn ? .white : DroppyUI.whiteForeground(0.55))
                Text("\(count)").foregroundStyle(isOn ? tint : DroppyUI.whiteForeground(0.34))
            }
            .font(DroppyUI.bodyFont(.medium))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, DroppyUI.Space.sm)
            .frame(height: 22)
            .background(isOn ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
