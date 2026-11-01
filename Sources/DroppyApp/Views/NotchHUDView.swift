import SwiftUI

/// A notch-first island: a pill that hugs the camera housing and a small panel
/// that opens just beneath it. Calendar, player and droplets — no app window.
struct NotchHUDView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case today
        case focus
        case home
        case homework
        case notes
        case stats
        case clipboard
        case calendar

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .today: "sun.max.fill"
            case .focus: "timer"
            case .home: "music.note"
            case .homework: "checklist"
            case .notes: "note.text"
            case .stats: "gauge.with.dots.needle.bottom.50percent"
            case .clipboard: "doc.on.clipboard.fill"
            case .calendar: "calendar"
            }
        }

        var shortLabel: String {
            switch self {
            case .today: "Today"
            case .focus: "Focus"
            case .home: "Music"
            case .homework: "Tasks"
            case .notes: "Notes"
            case .stats: "Stats"
            case .clipboard: "Clips"
            case .calendar: "Cal"
            }
        }

        var label: String {
            switch self {
            case .today: "Today"
            case .focus: "Focus & Pomodoro"
            case .home: "Now Playing"
            case .homework: "Homework & Tasks"
            case .notes: "Notes & To-dos"
            case .stats: "System Stats"
            case .clipboard: "Clipboard History"
            case .calendar: "Calendar"
            }
        }
    }

    enum ToolView: String, CaseIterable, Identifiable {
        case timer = "Timer"
        case pomodoro = "Pomodoro"
        case stats = "System Stats"
        case agents = "Agents"

        var id: String { rawValue }
    }

    @ObservedObject var store: DroppyStore
    @ObservedObject var island: IslandState
    @ObservedObject var screenModel: IslandScreenModel
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var revision = RevisionService.shared
    @StateObject private var monthCalendar = CalendarService()
    let onExpand: (Bool) -> Void
    var onContentHeight: ((CGFloat) -> Void)?
    var onPreferredWidth: ((CGFloat) -> Void)?
    @State private var tab: Tab = .today
    @State private var activeTool: ToolView? = nil
    @State private var showClipboard: Bool = false
    @ObservedObject private var screenshotMonitor = ScreenshotMonitorService.shared
    @State private var lastCalendarRefresh = Date.distantPast
    @State private var showAllHomework = false
    @Namespace private var tabSelection

    init(store: DroppyStore, island: IslandState, screenModel: IslandScreenModel, onExpand: @escaping (Bool) -> Void, initialTab: Tab = .today, initialTool: ToolView? = nil, initialClipboard: Bool = false, onContentHeight: ((CGFloat) -> Void)? = nil, onPreferredWidth: ((CGFloat) -> Void)? = nil) {
        self.store = store
        self.island = island
        self.screenModel = screenModel
        self.onExpand = onExpand
        self.onContentHeight = onContentHeight
        self.onPreferredWidth = onPreferredWidth
        if initialClipboard {
            _tab = State(initialValue: .clipboard)
        } else if let initialTool {
            switch initialTool {
            case .timer, .pomodoro:
                _tab = State(initialValue: .focus)
            case .stats, .agents:
                _tab = State(initialValue: .stats)
            }
        } else {
            _tab = State(initialValue: initialTab)
        }
    }

    private var geometry: NotchGeometry { NotchDetector.geometry(for: screenModel.screen) }
    private var topInset: CGFloat {
        geometry.hasPhysicalNotch ? max(30, geometry.compactFrame.height) : 12
    }

    var body: some View {
        VStack(spacing: 0) {
            if island.isExpanded {
                expandedPanel
                    // Emerges from the notch on open and retracts into it on
                    // close; the window frame spring below carries the travel.
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -6)),
                        removal: .opacity.combined(with: .offset(y: -6))
                    ))
            } else if screenshotMonitor.isHUDVisible {
                ScreenshotHUDView()
                    .padding(.top, topInset)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.95)),
                        removal: .opacity.combined(with: .scale(scale: 0.95))
                    ))
            } else {
                IslandCompactPill(store: store, geometry: geometry, onExpand: onExpand) {
                    tab = .notes
                    onExpand(true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(NotchContentHeightKey.self) { height in
            guard height > 0 else { return }
            onContentHeight?(height)
        }
        .onAppear {
            onPreferredWidth?(460)
        }
        .onChange(of: tab) { _, _ in
            onPreferredWidth?(460)
            island.lastInteraction = Date()
        }
        .onChange(of: monthCalendar.accessGranted) { _, granted in
            guard granted else { return }
            Task { await calendar.refreshIfAuthorized() }
        }
        .task {
            refreshCalendar()
        }
        .onChange(of: island.isExpanded) { _, expanded in
            if expanded { refreshCalendar() }
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
            // The timetable read spawns sqlite3, so the collapsed pill (which only
            // shows the next entry) refreshes far less often than the open panel.
            if island.isExpanded || Date().timeIntervalSince(lastCalendarRefresh) > 300 {
                refreshCalendar()
            }
        }
    }

    // MARK: Compact pill — content lives on either side of the notch

    private func refreshCalendar() {
        lastCalendarRefresh = Date()
        Task { await calendar.refreshIfAuthorized() }
    }

    // MARK: Small panel

    private var expandedPanel: some View {
        VStack(spacing: 10) {
            panelContent
            bottomNavigation
        }
        .padding(.top, topInset + 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: geometry.expandedCornerRadius, style: .continuous))
        .background {
            IslandPanelChrome(finish: store.finish, accent: store.accentColor, cornerRadius: geometry.expandedCornerRadius, followsArtwork: tab == .home)
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: NotchContentHeightKey.self, value: proxy.size.height)
            }
        }
    }

    /// Unified content height for all tabs so the island window maintains
    /// a consistent, solid size without jumping or resizing between tabs.
    static let unifiedContentHeight: CGFloat = 375

    /// The new tab fades in and rises a few points. The old tab is removed
    /// instantly (`.identity`): animating its exit would keep the measured
    /// height on the old layout for the duration, so the window would resize
    /// late — the same re-layout lag the tab strip below avoids.
    private var panelContent: some View {
        VStack(spacing: 0) {
            panelBody(for: tab)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(height: Self.unifiedContentHeight, alignment: .top)
        .animation(.easeOut(duration: 0.18), value: tab)
    }

    @ViewBuilder
    private func panelBody(for tab: Tab) -> some View {
        switch tab {
        case .today:
            IslandTodayView(store: store, calendar: calendar, open: { target in
                withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                    self.tab = target
                }
                island.lastInteraction = Date()
            })
        case .focus:
            IslandPomodoroDetailView(store: store)
        case .home:
            IslandMusicPanel(accent: store.accentColor)
        case .homework:
            homeworkPanel
        case .notes:
            IslandNotesView(store: store, island: island)
        case .stats:
            IslandSystemStatsView()
        case .clipboard:
            IslandClipboardView()
        case .calendar:
            IslandCalendarView(accent: store.accentColor, calendar: monthCalendar)
        }
    }

    // MARK: Homework

    private var pendingHomework: [CalendarEntry] { store.pendingHomework(calendar.homework) }
    private var doneHomework: [CalendarEntry] { calendar.homework.filter { store.isDone($0) } }

    private var homeworkPanel: some View {
        let pending = pendingHomework
        let nextTest = calendar.upcomingTests(after: Date()).first { !store.isDone($0) }
        let topTask = pending.first

        return IslandPageTemplate(
            icon: "checklist",
            iconTint: DroppyUI.amber,
            title: "Homework & Tasks",
            subtitle: "\(pending.count) to do \u{00B7} \(doneHomework.count) completed",
            trailingHeader: {
                TagPill(text: "\(pending.count) due", tint: DroppyUI.amber)
            },
            hero: {
                if let nextTest {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("UPCOMING TEST")
                                .font(DroppyUI.font(7.5, .bold))
                                .tracking(0.7)
                                .foregroundStyle(DroppyUI.test)
                            Spacer()
                            Text(islandShortTime(nextTest.start))
                                .font(DroppyUI.font(8, .medium))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }
                        Text(nextTest.homeworkParts.title)
                            .font(DroppyUI.font(11, .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if let subject = RevisionSubject.matching(nextTest.homeworkParts.subject ?? nextTest.title) {
                            HStack(spacing: 5) {
                                Circle().fill(subjectColor(subject.name)).frame(width: 5, height: 5)
                                Text("Revising \(subject.name)")
                                    .font(DroppyUI.font(8.5, .semibold))
                                    .foregroundStyle(subjectColor(subject.name))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if let task = topTask {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            let subject = task.homeworkParts.subject ?? "Task"
                            let tint = subjectColor(subject)
                            HStack(spacing: 4) {
                                Circle().fill(tint).frame(width: 5, height: 5)
                                Text(subject.uppercased())
                                    .font(DroppyUI.font(7.5, .bold))
                                    .tracking(0.7)
                                    .foregroundStyle(tint)
                            }
                            Spacer()
                            Text(islandShortTime(task.start))
                                .font(DroppyUI.font(8, .medium))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }

                        Text(task.homeworkParts.title)
                            .font(DroppyUI.font(11, .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)

                        Spacer(minLength: 0)

                        HStack {
                            Button {
                                store.toggleHomeworkDone(task)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8, weight: .bold))
                                    Text("Mark Complete")
                                        .font(DroppyUI.font(9, .bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(DroppyUI.amber, in: Capsule())
                            }
                            .buttonStyle(DroppyPressStyle())

                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(DroppyUI.mint)
                        Text("All homework caught up!")
                            .font(DroppyUI.font(11, .semibold))
                            .foregroundStyle(.white)
                        Text("No pending tasks due in the next 10 days")
                            .font(DroppyUI.font(9))
                            .foregroundStyle(DroppyUI.textTertiary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            },
            secondary: {
                if calendar.homework.isEmpty {
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Text("Nothing due \u{2014} enjoy the gap.")
                            .font(DroppyUI.font(10))
                            .foregroundStyle(DroppyUI.textTertiary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 5) {
                            ForEach(pending.prefix(12)) { item in
                                homeworkRow(item)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        )
        .task { await revision.refresh() }
    }

    private func homeworkStat(_ count: Int, _ label: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text("\(count)")
                .font(DroppyUI.font(11, .bold))
                .foregroundStyle(tint)
            Text(label)
                .font(DroppyUI.font(8.5, .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.05), in: Capsule())
    }

    private func homeworkRow(_ item: CalendarEntry) -> some View {
        let isDone = store.isDone(item)
        let subject = item.homeworkParts.subject ?? "General"
        let tint = subjectColor(subject)

        return HStack(spacing: 8) {
            Button {
                store.toggleHomeworkDone(item)
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(isDone ? DroppyUI.mint : DroppyUI.textTertiary)
            }
            .buttonStyle(DroppyPressStyle())

            Circle()
                .fill(tint)
                .frame(width: 4, height: 4)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.homeworkParts.title)
                    .font(DroppyUI.font(9.5, .medium))
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? DroppyUI.textTertiary : .white)
                    .lineLimit(1)
                Text("\(subject) \u{00B7} \(islandShortTime(item.start))")
                    .font(DroppyUI.font(7.5))
                    .foregroundStyle(DroppyUI.textTertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
    }

    private func subjectColor(_ subject: String) -> Color {
        let lower = subject.lowercased()
        if lower.contains("math") { return Color(hex: 0x8B5CF6) }
        if lower.contains("computer") { return Color(hex: 0x0A84FF) }
        if lower.contains("geog") { return Color(hex: 0x32D74B) }
        if lower.contains("global") || lower.contains("perspectives") { return Color(hex: 0xFF9F0A) }
        return DroppyUI.amber
    }

    // MARK: Unified Bottom Navigation Bar

    private var bottomNavigation: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { item in
                let isSelected = tab == item
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                        tab = item
                        island.lastInteraction = Date()
                        store.playFeedback("Pop")
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon)
                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.42))
                        Text(item.shortLabel)
                            .font(DroppyUI.font(7.5, isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.38))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.white.opacity(0.18))
                                .overlay {
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                                }
                                .matchedGeometryEffect(id: "activeTabCapsule", in: tabSelection)
                        }
                    }
                    .contentShape(Rectangle())
                    .overlay(alignment: .topTrailing) {
                        if item == .homework,
                           pendingHomework.contains(where: { Calendar.current.isDateInToday($0.start) }) {
                            Circle()
                                .fill(DroppyUI.amber)
                                .frame(width: 4, height: 4)
                                .offset(x: -3, y: 3)
                        }
                    }
                }
                .buttonStyle(DroppyPressStyle())
                .help(item.label)
            }
        }
        .padding(3)
        .background(DroppyUI.cardSunken, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.12), location: 0),
                            .init(color: .white.opacity(0.04), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.82), value: tab)
    }
}

