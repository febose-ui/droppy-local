import SwiftUI

extension IslandDayList {
    // MARK: Category chips

    func chips(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], active: ScheduleCategory?) -> some View {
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

    func sections(_ groups: [(category: ScheduleCategory, entries: [CalendarEntry])], showsHeaders: Bool) -> some View {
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
                .mask {
                    if fitted < Self.minRowHeight {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: 8)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 16)
                        }
                    } else {
                        Color.black
                    }
                }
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
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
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
