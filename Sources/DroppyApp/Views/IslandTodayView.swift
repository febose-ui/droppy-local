import SwiftUI

/// The island's landing tab: one glance at the day — what's on now, what's
/// next, homework pressure, the pinned note and quick actions into the other tabs.
struct IslandTodayView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    @ObservedObject private var stats = SystemStatsService.shared
    let open: (NotchHUDView.Tab) -> Void
    var openTool: ((NotchHUDView.ToolView) -> Void)? = nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            // Share the sorted timetable between the current class and school summary.
            let entries = todayEntries(now)
            let dueSoon = dueSoonCount(now)
            VStack(alignment: .leading, spacing: 10) {
                header(now)
                nowCard(now, entries: entries)
                HStack(spacing: 12) {
                    TodayMetric(
                        value: "\(dueSoon)",
                        label: "Homework",
                        detail: "Due by tomorrow",
                        valueColor: dueSoon > 0 ? DroppyUI.amber : DroppyUI.text
                    ) { open(.homework) }
                    metricDivider
                    TodayMetric(
                        value: "\(openNotes)",
                        label: "Notes",
                        detail: starredNotes > 0 ? "\(starredNotes) starred" : "None starred"
                    ) { open(.notes) }
                    metricDivider
                    TodayFocusTile(accent: store.accentColor) { open(.focus) }
                }
                if let test = calendar.upcomingTests(after: now).first(where: { !store.isDone($0) && $0.start < now.addingTimeInterval(7 * 24 * 3600) }) {
                    testRow(test)
                }
                Divider().overlay(DroppyUI.stroke)
                schoolRow(now, entries: entries)
                if let note = store.pinnedNote {
                    pinnedRow(note)
                }
                systemStatsCard
                TodayQuickActions(store: store) { open($0) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: System Stats

    private var systemStatsCard: some View {
        Button {
            openTool?(.stats)
        } label: {
            VStack(spacing: 8) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(store.accentColor)
                    Text("SYSTEM")
                        .font(DroppyUI.font(7.5, .bold))
                        .tracking(0.6)
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                Spacer()
                if stats.battery.hasBattery {
                    HStack(spacing: 4) {
                        if stats.battery.isCharging {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(DroppyUI.mint)
                        }
                        Text(stats.battery.statusDescription)
                            .font(DroppyUI.font(8.5, .medium))
                            .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textSecondary)
                    }
                }
            }

            HStack(spacing: 12) {
                if stats.battery.hasBattery {
                    statGauge(
                        icon: stats.battery.isCharging ? "bolt.fill" : "battery.75",
                        iconColor: stats.battery.isCharging ? DroppyUI.mint : (stats.battery.level < 20 ? DroppyUI.test : DroppyUI.textSecondary),
                        title: "\(stats.battery.level)%",
                        subtitle: "Battery",
                        progress: Double(stats.battery.level) / 100.0,
                        tint: stats.battery.isCharging ? DroppyUI.mint : (stats.battery.level < 20 ? DroppyUI.test : DroppyUI.mint)
                    )
                }

                statGauge(
                    icon: "cpu",
                    iconColor: DroppyUI.textSecondary,
                    title: "\(Int((stats.cpuUsageFraction * 100).rounded()))%",
                    subtitle: "CPU",
                    progress: min(1.0, max(0.02, stats.cpuUsageFraction)),
                    tint: store.accentColor
                )

                statGauge(
                    icon: "memorychip",
                    iconColor: DroppyUI.textSecondary,
                    title: stats.memory.formatted,
                    subtitle: "Memory",
                    progress: min(1.0, max(0.02, stats.memory.fraction)),
                    tint: Color(hex: "#64D2FF")
                )
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DroppyUI.card)
                .overlay {
                    LinearGradient(
                        colors: [.white.opacity(0.05), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.12), location: 0),
                            .init(color: .white.opacity(0.04), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
        }
        .buttonStyle(DroppyPressStyle())
        .help("Click to view past 5 minutes system graphs")
    }

    private func statGauge(icon: String, iconColor: Color, title: String, subtitle: String, progress: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(iconColor)
                Text(title)
                    .font(DroppyUI.font(9.5, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(2, proxy.size.width * CGFloat(progress)))
                        .animation(.easeOut(duration: 0.35), value: progress)
                }
            }
            .frame(height: 3)

            Text(subtitle)
                .font(DroppyUI.font(7.5, .medium))
                .foregroundStyle(DroppyUI.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

        // MARK: Header

    private var metricDivider: some View {
        Rectangle().fill(DroppyUI.stroke).frame(width: 1, height: 48)
    }

    private func header(_ now: Date) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Today")
                .font(DroppyUI.display(18, .semibold))
                .foregroundStyle(DroppyUI.text)
            Spacer()
            Text(now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.textSecondary)
        }
    }

    private func testRow(_ test: CalendarEntry) -> some View {
        Button { open(.homework) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(test.start.formatted(.dateTime.weekday(.abbreviated)))
                    .font(DroppyUI.font(10, .medium))
                    .foregroundStyle(DroppyUI.test)
                Text(test.homeworkParts.title)
                    .font(DroppyUI.font(11))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .help("Open upcoming test")
    }

    // MARK: Now / next

    @ViewBuilder
    private func nowCard(_ now: Date, entries: [CalendarEntry]) -> some View {
        let current = entries.first { $0.start <= now && $0.end > now }
        let next = entries.first { $0.start > now }

        if current == nil && next == nil {
            HStack(spacing: 6) {
                Text(entries.isEmpty ? "No classes scheduled today" : "No more classes today")
                    .font(DroppyUI.font(11))
                    .foregroundStyle(DroppyUI.textSecondary)
                Spacer()
                Button("Calendar") { open(.calendar) }
                    .font(DroppyUI.font(10))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .buttonStyle(DroppyPressStyle())
            }
        } else {
            Button { open(.calendar) } label: {
                HStack(spacing: 10) {
                    if let current {
                        entryBlock(current, eyebrow: "NOW", eyebrowTint: tint(current), now: now, showsProgress: true)
                    } else if let next {
                        entryBlock(next, eyebrow: "NEXT · \(relative(from: now, to: next.start))", eyebrowTint: tint(next), now: now, showsProgress: false)
                    }

                    if current != nil, let next {
                        Rectangle()
                            .fill(DroppyUI.stroke)
                            .frame(width: 1, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("THEN · \(shortTime(next.start))")
                                .font(DroppyUI.font(7.5, .bold))
                                .tracking(0.7)
                                .foregroundStyle(DroppyUI.textTertiary)
                            Text(next.title)
                                .font(DroppyUI.font(10, .semibold))
                                .foregroundStyle(DroppyUI.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: 120, alignment: .leading)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(DroppyUI.card)
                }
                .modifier(HoverSheen(radius: 14, amount: 0.05))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(DroppyUI.stroke, lineWidth: 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .help("Open Calendar")
        }
    }

    private func entryBlock(_ entry: CalendarEntry, eyebrow: String, eyebrowTint: Color, now: Date, showsProgress: Bool) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(eyebrowTint)
                .frame(width: 3, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrow)
                    .font(DroppyUI.font(7.5, .bold))
                    .tracking(0.7)
                    .foregroundStyle(eyebrowTint)
                Text(entry.title)
                    .font(DroppyUI.display(16, .semibold))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text("\(shortTime(entry.start)) – \(shortTime(entry.end))")
                    if let location = entry.location, !location.isEmpty {
                        Text("·")
                        Text(location).lineLimit(1)
                    }
                }
                .font(DroppyUI.font(8.5))
                .foregroundStyle(DroppyUI.textSecondary)
                if showsProgress {
                    let total = max(1, entry.end.timeIntervalSince(entry.start))
                    let fraction = min(1, max(0, now.timeIntervalSince(entry.start) / total))
                    HStack(spacing: 6) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.12))
                                Capsule().fill(eyebrowTint).frame(width: max(3, proxy.size.width * fraction))
                            }
                            .animation(.easeOut(duration: 0.5), value: fraction)
                        }
                        .frame(height: 3)
                        Text("\(span(from: now, to: entry.end)) left")
                            .font(DroppyUI.font(7.5, .semibold).monospacedDigit())
                            .foregroundStyle(DroppyUI.textTertiary)
                            .fixedSize()
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Pinned note

    private func pinnedRow(_ note: IslandNote) -> some View {
        HStack(spacing: 8) {
            Button { open(.notes) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(DroppyUI.textTertiary)
                    Text(note.text)
                        .font(DroppyUI.font(10, .medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .help("Open Notes")
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    store.updateNote(id: note.id) { $0.isCompleted = true }
                }
                store.playFeedback("Pop")
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.07), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help("Mark done")
        }
        .frame(minHeight: 30)
    }

    // MARK: Data

    private func todayEntries(_ now: Date) -> [CalendarEntry] {
        calendar.entries
            .filter { !$0.isAllDay && Calendar.current.isDate($0.start, inSameDayAs: now) }
            .sorted { $0.start < $1.start }
    }

    private func dueSoonCount(_ now: Date) -> Int {
        let days = Calendar.current
        guard let limit = days.date(byAdding: .day, value: 2, to: days.startOfDay(for: now)) else { return 0 }
        return store.pendingHomework(calendar.homework).filter { $0.start < limit }.count
    }

    // MARK: School

    /// Timetable slots that aren't a subject you need to bring anything for.
    private static let nonLessons: Set<String> = ["sch-break", "sch-lunch", "sch-free", "sch-tutor-time", "sch-year-group"]

    private func lessons(_ entries: [CalendarEntry]) -> [String] {
        var seen = Set<String>()
        return entries
            .filter { !Self.nonLessons.contains($0.category ?? "") }
            .map(\.title)
            .filter { seen.insert($0).inserted }
    }

    /// During the school day: when it ends and how many free periods are left.
    /// Afterwards: what the next school day needs, so the bag can be packed.
    @ViewBuilder
    private func schoolRow(_ now: Date, entries: [CalendarEntry]) -> some View {
        // School slots only (StudyEnhanced's "sch-" categories); evening tutoring
        // doesn't make the school day longer. EventKit entries have no category.
        let remaining = entries.filter { $0.end > now && ($0.category?.hasPrefix("sch-") ?? true) }
        if let end = remaining.map(\.end).max() {
            let frees = remaining.filter { $0.category == "sch-free" }.count
            schoolCard(
                title: "School ends at \(shortTime(end))",
                detail: [
                    "\(span(from: now, to: end)) to go",
                    frees > 0 ? "\(frees) free period\(frees == 1 ? "" : "s") left" : nil,
                ].compactMap { $0 }.joined(separator: " · ")
            )
        } else if let next = calendar.nextSchoolDay(after: now) {
            let first = next.entries.min { $0.start < $1.start }
            let dayName = Calendar.current.isDateInTomorrow(next.day)
                ? "Tomorrow"
                : next.day.formatted(.dateTime.weekday(.wide))
            let due = store.pendingHomework(calendar.homework)
                .filter { Calendar.current.isDate($0.start, inSameDayAs: next.day) }.count
            let subjects = lessons(next.entries)
            schoolCard(
                title: [
                    "\(dayName)\(first.map { " · \(shortTime($0.start))" } ?? "")",
                    first?.location.map { $0.components(separatedBy: " · ").first ?? $0 },
                ].compactMap { $0 }.joined(separator: " · "),
                detail: (subjects.isEmpty ? "No lessons" : subjects.joined(separator: ", "))
                    + (due > 0 ? " · \(due) due" : "")
            )
        }
    }

    private func schoolCard(title: String, detail: String) -> some View {
        Button { open(.calendar) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(DroppyUI.font(10.5, .semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(2)
                    Text(detail)
                        .font(DroppyUI.font(9))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(detail)
    }

    private var openNotes: Int { store.notes.filter { !$0.isCompleted }.count }
    private var starredNotes: Int { store.notes.filter { $0.isImportant && !$0.isCompleted }.count }

    private func tint(_ entry: CalendarEntry) -> Color {
        Color(hex: entry.colorHex ?? "#6E7BF2")
    }

    private func shortTime(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func relative(from now: Date, to date: Date) -> String {
        date.timeIntervalSince(now) < 60 ? "now" : "in " + span(from: now, to: date)
    }

    private func span(from now: Date, to date: Date) -> String {
        let minutes = max(1, Int(date.timeIntervalSince(now) / 60))
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
}

/// A small ring with the percentage in the middle.
struct DayRing: View {
    let progress: Double
    var tint: Color = DroppyUI.accent
    var lineWidth: CGFloat = 3.5

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.10), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: progress)
            Text("\(Int((progress * 100).rounded()))%")
                .font(.system(size: 8, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(DroppyUI.textSecondary)
        }
    }
}

/// One of the three glance tiles on Today.
private struct TodayMetric: View {
    var tint: Color = DroppyUI.textSecondary
    let value: String
    let label: String
    let detail: String
    var valueColor: Color = DroppyUI.text
    var progress: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text(label)
                    .font(DroppyUI.font(10, .medium))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
                Text(value)
                    .font(DroppyUI.number(20))
                    .tracking(-0.7)
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .overlay(alignment: .bottomLeading) {
                        if let progress {
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.10))
                                    Capsule().fill(tint).frame(width: max(2, proxy.size.width * progress))
                                }
                            }
                            .frame(height: 2)
                            .offset(y: 5)
                        }
                    }
                Text(detail)
                    .font(DroppyUI.font(9))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(detail)
    }
}

