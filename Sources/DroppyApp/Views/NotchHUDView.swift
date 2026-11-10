import SwiftUI

/// A notch-first island: a pill that hugs the camera housing and a small panel
/// that opens just beneath it. Calendar, player and droplets — no app window.
struct NotchHUDView: View {
    /// Declaration order is the tab strip's left-to-right order.
    enum Tab: String, CaseIterable, Identifiable {
        case today
        case homework
        case focus
        case notes
        case home
        case clipboard
        case stats
        case agents
        case shelf

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .shelf: "tray.fill"
            case .today: "calendar"
            case .focus: "timer"
            case .home: "music.note"
            case .homework: "checklist"
            case .notes: "note.text"
            case .stats: "gauge.with.dots.needle.bottom.50percent"
            case .agents: "sparkles"
            case .clipboard: "doc.on.clipboard.fill"
            }
        }

        var shortLabel: String {
            switch self {
            case .shelf: "Shelf"
            case .today: "Schedule"
            case .focus: "Focus"
            case .home: "Music"
            case .homework: "Homework"
            case .notes: "Notes"
            case .stats: "Stats"
            case .agents: "Agents"
            case .clipboard: "Clips"
            }
        }

        var label: String {
            switch self {
            case .shelf: "Shelf"
            case .today: "Schedule"
            case .focus: "Focus & Pomodoro"
            case .home: "Now Playing"
            case .homework: "Homework & Tasks"
            case .notes: "Notes & To-dos"
            case .stats: "System Stats"
            case .agents: "Agents"
            case .clipboard: "Clipboard History"
            }
        }
    }

    /// A place to open at, for shortcuts and the menu bar.
    enum Destination: Equatable {
        case clipboard
        case agents
        case shelf(ShelfPage)
        case page(Tab)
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
    let onExpand: (Bool) -> Void
    var onContentHeight: ((CGFloat) -> Void)?
    var onPreferredWidth: ((CGFloat) -> Void)?
    @State private var tab: Tab = .today
    @AppStorage("settings.shelf.enabled") private var shelfEnabled = true
    @AppStorage("settings.shelf.fileTray") private var showFileTray = true
    @ObservedObject private var screenshotMonitor = ScreenshotMonitorService.shared
    @State private var lastCalendarRefresh = Date.distantPast
    @State private var showAllHomework = false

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
            case .stats:
                _tab = State(initialValue: .stats)
            case .agents:
                _tab = State(initialValue: .agents)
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
        ZStack(alignment: .top) {
            if !island.isExpanded {
                closedIsland
            }
            if island.isExpanded || island.isPanelMounted {
                expandedPanel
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
        .task {
            refreshCalendar()
        }
        .onChange(of: island.isExpanded) { _, expanded in
            if expanded {
                refreshCalendar()
            }
        }
        .onChange(of: island.isPanelMounted) { _, mounted in
            // The notch always opens on the shelf, as in the recording.
            if !mounted, shelfEnabled { tab = .shelf }
        }
        .onChange(of: island.destination) { _, destination in
            guard let destination else { return }
            switch destination {
            case .clipboard: tab = .clipboard
            case .agents: tab = .agents
            case .shelf: if shelfEnabled { tab = .shelf }
            case .page(let page): tab = page
            }
            island.lastInteraction = Date()
            // Long enough for a shelf opening now to read it; cleared so asking
            // for the same place again counts as a change.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { island.destination = nil }
        }
        .onChange(of: shelfEnabled) { _, enabled in
            if !enabled, tab == .shelf { tab = .today }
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

    @ViewBuilder
    private var closedIsland: some View {
        if screenshotMonitor.isHUDVisible {
            ScreenshotHUDView()
                .padding(.top, topInset)
                .padding(.horizontal, 10)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.95)),
                    removal: .opacity.combined(with: .scale(scale: 0.95))
                ))
        } else {
            IslandCompactPill(
                store: store, geometry: geometry, onExpand: onExpand,
                onOpenAgents: {
                    tab = .agents
                    onExpand(true)
                }
            ) {
                tab = .notes
                onExpand(true)
            }
            .frame(width: island.compactSize.width, height: island.compactSize.height)
            .contentShape(Rectangle())
            .onDrop(
                of: [.fileURL],
                isTargeted: Binding(get: { false }, set: { if $0 { openForDrop() } }),
                perform: { ShelfTrayStore.shared.accept($0) }
            )
            .transition(.opacity)
        }
    }

    // MARK: Small panel

    /// Everything open is one shape with one page control. The Music page is
    /// reached from Now Playing's artwork, unless the shelf is off.
    private var expandedPanel: some View {
        let page = tab == .shelf && !shelfEnabled ? Tab.today : tab
        return ShelfPanel(
            topInset: topInset,
            collapsedSize: island.compactSize,
            isOpen: island.isExpanded,
            island: island,
            accent: store.accentColor,
            navItems: navItems,
            activeNav: page == .shelf ? nil : page.rawValue,
            schoolPage: page == .shelf ? nil : AnyView(panelBody(for: page)),
            showsShelfPages: shelfEnabled,
            highlightsNowPlaying: shelfEnabled && page == .home,
            finish: store.finish,
            onShowShelf: { if tab != .shelf { select(.shelf) } },
            onOpenMusic: { select(.home) },
            onOpenTab: { select($0) },
            store: store,
            startsOpen: !island.isPanelMounted,
            onClipboard: { select(.clipboard) },
            onAudioControl: {
                onExpand(false)
                NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.audioControl)
            },
            onInteraction: { island.lastInteraction = Date() }
        )
    }

    private var navItems: [IslandNavItem] {
        Tab.allCases
            .filter { $0 != .shelf && ($0 != .home || !shelfEnabled) }
            .map { item in
                IslandNavItem(
                    id: item.rawValue,
                    symbol: item.icon,
                    title: item.label,
                    caption: item.shortLabel,
                    badge: item == .homework && pendingHomework.contains { Calendar.current.isDateInToday($0.start) }
                ) { select(item) }
            }
    }

    /// A file dragged onto the closed notch opens where it can be dropped:
    /// the shelf's Tray, or Clips with the tray switched off.
    private func openForDrop() {
        tab = shelfEnabled && showFileTray ? .shelf : .clipboard
        island.lastInteraction = Date()
        onExpand(true)
    }

    private func select(_ target: Tab) {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
            tab = target
            island.lastInteraction = Date()
        }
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
        case .agents:
            IslandAgentsView()
        case .home:
            IslandMusicPanel(accent: store.accentColor)
        case .homework:
            homeworkPanel
        case .notes:
            IslandNotesView(store: store, island: island)
        case .stats:
            IslandSystemStatsView()
        case .clipboard:
            IslandClipboardView(clipboard: .shared, island: island)
        case .shelf:
            // Drawn by `expandedPanel`; only reached with the shelf switched off.
            EmptyView()
        }
    }

    // MARK: Homework

    private var pendingHomework: [CalendarEntry] { store.pendingHomework(calendar.homework) }
    private var doneHomework: [CalendarEntry] { calendar.homework.filter { store.isDone($0) } }

    private var homeworkPanel: some View {
        let pending = pendingHomework
        let nextTest = calendar.upcomingTests(after: Date()).first { !store.isDone($0) }

        return IslandPageTemplate(
            icon: "checklist",
            iconTint: DroppyUI.amber,
            title: "Homework & Tasks",
            subtitle: "\(pending.count) to do \u{00B7} \(doneHomework.count) completed",
            trailingHeader: {
                TagPill(text: "\(pending.count) due", tint: DroppyUI.amber)
            },
            card: {
                VStack(spacing: 10) {
                    if let nextTest { nextTestBanner(nextTest) }
                    homeworkList(pending: pending)
                }
            }
        )
        .task { await revision.refresh() }
    }

    private func nextTestBanner(_ test: CalendarEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Upcoming test")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DroppyUI.test)
                Spacer()
                Text(islandDueLabel(test.start))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Text(test.homeworkDisplayTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            if let subject = RevisionSubject.matching(test.homeworkParts.subject ?? test.title) {
                Text("Revising \(subject.name)")
                    .font(.system(size: 11))
                    .foregroundStyle(subjectColor(subject.name))
            }
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5).padding(.top, 7)
        }
    }

    @ViewBuilder
    private func homeworkList(pending: [CalendarEntry]) -> some View {
        let done = doneHomework
        if calendar.homework.isEmpty || (pending.isEmpty && done.isEmpty) {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(DroppyUI.mint)
                Text("All caught up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Nothing due in the next 10 days")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(pending) { homeworkRow($0) }
                    if !done.isEmpty {
                        Text("Done")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 10)
                            .padding(.bottom, 2)
                        ForEach(done) { homeworkRow($0) }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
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

        return HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) { store.toggleHomeworkDone(item) }
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isDone ? DroppyUI.mint : .white.opacity(0.4))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(DroppyPressStyle())
            .help(isDone ? "Mark as not done" : "Mark complete")

            VStack(alignment: .leading, spacing: 0) {
                Text(item.homeworkDisplayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? .white.opacity(0.4) : .white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(subjectColor(subject)).frame(width: 5, height: 5)
                    Text("\(subject) \u{00B7} \(islandDueLabel(item.start))")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func subjectColor(_ subject: String) -> Color {
        let lower = subject.lowercased()
        if lower.contains("math") { return Color(hex: 0x8B5CF6) }
        if lower.contains("computer") { return Color(hex: 0x0A84FF) }
        if lower.contains("geog") { return Color(hex: 0x32D74B) }
        if lower.contains("global") || lower.contains("perspectives") { return Color(hex: 0xFF9F0A) }
        return DroppyUI.amber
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
    var onOpenAgents: () -> Void = {}
    let onOpenNotes: () -> Void
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var pomodoro = PomodoroTimer.shared
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var stats = SystemStatsService.shared
    @ObservedObject private var live = LiveActivityCenter.shared
    @ObservedObject private var agents = AgentMonitor.shared
    @AppStorage("settings.live.agents") private var showAgents = true
    @State private var pillHovering = false

    var body: some View {
        GeometryReader { proxy in
            let wing = max(38, (proxy.size.width - geometry.compactFrame.width) / 2)
            let pinned = store.pinnedNote
            let activity = live.isShown(on: geometry.screen) ? live.current : nil
            let working = showAgents ? agents.summary : nil
            let leftID = activity != nil ? "live\(activity!.id)" : player.isPlaying ? "music"
                : stats.isChargingHUDActive ? "charging"
                : working != nil ? "agents"
                : pinned != nil ? "note"
                : (stats.battery.hasBattery ? "battery" : "notes")
            let rightID = activity != nil ? "live\(activity!.id)" : pomodoro.isRunning ? "focus" : "cal"

            HStack(spacing: 0) {
                // Left wing, in the same priority `DroppyStore.compactExtraWidth`
                // sizes the window for: player, charging, pinned note, battery.
                HStack(spacing: 6) {
                    if let activity {
                        HStack(spacing: 5) {
                            Image(systemName: activity.symbol)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color(hex: activity.tint))
                            Text(activity.title)
                                .font(DroppyUI.font(9, .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                        }
                    } else if player.isPlaying {
                        ArtworkTile(cornerRadius: 4.5)
                            .frame(width: 14, height: 14)
                        WaveformBadge(player: player, height: 9, width: 11)
                    } else if stats.isChargingHUDActive {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(DroppyUI.mint)
                            Text("Charging \u{00B7} \(stats.battery.level)%")
                                .font(DroppyUI.font(9, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.86))
                                .lineLimit(1)
                        }
                    } else if let working {
                        // How many agents are working and what the latest is on.
                        Button(action: onOpenAgents) {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(DroppyUI.mint)
                                Text("\(working.working)")
                                    .font(DroppyUI.font(9.5, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                Text(working.task)
                                    .font(DroppyUI.font(9))
                                    .foregroundStyle(DroppyUI.textSecondary)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("\(working.working) working \u{00B7} \(working.tool.rawValue) in \(working.project)")
                    } else if let pinned {
                        Button(action: onOpenNotes) {
                            HStack(spacing: 4) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 7.5))
                                    .foregroundStyle(store.accentColor)
                                Text(pinned.text)
                                    .font(DroppyUI.font(9))
                                    .foregroundStyle(DroppyUI.textSecondary)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Open Notes")
                    } else if stats.battery.hasBattery {
                        HStack(spacing: 3) {
                            Image(systemName: stats.battery.symbolName)
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                            Text("\(stats.battery.level)%")
                                .font(DroppyUI.font(8.5, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                    } else {
                        Button(action: onOpenNotes) {
                            Image(systemName: "note.text")
                                .font(.system(size: 7.5))
                                .foregroundStyle(store.accentColor)
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Open Notes")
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
                    if let activity {
                        LiveActivityDetail(activity: activity)
                    } else if pomodoro.isRunning {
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
        }
    }
}

/// The right-hand side of a Live Activity on the closed notch.
private struct LiveActivityDetail: View {
    let activity: LiveActivityCenter.Activity

    var body: some View {
        if let level = activity.level {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: proxy.size.width * level)
                }
            }
            .frame(width: 56, height: 4)
        } else if let volume = activity.ejectVolume {
            Button { LiveActivityCenter.shared.eject(volume) } label: {
                Text("Eject")
                    .font(DroppyUI.font(9, .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(height: 16)
                    .background(.white.opacity(0.18), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        } else if let detail = activity.detail {
            Text(detail)
                .font(DroppyUI.font(9, .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
    }
}

// MARK: - Standardized Music Panel

private struct IslandMusicPanel: View {
    let accent: Color
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var lyrics = LyricsService.shared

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
                    if let line = lyrics.line(at: player.elapsed) {
                        Text(line)
                            .font(DroppyUI.font(11, .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .id(line)
                            .transition(.opacity)
                            .animation(.easeInOut(duration: 0.25), value: line)
                    }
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
                            Text(AudioOutput.currentDeviceName() ?? "Unknown output")
                                .font(DroppyUI.font(9, .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Spacer()
                        Button {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                        } label: {
                            Image(systemName: "airplayaudio")
                                .font(.system(size: 13))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Choose output in Sound settings")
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


// MARK: - Shared helpers

func islandClock(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

func islandShortTime(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

/// "Today 9:00", "Tomorrow 9:00", "Wed 9:00": homework spans ten days, so a
/// bare time doesn't say when something is due.
func islandDueLabel(_ date: Date, now: Date = Date()) -> String {
    let calendar = Calendar.current
    let time = islandShortTime(date)
    if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
        return "Tomorrow \(time)"
    }
    return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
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

