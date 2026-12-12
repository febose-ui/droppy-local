import SwiftUI

extension IslandDayList {
    /// Quiet, collapsible 1-line notes-due strip on lesson days so the timetable stays primary.
    func notesStrip(_ notes: [IslandNote], forceExpanded: Bool) -> some View {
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
    var nowNextStrip: some View {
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

}