// MARK: - Compact pill
//
// Its own view so the music poll and the focus tick only redraw the pill, not
// the whole island.

private struct IslandCompactPill: View {
    @ObservedObject var store: DroppyStore
    let geometry: NotchGeometry
    let onExpand: (Bool) -> Void
    let onOpenNotes: () -> Void
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var pomodoro = PomodoroTimer.shared
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var stats = SystemStatsService.shared
    @State private var pillHovering = false

    var body: some View {
        GeometryReader { proxy in
            let wing = max(38, (proxy.size.width - geometry.compactFrame.width) / 2)
            let leftID = player.isPlaying ? "music" : (stats.battery.hasBattery ? "battery" : "notes")
            let rightID = pomodoro.isRunning ? "focus" : "cal"

            HStack(spacing: 0) {
                // Left wing: Artwork or battery / notes
                HStack(spacing: 6) {
                    if player.isPlaying {
                        ArtworkTile(cornerRadius: 4.5)
                            .frame(width: 14, height: 14)
                        WaveformBadge(player: player, height: 9, width: 11)
                    } else if stats.battery.hasBattery {
                        HStack(spacing: 3) {
                            Image(systemName: stats.battery.isCharging ? "bolt.fill" : "battery.75")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                            Text("\(stats.battery.level)%")
                                .font(DroppyUI.font(8.5, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                    } else {
                        Button(action: onOpenNotes) {
                            HStack(spacing: 3) {
                                Image(systemName: "note.text")
                                    .font(.system(size: 7.5))
                                    .foregroundStyle(store.accentColor)
                                if let note = store.pinnedNote {
                                    Text(note.text)
                                        .font(DroppyUI.font(9))
                                        .foregroundStyle(DroppyUI.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(DroppyPressStyle())
                    }
                }
                .id(leftID)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.18), value: leftID)
                .padding(.leading, 12)
                .frame(width: wing, alignment: .leading)

                Spacer(minLength: geometry.compactFrame.width)

                // Right wing: Focus timer or next calendar event / clock
                HStack(spacing: 6) {
                    if pomodoro.isRunning {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(store.accentColor)
                                .frame(width: 4.5, height: 4.5)
                            Text(islandClock(pomodoro.remaining))
                                .font(DroppyUI.font(9.5, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                        Button {
                            pomodoro.pause()
                        } label: {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 15, height: 15)
                                .background(store.accentColor.opacity(0.6), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Pause focus timer")
                    } else {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            HStack(spacing: 6) {
                                if let event = calendar.upcomingEvent(after: context.date) {
                                    Text("\(islandShortTime(event.start)) \(event.title)")
                                        .font(DroppyUI.font(9.5, .medium))
                                        .foregroundStyle(.white.opacity(0.76))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    Circle()
                                        .fill(Color(hex: event.colorHex ?? "#6E7BF2"))
                                        .frame(width: 5, height: 5)
                                        .shadow(color: Color(hex: event.colorHex ?? "#6E7BF2").opacity(0.8), radius: 3)
                                } else {
                                    IslandClock()
                                    if store.stayAwakeEnabled {
                                        Image(systemName: "cup.and.saucer.fill")
                                            .font(.system(size: 8, weight: .semibold))
                                            .foregroundStyle(store.accentColor)
                                            .help("Stay awake active")
                                    } else {
                                        Circle()
                                            .fill(DroppyUI.mint)
                                            .frame(width: 5, height: 5)
                                            .shadow(color: DroppyUI.mint.opacity(0.8), radius: 3)
                                    }
                                }
                            }
                        }
                    }
                }
                .id(rightID)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.18), value: rightID)
                .padding(.trailing, 12)
                .frame(width: wing, alignment: .trailing)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: geometry.compactCornerRadius, style: .continuous)
                        .fill(Color.black)
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(pillHovering ? 0.08 : 0.03), location: 0.0),
                            .init(color: .clear, location: 0.5)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: geometry.compactCornerRadius, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: geometry.compactCornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(pillHovering ? 0.24 : 0.12), location: 0.0),
                                .init(color: .white.opacity(pillHovering ? 0.10 : 0.04), location: 0.35),
                                .init(color: .white.opacity(0.02), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
            .onTapGesture { onExpand(true) }
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.18)) { pillHovering = hovering }
            }
            .help("Click or hover to open Droppy")
        }
    }
}

// MARK: - Standardized Music Panel

private struct IslandMusicPanel: View {
    let accent: Color
    @ObservedObject private var player = NowPlayingService.shared

