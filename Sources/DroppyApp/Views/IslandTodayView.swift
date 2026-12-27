import SwiftUI

enum ScheduleHomeworkUrgency {
    enum Kind: Equatable {
        case overdue, dueSoon
    }

    struct Segment: Equatable {
        let kind: Kind
        let count: Int

        var icon: String {
            switch kind {
            case .overdue: "exclamationmark.circle.fill"
            case .dueSoon: "clock"
            }
        }

        var text: String {
            switch kind {
            case .overdue: L10n.f("%lld overdue", count)
            case .dueSoon: L10n.f("%lld due soon", count)
            }
        }
    }

    static func segments(overdue: Int, dueSoon: Int) -> [Segment] {
        [
            overdue > 0 ? Segment(kind: .overdue, count: overdue) : nil,
            dueSoon > 0 ? Segment(kind: .dueSoon, count: dueSoon) : nil,
        ].compactMap { $0 }
    }

    static func accessibilityLabel(overdue: Int, dueSoon: Int) -> String? {
        switch (overdue > 0, dueSoon > 0) {
        case (true, true):
            L10n.f("%lld overdue · %lld due soon, open Homework", overdue, dueSoon)
        case (true, false):
            L10n.f("%lld overdue, open Homework", overdue)
        case (false, true):
            L10n.f("%lld due soon, open Homework", dueSoon)
        case (false, false):
            nil
        }
    }
}

enum ScheduleDayNavigationLayout {
    static let targetSize: CGFloat = 28
    static let spacing: CGFloat = 8
    static let returnTargetHeight: CGFloat = 24
    /// The "Today" return control keeps its slot even while it is hidden, so
    /// stepping off today never shifts the centred date.
    static let returnTargetWidth: CGFloat = 52
}

/// Isolated observer for battery updates so SystemStatsService CPU/memory ticks
/// never invalidate the Schedule timetable, week strip, or even this pill.
private struct ScheduleBatteryPill: View {
    @State private var battery = SystemStatsService.shared.battery

    var body: some View {
        Group {
            if battery.hasBattery {
                HStack(spacing: 3) {
                    Image(systemName: battery.symbolName)
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                    Text(L10n.f("%lld%%", battery.level))
                        .font(DroppyUI.number(9, .medium))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(battery.isCharging ? L10n.f("Battery %lld percent, charging", battery.level) : L10n.f("Battery %lld percent", battery.level))
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06), in: Capsule())
            }
        }
        .onReceive(SystemStatsService.shared.$battery.removeDuplicates()) { battery = $0 }
    }
}

