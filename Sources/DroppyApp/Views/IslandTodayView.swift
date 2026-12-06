import SwiftUI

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
                                go(to: now)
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

    private func dayStepButton(_ symbol: String, days: Int) -> some View {
        Button {
            guard let moved = Calendar.current.date(byAdding: .day, value: days, to: selected) else { return }
            go(to: moved)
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