    var body: some View {
        IslandPageTemplate(
            icon: "music.note",
            iconTint: Color(hex: 0xEC4899),
            title: "Now Playing",
            subtitle: player.source != nil ? (player.isPlaying ? "Playing in \(player.source!)" : "Paused \u{00B7} \(player.source!)") : "Apple Music & Spotify",
            trailingHeader: {
                WaveformBadge(player: player, height: 12, width: 16)
            },
            hero: {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        ArtworkTile(cornerRadius: 10)
                            .frame(width: 48, height: 48)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
                            }
                            .shadow(color: (player.artworkTint ?? .black).opacity(0.5), radius: 8, y: 3)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.trackName)
                                .font(DroppyUI.font(12, .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(player.artistName)
                                .font(DroppyUI.font(9.5))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                            if let source = player.source {
                                Text(source)
                                    .font(DroppyUI.font(8, .medium))
                                    .foregroundStyle(DroppyUI.textTertiary)
                            }
                        }

                        Spacer(minLength: 4)

                        HStack(spacing: 10) {
                            compactIcon("backward.fill", size: 10) { player.previous() }
                            Button { player.playPause() } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(.white.opacity(0.18), in: Circle())
                                    .overlay { Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.5) }
                            }
                            .buttonStyle(DroppyPressStyle())
                            compactIcon("forward.fill", size: 10) { player.next() }
                        }
                    }