/// The island's landing tab: clean week strip, understated Now/Next card,
/// and calm typographic timetable rows.
struct IslandTodayView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    let open: (NotchHUDView.Tab) -> Void

    @State private var selected: Date
    /// The category chip on show. Held here, not in the day list, because the
    /// list is replaced as the day changes and the choice should carry over.
    @State private var filter: ScheduleCategory?
    /// Which way the last step went, so the day slides in from that side.
    @State private var forward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.snapshotNow) private var snapshotNow

    /// `initialDay` lets snapshots open on another day; the island always starts on today.
    private let previewNow: Date?
    private let initialDay: Date?

    init(store: DroppyStore, calendar: CalendarService, open: @escaping (NotchHUDView.Tab) -> Void, initialDay: Date? = nil, previewNow: Date? = nil) {
        self.store = store
        self.calendar = calendar
        self.open = open
        self.previewNow = previewNow
        self.initialDay = initialDay
        _selected = State(initialValue: initialDay ?? previewNow ?? Date())
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = snapshotNow ?? previewNow ?? context.date
            let isToday = Calendar.current.isDate(selected, inSameDayAs: now)
            let pending = store.allHomework(from: calendar).filter { !store.isDone($0) }
            let overdue = HomeworkBoard.overdueCount(pending, now: now)
            let dueSoon = HomeworkBoard.dueSoonCount(pending, now: now)
            let loadState = ScheduleLoadState(accessDenied: calendar.accessDenied,
                                              isLoading: calendar.isLoading,
                                              hasLoadedRange: calendar.loadedRange != nil)

            IslandPageTemplate(
                icon: "calendar",
                iconTint: NotchHUDView.Tab.today.tint,
                title: L10n.s("Schedule"),
                subtitle: "",
                trailingHeader: {
                    HStack(spacing: 6) {
                        if !ScheduleHomeworkUrgency.segments(overdue: overdue, dueSoon: dueSoon).isEmpty {
                            Button {
                                open(.homework)
                            } label: {
                                homeworkUrgencyPill(overdue: overdue, dueSoon: dueSoon)
                            }
                            .buttonStyle(DroppyPressStyle())
                            .accessibilityLabel(ScheduleHomeworkUrgency.accessibilityLabel(overdue: overdue, dueSoon: dueSoon) ?? L10n.s("Homework"))
                        }
                        ScheduleBatteryPill()
                    }
                },
                card: {
                    if loadState == .ready {
                        VStack(spacing: 8) {
                            dayNavigationBar(now: now, isToday: isToday)
                            weekStrip(now: now)
                            ZStack {
                                IslandDayList(store: store, calendar: calendar, day: selected, now: now,
                                              filter: $filter, jump: { go(to: $0) })
                                    .id(Calendar.current.startOfDay(for: selected))
                                    .transition(reduceMotion ? .opacity : ListMotion.slide(forward: forward))
                            }
                        }
                    } else {
                        scheduleStateCard(loadState)
                    }
                }
            )
            .environment(\.colorScheme, .dark)
        }
        .task(id: CalendarService.islandWeekStart(containing: selected)) {
            await calendar.refresh(weekContaining: selected)
        }
        .onAppear {
            if initialDay == nil, let snapshotNow { selected = snapshotNow }
        }
        .onChange(of: calendar.accessGranted) { _, granted in
            guard granted else { return }
            Task { await calendar.refresh(weekContaining: selected) }
        }
    }

    @ViewBuilder
    private func scheduleStateCard(_ state: ScheduleLoadState) -> some View {
        switch state {
        case .loading:
            QuietLoadingState(title: L10n.s("Loading schedule…"))
        case .permissionDenied:
            EmptyState(
                icon: "calendar.badge.exclamationmark",
                title: L10n.s("Calendar access is off"),
                subtitle: L10n.s("Droppy can't read your timetable or Calendar events. Turn access on, then retry."),
                actionTitle: L10n.s("Open Permissions"),
                action: {
                    NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.permissions)
                },
                secondaryActionTitle: L10n.s("Retry"),
                secondaryAction: {
                    Task { await calendar.refresh(weekContaining: selected) }
                }
            )
        case .ready:
            EmptyView()
        }
    }

    // MARK: Header controls

    private func go(to day: Date) {
        let cal = Calendar.current
        guard !cal.isDate(day, inSameDayAs: selected) else { return }
        forward = cal.startOfDay(for: day) > cal.startOfDay(for: selected)
        DispatchQueue.main.async {
            withAnimation(ListMotion.animation(reduceMotion: reduceMotion)) { selected = day }
        }
    }

    private func homeworkUrgencyPill(overdue: Int, dueSoon: Int) -> some View {
        let segments = ScheduleHomeworkUrgency.segments(overdue: overdue, dueSoon: dueSoon)
        let tint = overdue > 0 ? DroppyUI.test : DroppyUI.amber
        return HStack(spacing: 4) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if index > 0 {
                    Text("·")
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                HStack(spacing: 3) {
                    Image(systemName: segment.icon)
                        .font(.system(size: 8, weight: .bold))
                        .accessibilityHidden(true)
                    Text(segment.text)
                        .font(DroppyUI.captionFont(.semibold))
                }
                .foregroundStyle(segment.kind == .overdue ? DroppyUI.test : DroppyUI.amber)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .liquidGlassPill(in: Capsule(style: .continuous), tint: tint, interactive: true, darkVeil: 0.14)
    }

    private func dayNavigationBar(now: Date, isToday: Bool) -> some View {
        HStack(spacing: ScheduleDayNavigationLayout.spacing) {
            Text(selected.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(isToday ? L10n.s("Today") : "")
            HStack(spacing: 4) {
                dayStepButton("chevron.left", days: -1)
                todayReturnButton(now: now, isToday: isToday)
                dayStepButton("chevron.right", days: 1)
            }
        }
        .frame(height: ScheduleDayNavigationLayout.targetSize)
    }

    /// The way back to today. Its slot is always there so stepping off today
    /// never shifts the navigation controls.
    @ViewBuilder
    private func todayReturnButton(now: Date, isToday: Bool) -> some View {
        if isToday {
            Text(L10n.s("Today"))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.Palette.scheduleToday.opacity(0.84))
                .lineLimit(1)
                .frame(width: ScheduleDayNavigationLayout.returnTargetWidth,
                       height: ScheduleDayNavigationLayout.returnTargetHeight)
                .liquidGlassPill(
                    in: Capsule(style: .continuous),
                    tint: DroppyUI.Palette.scheduleBlue,
                    interactive: false,
                    darkVeil: 0.12
                )
                .accessibilityHidden(true)
        } else {
            Button {
                go(to: now)
            } label: {
                Text(L10n.s("Today"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.Palette.scheduleToday)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .frame(height: ScheduleDayNavigationLayout.returnTargetHeight)
                    .liquidGlassPill(
                        in: Capsule(style: .continuous),
                        tint: DroppyUI.Palette.scheduleBlue,
                        interactive: true,
                        darkVeil: 0.16
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .frame(width: ScheduleDayNavigationLayout.returnTargetWidth,
                   height: ScheduleDayNavigationLayout.returnTargetHeight)
        }
    }

    /// Clean, borderless 7-day strip using cached weekday symbols and
    /// zero-allocation event presence checks.
    private func weekStrip(now: Date) -> some View {
        let cal = Calendar.current
        let symbols = cal.shortWeekdaySymbols
        let monday = CalendarService.islandWeekStart(containing: selected)

        return HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                if let date = cal.date(byAdding: .day, value: offset, to: monday) {
                    let isSelected = cal.isDate(date, inSameDayAs: selected)
                    let isToday = cal.isDate(date, inSameDayAs: now)
                    let hasEvents = calendar.hasScheduleEvents(on: date)
                    let weekdayIndex = max(0, min(symbols.count - 1, cal.component(.weekday, from: date) - 1))
                    let weekdayLabel = symbols[weekdayIndex].prefix(3).uppercased()
                    let dayNumber = cal.component(.day, from: date)

                    Button {
                        go(to: date)
                    } label: {
                        VStack(spacing: 1.5) {
                            Text(weekdayLabel)
                                .font(DroppyUI.captionFont(.semibold))
                                .tracking(0.3)
                                .foregroundStyle(
                                    isSelected ? Color.white.opacity(0.82)
                                        : isToday ? DroppyUI.Palette.scheduleToday
                                        : DroppyUI.textTertiary
                                )
                            Text("\(dayNumber)")
                                .font(DroppyUI.display(12, isSelected || isToday ? .semibold : .medium).monospacedDigit())
                                .foregroundStyle(
                                    isSelected ? Color.white
                                        : isToday ? DroppyUI.Palette.scheduleTodayText
                                        : hasEvents ? Color.white.opacity(0.86) : DroppyUI.textTertiary
                                )
                            Circle()
                                .fill(
                                    hasEvents
                                        ? (isSelected ? Color.white.opacity(0.8) : (isToday ? DroppyUI.Palette.scheduleBlue : Color.white.opacity(0.28)))
                                        : Color.clear
                                )
                                .frame(width: 3, height: 3)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background {
                            if isSelected {
                                let tileShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                                ZStack {
                                    tileShape.fill(
                                        LinearGradient(
                                            colors: [DroppyUI.Palette.scheduleSelection, DroppyUI.Palette.scheduleBlue],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    tileShape.fill(
                                        LinearGradient(
                                            colors: [.white.opacity(0.24), .clear],
                                            startPoint: .top,
                                            endPoint: .center
                                        )
                                    )
                                    tileShape.strokeBorder(
                                        LiquidGlassRim.pill(tint: .white),
                                        lineWidth: 0.8
                                    )
                                }
                                .shadow(color: DroppyUI.Palette.scheduleBlue.opacity(0.32), radius: 8, y: 2)
                            } else if isToday {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(DroppyUI.Palette.scheduleBlue.opacity(0.12))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(DroppyUI.Palette.scheduleBlue.opacity(0.24), lineWidth: 0.75)
                                    }
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .accessibilityValue(isToday ? L10n.s("Today") : "")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func dayStepButton(_ symbol: String, days: Int) -> some View {
        Button {
            guard let moved = Calendar.current.date(byAdding: .day, value: days, to: selected) else { return }
            go(to: moved)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
                .frame(width: ScheduleDayNavigationLayout.targetSize, height: ScheduleDayNavigationLayout.targetSize)
                .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.20)
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .keyboardShortcut(days < 0 ? .leftArrow : .rightArrow, modifiers: [])
        .accessibilityLabel(days < 0 ? L10n.s("Previous day") : L10n.s("Next day"))
        .help(days < 0 ? L10n.s("Previous day") : L10n.s("Next day"))
    }
}

extension IslandDayList {
    static func lessonTimeColumnWidth(scale: CGFloat = DroppyUI.typeScale) -> CGFloat { 38 * scale }
    static func doneStripHeight(scale: CGFloat = DroppyUI.typeScale) -> CGFloat { 44 * scale }
}
