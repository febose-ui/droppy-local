import SwiftUI

/// A notch-first island: a pill that hugs the camera housing and a small panel
/// that opens just beneath it. Calendar, player and droplets — no app window.
struct NotchHUDView: View {
    /// Declaration order is the tab strip's left-to-right order.
    /// Declaration order is pager order. Agents leads, ahead of the shelf.
    enum Tab: String, CaseIterable, Identifiable {
        case agents
        case today
        case homework
        case focus
        case notes
        case home
        case clipboard
        case stats
        case droplets
        case shelf

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .droplets: "puzzlepiece.extension.fill"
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
            case .droplets: "Droplets"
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
            case .droplets: "Droplets"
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
    @ObservedObject private var hub = AgentHub.shared
    let onExpand: (Bool) -> Void
    var onContentHeight: ((CGFloat) -> Void)?
    var onPreferredWidth: ((CGFloat) -> Void)?
    @State private var tab: Tab = .agents
    @AppStorage("settings.shelf.enabled", store: .droppy) private var shelfEnabled = true
    @AppStorage("settings.shelf.fileTray", store: .droppy) private var showFileTray = true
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
            // The notch opens on Agents while any agent source is on; with
            // every source off it opens on the shelf, as in the recording.
            if !mounted { tab = Self.openingTab(shelfEnabled: shelfEnabled) }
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
            leadingNavItems: leadingNavItems,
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

    /// The page a fresh open lands on.
    static func openingTab(shelfEnabled: Bool, defaults: UserDefaults = .droppy) -> Tab {
        if !AgentVisibility.enabled(in: defaults).isEmpty { return .agents }
        return shelfEnabled ? .shelf : .today
    }

    private var leadingNavItems: [IslandNavItem] {
        agentsLead ? [navItem(.agents)] : []
    }

    private var agentsLead: Bool { !AgentVisibility.enabled(in: .droppy).isEmpty }

    private var navItems: [IslandNavItem] {
        Tab.allCases
            .filter { $0 != .shelf && ($0 != .home || !shelfEnabled) && ($0 != .agents || !agentsLead) }
            .map(navItem)
    }

    private func navItem(_ item: Tab) -> IslandNavItem {
        IslandNavItem(
            id: item.rawValue,
            symbol: item.icon,
            title: item.label,
            caption: item.shortLabel,
            badge: item == .homework && pendingHomework.contains { Calendar.current.isDateInToday($0.start) }
                || item == .agents && !hub.pending.isEmpty
        ) { select(item) }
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
        case .droplets:
            IslandLocalDropletsView()
        case .agents:
            IslandAgentsView(island: island)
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