                    // Graduated Volume Ruler
                    IslandVolumeSlider(player: player, tint: .white.opacity(0.85))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            },
            secondary: {
                VStack(spacing: 10) {
                    // Track duration timeline scrubber
                    HStack(spacing: 6) {
                        Text(islandClock(player.elapsed))
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.14))
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(hex: 0xEC4899), .white], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(3, proxy.size.width * player.progress))
                            }
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0).onEnded { value in
                                    player.seek(toFraction: value.location.x / max(1, proxy.size.width))
                                }
                            )
                        }
                        .frame(height: 4)
                        Text("-" + islandClock(max(0, player.duration - player.elapsed)))
                    }
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AUDIO OUTPUT")
                                .font(DroppyUI.font(7.5, .bold))
                                .tracking(0.7)
                                .foregroundStyle(DroppyUI.textTertiary)
                            Text("MacBook Built-in Speakers \u{00B7} Lossless")
                                .font(DroppyUI.font(9, .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Spacer()
                        Image(systemName: "airplayaudio")
                            .font(.system(size: 13))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        )
    }

    private func compactIcon(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
    }
}


// MARK: - Panel chrome

private struct IslandPanelChrome: View {
    let finish: IslandFinish
    let accent: Color
    let cornerRadius: CGFloat
    var followsArtwork = false
    @ObservedObject private var player = NowPlayingService.shared

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let artTint = followsArtwork ? player.artworkTint : nil
        ZStack {
            shape
                .fill(Color.black)
                .shadow(color: .black.opacity(0.65), radius: 36, y: 16)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            IslandBackground(
                finish: finish,
                cornerRadius: cornerRadius,
                tint: artTint ?? accent,
                artwork: followsArtwork ? player.artwork : nil
            )
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.20), location: 0.0),
                        .init(color: .white.opacity(0.08), location: 0.18),
                        .init(color: .white.opacity(0.05), location: 0.82),
                        .init(color: .white.opacity(0.02), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
    }
}

// MARK: - Shared helpers

func islandClock(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

func islandShortTime(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

extension CalendarService {
    func upcomingEvent(after date: Date) -> CalendarEntry? {
        entries.first { $0.end > date }
    }
}

// MARK: - Small clock and date for the wings

private struct IslandClock: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            Text(context.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.78))
        }
    }
}

private struct IslandDate: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(context.date.formatted(.dateTime.weekday(.abbreviated).day()))
                .font(DroppyUI.font(9.5, .semibold))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
        }
    }
}

struct NotchContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

@MainActor
final class IslandScreenModel: ObservableObject {
    @Published var screen: NSScreen

    init(screen: NSScreen) {
        self.screen = screen
    }
}

private struct IslandVolumeSlider: View {
    @ObservedObject var player: NowPlayingService
    var tint: Color

    var body: some View {
        DroppyRulerSlider(
            value: Binding(
                get: { Double(player.volume * 100.0) },
                set: { player.setVolume($0 / 100.0) }
            ),
            range: 0...100,
            step: 1,
            majorStep: 10,
            tintColor: tint,
            showsReadout: true
        )
    }
}

