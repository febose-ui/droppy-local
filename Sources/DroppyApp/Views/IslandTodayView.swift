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
}


enum ScheduleLoadState: Equatable {
    case loading
    case permissionDenied
    case ready

    init(accessDenied: Bool, isLoading: Bool, hasLoadedRange: Bool) {
        if accessDenied {
            self = .permissionDenied
        } else if isLoading || !hasLoadedRange {
            self = .loading
        } else {
            self = .ready
        }
    }
}

/// The island's landing tab: the selected day's timetable, filling the page.
/// The header steps one day at a time, jumps back to today, and shows homework due soon.
struct IslandTodayView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    @ObservedObject private var stats = SystemStatsService.shared
    let open: (NotchHUDView.Tab) -> Void

    @State private var selected: Date
    /// The category chip on show. Held here, not in the day list, because the
    /// list is replaced as the day changes and the choice should carry over.
    @State private var filter: ScheduleCategory?
    /// Which way the last step went, so the day slides in from that side.
    @State private var forward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `initialDay` lets snapshots open on another day; the island always starts on today.
    private let previewNow: Date?

    init(store: DroppyStore, calendar: CalendarService, open: @escaping (NotchHUDView.Tab) -> Void, initialDay: Date? = nil, previewNow: Date? = nil) {
        self.store = store
        self.calendar = calendar
        self.open = open
        self.previewNow = previewNow
        _selected = State(initialValue: initialDay ?? previewNow ?? Date())
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = previewNow ?? context.date
            let isToday = Calendar.current.isDate(selected, inSameDayAs: now)
            let pending = store.allHomework(calendar.homework).filter { !store.isDone($0) }
            let overdue = HomeworkBoard.overdueCount(pending, now: now)
            let dueSoon = HomeworkBoard.dueSoonCount(pending, now: now)
            let loadState = ScheduleLoadState(accessDenied: calendar.accessDenied,
                                              isLoading: calendar.isLoading,
                                              hasLoadedRange: calendar.loadedRange != nil)

            IslandPageTemplate(
                icon: "calendar",
                iconTint: store.accentColor,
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
                        batteryPill
                    }
                },
                card: {
                    if loadState == .ready {
                        VStack(spacing: 6) {
                            dayNavigationBar(now: now, isToday: isToday)
                            // A ZStack so the outgoing and incoming day overlap while
                            // one slides out and the other in, instead of sharing the
                            // card's height between them.
                            ZStack {
                                IslandDayList(store: store, calendar: calendar, day: selected, now: now,
                                              filter: $filter, jump: { go(to: $0) })
                                    .id(Calendar.current.startOfDay(for: selected))
                                    .transition(ListMotion.slide(forward: forward))
                            }
                        }
                    } else {
                        scheduleStateCard(loadState)
                    }
                }
            )
        }
        .task(id: CalendarService.islandWeekStart(containing: selected)) {
            await calendar.refresh(weekContaining: selected)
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
            HStack(spacing: DroppyUI.Space.sm) {
                ProgressView().controlSize(.small)
                Text(L10n.s("Loading schedule…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    /// Moves the page to `day`, sliding the new day in from the side it lies on.
    /// The direction is set first and the move follows on the next turn: a
    /// leaving view keeps the transition it was last drawn with, so both have
    /// to be settled before the animation starts or it would leave the wrong way.
    private func go(to day: Date) {
        let calendar = Calendar.current
        guard !calendar.isDate(day, inSameDayAs: selected) else { return }
        forward = calendar.startOfDay(for: day) > calendar.startOfDay(for: selected)
        DispatchQueue.main.async {
            withAnimation(ListMotion.animation(reduceMotion: reduceMotion)) { selected = day }
        }
    }

    private func homeworkUrgencyPill(overdue: Int, dueSoon: Int) -> some View {
        let segments = ScheduleHomeworkUrgency.segments(overdue: overdue, dueSoon: dueSoon)
        let tint = overdue > 0 ? DroppyUI.danger : DroppyUI.amber
        return HStack(spacing: 4) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if index > 0 {
                    Text("·")
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                HStack(spacing: 3) {
                    Image(systemName: segment.icon)
                        .font(DroppyUI.captionFont(.bold))
                    Text(segment.text)
                        .font(DroppyUI.captionFont(.semibold))
                }
                .foregroundStyle(segment.kind == .overdue ? DroppyUI.danger : DroppyUI.amber)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.Space.xxs)
        .background(tint.opacity(0.14), in: Capsule())
    }

    private func dayNavigationBar(now: Date, isToday: Bool) -> some View {
        HStack(spacing: ScheduleDayNavigationLayout.spacing) {
            dayStepButton("chevron.left", days: -1)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if isToday {
                    CapsText(L10n.s("Today"), tint: DroppyUI.info, size: 9)
                        .padding(.horizontal, DroppyUI.Space.s)
                        .padding(.vertical, DroppyUI.Space.xxs)
                        .background(DroppyUI.info.opacity(0.14), in: Capsule())
                }
                Text(selected.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            if !isToday {
                Button {
                    go(to: now)
                } label: {
                    Text(L10n.s("Today"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.whiteForeground(0.88))
                        .padding(.horizontal, DroppyUI.Space.m)
                        .frame(height: ScheduleDayNavigationLayout.returnTargetHeight)
                        .background(Color.white.opacity(0.09), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
            }
            dayStepButton("chevron.right", days: 1)
        }
        .frame(height: ScheduleDayNavigationLayout.targetSize)
    }

    private func dayStepButton(_ symbol: String, days: Int) -> some View {
        Button {
            guard let moved = Calendar.current.date(byAdding: .day, value: days, to: selected) else { return }
            go(to: moved)
        } label: {
            Image(systemName: symbol)
                .font(DroppyUI.bodyFont(.bold))
                .foregroundStyle(DroppyUI.whiteForeground(0.88))
                .frame(width: ScheduleDayNavigationLayout.targetSize, height: ScheduleDayNavigationLayout.targetSize)
                .background(Color.white.opacity(0.08), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(days < 0 ? L10n.s("Previous day") : L10n.s("Next day"))
        .keyboardShortcut(days < 0 ? .leftArrow : .rightArrow, modifiers: [])
        .help(days < 0 ? L10n.s("Previous day") : L10n.s("Next day"))
    }

    @ViewBuilder
    private var batteryPill: some View {
        if stats.battery.hasBattery {
            HStack(spacing: 3) {
                Image(systemName: stats.battery.symbolName)
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                Text(L10n.f("%lld%%", stats.battery.level))
                    .font(DroppyUI.captionFont(.semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(stats.battery.isCharging ? L10n.f("Battery %lld percent, charging", stats.battery.level) : L10n.f("Battery %lld percent", stats.battery.level))
            .padding(.horizontal, DroppyUI.Space.s)
            .padding(.vertical, DroppyUI.Space.xxs)
            .background(Color.white.opacity(0.06), in: Capsule())
        }
    }
}
