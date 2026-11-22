import SwiftUI

/// The island's landing tab: the selected day's timetable, filling the page.
/// The header steps one day at a time, jumps back to today, and shows homework due soon.
struct IslandTodayView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    @ObservedObject private var stats = SystemStatsService.shared
    let open: (NotchHUDView.Tab) -> Void

    @State private var selected: Date

    /// `initialDay` lets snapshots open on another day; the island always starts on today.
    init(store: DroppyStore, calendar: CalendarService, open: @escaping (NotchHUDView.Tab) -> Void, initialDay: Date? = nil) {
        self.store = store
        self.calendar = calendar
        self.open = open
        _selected = State(initialValue: initialDay ?? Date())
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let isToday = Calendar.current.isDate(selected, inSameDayAs: now)
            let pending = store.allHomework(calendar.homework).filter { !store.isDone($0) }
            let overdue = HomeworkBoard.overdueCount(pending, now: now)
            let dueSoon = HomeworkBoard.dueSoonCount(pending, now: now)

            IslandPageTemplate(
                icon: "calendar",
                iconTint: store.accentColor,
                title: L10n.s("Schedule"),
                subtitle: isToday ? L10n.f("Today \u{00B7} %@", selected.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) : selected.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)),
                trailingHeader: {
                    HStack(spacing: 6) {
                        // Overdue work wins the one pill slot: it needs you more,
                        // and calling it "due soon" after the deadline is wrong.
                        if overdue > 0 || dueSoon > 0 {
                            Button {
                                open(.homework)
                            } label: {
                                if overdue > 0 {
                                    TagPill(text: L10n.f("%lld overdue", overdue), tint: DroppyUI.test)
                                } else {
                                    TagPill(text: L10n.f("%lld due soon", dueSoon), tint: DroppyUI.amber)
                                }
                            }
                            .buttonStyle(DroppyPressStyle())
                            .accessibilityLabel(overdue > 0
                                ? L10n.f("%lld overdue, open Homework", overdue)
                                : L10n.f("%lld due soon, open Homework", dueSoon))
                        }
                        if !isToday {
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) { selected = now }
                            } label: {
                                Text(L10n.s("Today"))
                                    .font(DroppyUI.font(8, .semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(DroppyPressStyle())
                        }
                        dayStepButton("chevron.left", days: -1)
                        dayStepButton("chevron.right", days: 1)
                        batteryPill
                    }
                },
                card: {
                    IslandDayList(store: store, calendar: calendar, day: selected, now: now)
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

    // MARK: Header controls

    private func dayStepButton(_ symbol: String, days: Int) -> some View {
        Button {
            guard let moved = Calendar.current.date(byAdding: .day, value: days, to: selected) else { return }
            withAnimation(.easeOut(duration: 0.14)) { selected = moved }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 18, height: 18)
                .background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(days < 0 ? L10n.s("Previous day") : L10n.s("Next day"))
    }

    @ViewBuilder
    private var batteryPill: some View {
        if stats.battery.hasBattery {
            HStack(spacing: 3) {
                Image(systemName: stats.battery.symbolName)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                Text(L10n.f("%lld%%", stats.battery.level))
                    .font(DroppyUI.font(8.5, .semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(stats.battery.isCharging ? L10n.f("Battery %lld percent, charging", stats.battery.level) : L10n.f("Battery %lld percent", stats.battery.level))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.06), in: Capsule())
        }
    }
}
