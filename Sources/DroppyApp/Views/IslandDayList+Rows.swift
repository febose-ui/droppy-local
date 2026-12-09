import SwiftUI

// The timetable itself: sections with their headers, the adaptive row heights,
// and each event row with its time column, colour bar, room and state.

extension IslandDayList {
    /// Rows share the space when they fit, up to a comfortable height; past the
    /// minimum row height the list scrolls.
    func sections(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], showsHeaders: Bool) -> some View {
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
                                        .font(DroppyUI.bodyFont(.semibold))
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
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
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

    func tint(_ category: ScheduleCategory) -> Color {
        switch category {
        case .test: DroppyUI.danger
        case .homework: DroppyUI.amber
        case .lesson: DroppyUI.Palette.lessonBlue
        case .breaks, .event: .white.opacity(0.55)
        }
    }

    /// The first timed entry still to come. Only today has a "next", and a
    /// homework deadline isn't something you're in.
    func nextUp() -> CalendarEntry? {
        guard Calendar.current.isDate(day, inSameDayAs: now) else { return nil }
        return calendar.events(on: day)
            .filter { $0.category != "sch-tutor-time" && !$0.isHomeworkDeadline && !$0.isAllDay && $0.end > now }
            .min { $0.start < $1.start }
    }

    func eventRow(_ event: CalendarEntry, isNext: Bool, height: CGFloat) -> some View {
        let isDeadline = event.isHomeworkDeadline
        let isDone = isDeadline && store.isDone(event)
        let isOver = isDeadline ? isDone : !event.isAllDay && event.end <= now
        let isLate = isDeadline && !isDone && !event.isAllDay && event.start < now
        let detail = isDeadline ? event.homeworkParts.subject : event.location

        return HStack(spacing: 8) {
            Group {
                if isDeadline {
                    Button {
                        withAnimation(DroppyUI.Motion.adaptive(.spring(response: 0.26, dampingFraction: 0.82), reduceMotion: reduceMotion)) { store.toggleHomeworkDone(event) }
                    } label: {
                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                            .font(DroppyUI.titleFont())
                            .foregroundStyle(isDone ? DroppyUI.mint : DroppyUI.whiteForeground(0.4))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityLabel(IslandAccessibility.doneToggle(isDone: isDone, subject: event.homeworkDisplayTitle))
                    .accessibilityValue(isDone ? L10n.s("Done") : L10n.s("To do"))
                    .help(isDone ? L10n.s("Mark as not done") : L10n.s("Mark complete"))
                } else {
                    Circle()
                        .fill(Color(hex: event.colorHex ?? "#3B82F6"))
                        .frame(width: 4, height: 4)
                }
            }
            .frame(width: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text(isDeadline ? event.homeworkDisplayTitle : event.title)
                    .font(DroppyUI.emphasisFont(.medium))
                    .strikethrough(isDone)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.whiteForeground(0.55))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if isNext {
                Text(event.start <= now ? L10n.s("Now") : L10n.s("Next"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.Palette.lessonBlue)
            }

            if let link = event.link, let provider = MeetingLinks.provider(for: link) {
                Button { MeetingLinks.join(link) } label: {
                    Text(L10n.s("Join"))
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .padding(.horizontal, DroppyUI.Space.sm)
                        .frame(height: 18)
                        .background(DroppyUI.mint.opacity(0.16), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Join %@ meeting: %@", provider, event.title))
                .help(L10n.f("Join %@ meeting", provider))
            }

            Text(isLate ? L10n.f("Overdue \u{00B7} %@", islandShortTime(event.start)) : timeLabel(event, isDeadline: isDeadline))
                .font(DroppyUI.bodyFont(isLate ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isLate ? DroppyUI.danger : DroppyUI.textSecondary)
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
        // The highlight and the dimming fade as the clock moves a lesson from
        // next to now to over, instead of switching on a tick.
        .animation(reduceMotion ? nil : ListMotion.quick, value: isNext)
        .animation(reduceMotion ? nil : ListMotion.quick, value: isOver)
    }

    func timeLabel(_ event: CalendarEntry, isDeadline: Bool) -> String {
        if event.isAllDay { return L10n.s("All day") }
        return isDeadline
            ? L10n.f("Due %@", islandShortTime(event.start))
            : L10n.f("%@ – %@", islandShortTime(event.start), islandShortTime(event.end))
    }
}