/// The focus tile ticks every second while running, so it observes the timer on
/// its own instead of redrawing the whole Today tab.
private struct TodayFocusTile: View {
    let accent: Color
    @ObservedObject private var pomodoro = PomodoroTimer.shared
    let action: () -> Void

    var body: some View {
        TodayMetric(
            tint: pomodoro.phase == .focus ? accent : DroppyUI.rest,
            value: islandClock(pomodoro.remaining),
            label: pomodoro.phase == .focus ? "Focus" : "Rest",
            detail: pomodoro.isRunning ? "Ends \(islandShortTime(Date().addingTimeInterval(pomodoro.remaining)))" : (pomodoro.remaining < pomodoro.total ? "Paused" : "Ready to start"),
            progress: pomodoro.isRunning ? pomodoro.progress : nil,
            action: action
        )
    }
}

private struct TodayQuickActions: View {
    @ObservedObject var store: DroppyStore
    let open: (NotchHUDView.Tab) -> Void
    @ObservedObject private var pomodoro = PomodoroTimer.shared
    @ObservedObject private var player = NowPlayingService.shared

    var body: some View {
        HStack(spacing: 6) {
            action(
                pomodoro.isRunning ? "Pause" : (pomodoro.remaining < pomodoro.total ? "Resume" : "Focus"),
                icon: pomodoro.isRunning ? "pause.fill" : "play.fill",
                active: pomodoro.isRunning,
                activeTint: store.accentColor
            ) {
                pomodoro.toggle()
            }
            action(
                store.stayAwakeEnabled ? "Awake" : "Caffeine",
                icon: store.stayAwakeEnabled ? "cup.and.saucer.fill" : "cup.and.saucer",
                active: store.stayAwakeEnabled,
                activeTint: DroppyUI.amber
            ) {
                store.toggleStayAwake()
            }
            action("Note", icon: "plus", active: false) { open(.notes) }
            action(
                player.isPlaying ? "Pause" : "Music",
                icon: player.isPlaying ? "pause.fill" : "music.note",
                active: player.isPlaying,
                activeTint: store.accentColor
            ) {
                if player.isPlaying { player.playPause() } else { open(.home) }
            }
        }
        .animation(.easeOut(duration: 0.2), value: pomodoro.isRunning)
        .animation(.easeOut(duration: 0.2), value: player.isPlaying)
        .animation(.easeOut(duration: 0.2), value: store.stayAwakeEnabled)
    }

    private func action(_ title: String, icon: String, active: Bool, activeTint: Color = DroppyUI.accent, perform: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button(action: perform) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(active ? activeTint : DroppyUI.textSecondary)
                Text(title)
                    .font(DroppyUI.font(9, .semibold))
                    .foregroundStyle(active ? DroppyUI.text : DroppyUI.textSecondary)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background {
                if active {
                    shape.fill(activeTint.opacity(0.18))
                } else {
                    shape.fill(Color.white.opacity(0.045))
                }
            }
            .overlay {
                shape.strokeBorder(
                    active ? activeTint.opacity(0.35) : Color.white.opacity(0.08),
                    lineWidth: 0.8
                )
            }
            .modifier(HoverSheen(radius: 10, amount: active ? 0.08 : 0.055))
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}
