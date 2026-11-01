import SwiftUI

/// The island's landing tab: unified format with Hero Card (What's on Now / Next)
/// and Secondary Card (Homework, Notes, Focus metrics and upcoming schedule).
struct IslandTodayView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    @ObservedObject private var stats = SystemStatsService.shared
    let open: (NotchHUDView.Tab) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let entries = todayEntries(now)
            let dueSoon = dueSoonCount(now)

            IslandPageTemplate(
                icon: "sun.max.fill",
                iconTint: store.accentColor,
                title: "Today",
                subtitle: now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)),
                trailingHeader: {
                    HStack(spacing: 6) {
                        if stats.battery.hasBattery {
                            HStack(spacing: 3) {
                                Image(systemName: stats.battery.isCharging ? "bolt.fill" : "battery.75")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                                Text("\(stats.battery.level)%")
                                    .font(DroppyUI.font(8.5, .semibold))
                                    .foregroundStyle(DroppyUI.textSecondary)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.06), in: Capsule())
                        }
                    }
                },
                hero: {
                    nowHeroCard(now, entries: entries)
                },
                secondary: {
                    VStack(spacing: 8) {
                        // 3 Quick Metrics Row
                        HStack(spacing: 8) {
                            TodayMetric(
                                value: "\(dueSoon)",
                                label: "Homework",
                                detail: "Due by tomorrow",
                                valueColor: dueSoon > 0 ? DroppyUI.amber : DroppyUI.text
                            ) { open(.homework) }

                            Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1, height: 38)

                            TodayMetric(
                                value: "\(openNotes)",
                                label: "Notes",
                                detail: starredNotes > 0 ? "\(starredNotes) starred" : "None starred"
                            ) { open(.notes) }

                            Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1, height: 38)

                            TodayFocusTile(accent: store.accentColor) { open(.focus) }
                        }
                        .frame(maxWidth: .infinity)

                        Divider().overlay(Color.white.opacity(0.08))

                        // Next classes / schedule row
                        schoolRow(now, entries: entries)

                        Spacer(minLength: 0)

                        // Quick actions row
                        TodayQuickActions(store: store) { open($0) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            )
        }
    }

    // MARK: Hero Card

    @ViewBuilder
    private func nowHeroCard(_ now: Date, entries: [CalendarEntry]) -> some View {
        let current = entries.first { $0.start <= now && $0.end > now }
        let next = entries.first { $0.start > now }

        if current == nil && next == nil {
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(store.accentColor.opacity(0.8))
                Text(entries.isEmpty ? "No classes scheduled today" : "All classes completed for today")
                    .font(DroppyUI.font(12, .semibold))
                    .foregroundStyle(.white)
                Text("Enjoy the downtime or review your upcoming tasks")
                    .font(DroppyUI.font(9.5))
                    .foregroundStyle(DroppyUI.textSecondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let current {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Circle().fill(DroppyUI.mint).frame(width: 6, height: 6)
                                Text("HAPPENING NOW")
                                    .font(DroppyUI.font(7.5, .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(DroppyUI.mint)
                            }
                            Text(current.title)
                                .font(DroppyUI.font(14, .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if let location = current.location, !location.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "mappin.and.ellipse")
                                        .font(.system(size: 8))
                                    Text(location)
                                        .font(DroppyUI.font(9.5, .medium))
                                }
                                .foregroundStyle(DroppyUI.textSecondary)
                            }
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(shortTime(current.start)) – \(shortTime(current.end))")
                                .font(DroppyUI.font(9.5, .medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                            let remainingMins = max(1, Int((current.end.timeIntervalSince(now) / 60).rounded()))
                            Text("\(remainingMins)m left")
                                .font(DroppyUI.font(8.5, .bold))
                                .foregroundStyle(store.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(store.accentColor.opacity(0.18), in: Capsule())
                        }
                    }

                    // Progress bar
                    let total = max(1, current.end.timeIntervalSince(current.start))
                    let elapsed = min(total, max(0, now.timeIntervalSince(current.start)))
                    let fraction = elapsed / total

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(store.accentColor)
                                .frame(width: max(3, proxy.size.width * CGFloat(fraction)))
                        }
                    }
                    .frame(height: 4)
                } else if let next {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Circle().fill(store.accentColor).frame(width: 6, height: 6)
                                Text("NEXT UP \u{00B7} \(relative(from: now, to: next.start))")
                                    .font(DroppyUI.font(7.5, .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(store.accentColor)
                            }
                            Text(next.title)
                                .font(DroppyUI.font(14, .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if let location = next.location, !location.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "mappin.and.ellipse")
                                        .font(.system(size: 8))
                                    Text(location)
                                        .font(DroppyUI.font(9.5, .medium))
                                }
                                .foregroundStyle(DroppyUI.textSecondary)
                            }
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(shortTime(next.start)) – \(shortTime(next.end))")
                                .font(DroppyUI.font(9.5, .medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                    }
                }

                if current != nil, let next {
                    HStack(spacing: 6) {
                        Text("THEN:")
                            .font(DroppyUI.font(7.5, .bold))
                            .foregroundStyle(DroppyUI.textTertiary)
                        Text(next.title)
                            .font(DroppyUI.font(9, .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Text(shortTime(next.start))
                            .font(DroppyUI.font(8.5, .medium))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Helpers

    private func todayEntries(_ now: Date) -> [CalendarEntry] {
        let cal = Calendar.current
        return calendar.entries.filter { cal.isDate($0.start, inSameDayAs: now) }
            .sorted { $0.start < $1.start }
    }

    private func dueSoonCount(_ now: Date) -> Int {
        let deadline = now.addingTimeInterval(24 * 3600)
        return calendar.homework.filter {
            !store.isDone($0) && $0.start <= deadline
        }.count
    }

    private var openNotes: Int {
        store.notes.filter { !$0.isCompleted }.count
    }

    private var starredNotes: Int {
        store.notes.filter { $0.isImportant && !$0.isCompleted }.count
    }

    private func shortTime(_ date: Date) -> String {
        islandShortTime(date)
    }

    private func relative(from now: Date, to target: Date) -> String {
        let diff = max(0, Int((target.timeIntervalSince(now) / 60).rounded()))
        if diff < 60 {
            return "in \(diff)m"
        }
        let hours = diff / 60
        let mins = diff % 60
        return mins == 0 ? "in \(hours)h" : "in \(hours)h \(mins)m"
    }

    @ViewBuilder
    private func schoolRow(_ now: Date, entries: [CalendarEntry]) -> some View {
        let future = entries.filter { $0.start > now }
        if future.isEmpty {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(DroppyUI.mint)
                Text("Timetable clear for the rest of today")
                    .font(DroppyUI.font(9))
                    .foregroundStyle(DroppyUI.textSecondary)
                Spacer()
            }
        } else {
            HStack(spacing: 8) {
                Text("UPCOMING")
                    .font(DroppyUI.font(7.5, .bold))
                    .tracking(0.6)
                    .foregroundStyle(DroppyUI.textTertiary)
                ForEach(future.prefix(2)) { entry in
                    Button {
                        open(.calendar)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(store.accentColor)
                                .frame(width: 4, height: 4)
                            Text(entry.title)
                                .font(DroppyUI.font(8.5, .semibold))
                                .foregroundStyle(DroppyUI.textSecondary)
                                .lineLimit(1)
                            Text(shortTime(entry.start))
                                .font(DroppyUI.font(8))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }
                    }
                    .buttonStyle(DroppyPressStyle())
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: Supporting Today Components

struct TodayMetric: View {
    let value: String
    let label: String
    let detail: String
    var valueColor: Color = DroppyUI.text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(DroppyUI.display(16, .semibold))
                    .foregroundStyle(valueColor)
                Text(label)
                    .font(DroppyUI.font(9.5, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(detail)
                    .font(DroppyUI.font(7.5))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

struct TodayFocusTile: View {
    let accent: Color
    let action: () -> Void
    @ObservedObject private var pomodoro = PomodoroTimer.shared

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(islandClock(pomodoro.remaining))
                    .font(DroppyUI.display(16, .semibold))
                    .foregroundStyle(pomodoro.isRunning ? accent : DroppyUI.text)
                    .monospacedDigit()
                Text("Focus")
                    .font(DroppyUI.font(9.5, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(pomodoro.isRunning ? "Session running" : "Paused")
                    .font(DroppyUI.font(7.5))
                    .foregroundStyle(pomodoro.isRunning ? accent : DroppyUI.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

struct TodayQuickActions: View {
    @ObservedObject var store: DroppyStore
    let open: (NotchHUDView.Tab) -> Void

    var body: some View {
        HStack(spacing: 6) {
            actionPill(icon: "timer", title: "Focus") { open(.focus) }
            actionPill(icon: "checklist", title: "Tasks") { open(.homework) }
            actionPill(icon: "note.text", title: "Note") { open(.notes) }
            actionPill(icon: "gauge.with.dots.needle.bottom.50percent", title: "Stats") { open(.stats) }
            actionPill(icon: "doc.on.clipboard.fill", title: "Clips") { open(.clipboard) }
        }
        .frame(maxWidth: .infinity)
    }

    private func actionPill(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 8, weight: .bold))
                Text(title)
                    .font(DroppyUI.font(8, .semibold))
            }
            .foregroundStyle(DroppyUI.textSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.06), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
            }
        }
        .buttonStyle(DroppyPressStyle())
    }
}
