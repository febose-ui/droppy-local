import SwiftUI

/// A notch-first island: a pill that hugs the camera housing and a small panel
/// that opens just beneath it. Calendar, player and droplets — no app window.
struct NotchHUDView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case today
        case calendar
        case homework
        case notes
        case focus
        case home

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .today: "sun.max"
            case .calendar: "calendar"
            case .homework: "checklist"
            case .notes: "note.text"
            case .focus: "timer"
            case .home: "play.fill"
            }
        }

        var shortLabel: String {
            switch self {
            case .notes: "Notes"
            case .home: "Music"
            default: label
            }
        }

        var label: String {
            switch self {
            case .today: "Today"
            case .calendar: "Calendar"
            case .homework: "Homework"
            case .notes: "Notes & to-dos"
            case .focus: "Focus"
            case .home: "Now playing"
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
        _tab = State(initialValue: initialTab)
        _activeTool = State(initialValue: initialTool)
        _showClipboard = State(initialValue: initialClipboard)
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
        .onChange(of: tab) { _, newValue in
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
        VStack(spacing: 12) {
            panelContent
            bottomNavigation
        }
        .padding(.top, topInset + 4)
        .padding(.horizontal, 18)
        .padding(.bottom, 13)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: geometry.expandedCornerRadius, style: .continuous))
        .background {
            IslandPanelChrome(finish: store.finish, accent: store.accentColor, cornerRadius: geometry.expandedCornerRadius, followsArtwork: tab == .home && activeTool == nil && !showClipboard)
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
            if showClipboard {
                IslandClipboardView(onBack: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        showClipboard = false
                    }
                })
            } else if let tool = activeTool {
                switch tool {
                case .timer:
                    IslandTimerView(onBack: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            activeTool = nil
                        }
                    })
                case .pomodoro:
                    IslandPomodoroDetailView(store: store, onBack: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            activeTool = nil
                        }
                    })
                case .stats:
                    IslandSystemStatsView(onBack: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            activeTool = nil
                        }
                    })
                case .agents:
                    IslandAgentsView(onBack: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            activeTool = nil
                        }
                    })
                }
            } else {
                panelBody(for: tab)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(height: Self.unifiedContentHeight, alignment: .top)
        .animation(.easeOut(duration: 0.2), value: tab)
        .animation(.easeOut(duration: 0.2), value: activeTool)
        .animation(.easeOut(duration: 0.2), value: showClipboard)
    }

    @ViewBuilder
    private func panelBody(for tab: Tab) -> some View {
        switch tab {
        case .today:
            IslandTodayView(store: store, calendar: calendar, open: { target in
                self.tab = target
                island.lastInteraction = Date()
            }, openTool: { tool in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    self.activeTool = tool
                }
            })
        case .calendar: IslandCalendarView(accent: store.accentColor, calendar: monthCalendar)
        case .homework: homeworkPanel
        case .notes: IslandNotesView(store: store, island: island)
        case .focus: IslandFocusPanel(store: store, calendar: calendar)
        case .home: IslandMusicPanel(accent: store.accentColor)
        }
    }

    // MARK: Homework

    private var pendingHomework: [CalendarEntry] { store.pendingHomework(calendar.homework) }
    private var doneHomework: [CalendarEntry] { calendar.homework.filter { store.isDone($0) } }

    private var homeworkPanel: some View {
        let pending = pendingHomework
        let nextTest = calendar.upcomingTests(after: Date()).first { !store.isDone($0) }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("Homework")
                    .font(DroppyUI.font(11, .semibold))
                    .foregroundStyle(.white)
                Text(pending.isEmpty ? "all done" : "\(pending.count) to do")
                    .font(DroppyUI.font(8.5))
                    .foregroundStyle(.white.opacity(0.35))
                Spacer()
                Text("Next 10 days")
                    .font(DroppyUI.font(8))
                    .foregroundStyle(.white.opacity(0.28))
            }

            if !calendar.homework.isEmpty {
                HStack(spacing: 6) {
                    homeworkStat(homeworkCount(dayOffset: 0), "today", tint: DroppyUI.amber)
                    homeworkStat(homeworkCount(dayOffset: 1), "tomorrow", tint: store.accentColor)
                    homeworkStat(doneHomework.count, "done", tint: store.accentColor)
                }
                .padding(.bottom, 2)
            }

            if let nextTest {
                testBanner(nextTest)
                // Revision only matters when the test is close; a mock months away
                // gets the banner and nothing more.
                if nextTest.start < Date().addingTimeInterval(14 * 24 * 3600),
                   let subject = RevisionSubject.matching(nextTest.homeworkParts.subject ?? nextTest.title) {
                    revisionCard(test: nextTest, subject: subject)
                }
            }

            if calendar.homework.isEmpty {
                VStack(spacing: 8) {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        Circle().fill(.white.opacity(0.25)).frame(width: 4, height: 4)
                        Text("Nothing due — enjoy the gap.")
                            .font(DroppyUI.font(9.5))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(visibleHomework.groups) { group in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(group.label.uppercased())
                                    .font(DroppyUI.font(7, .bold))
                                    .tracking(0.6)
                                    .foregroundStyle(.white.opacity(0.32))
                                    .padding(.leading, 7)
                            ForEach(group.items) { item in
                                homeworkRow(item)
                            }
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: .infinity)
                if visibleHomework.hidden > 0 {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { showAllHomework = true }
                    } label: {
                        Text("+\(visibleHomework.hidden) more")
                            .font(DroppyUI.font(8, .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .padding(.leading, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Show every item")
                } else if showAllHomework, calendar.homework.count > 6 {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { showAllHomework = false }
                    } label: {
                        Text("Show less")
                            .font(DroppyUI.font(8, .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .padding(.leading, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DroppyPressStyle())
                }
            }
        }
        .task { await revision.refresh() }
    }

    private func testBanner(_ test: CalendarEntry) -> some View {
        let days = Calendar.current.dateComponents(
            [.day],
            from: Calendar.current.startOfDay(for: Date()),
            to: Calendar.current.startOfDay(for: test.start)
        ).day ?? 0
        let when = days <= 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
        return HStack(spacing: 8) {
            Text("TEST")
                .font(DroppyUI.font(7, .bold))
                .tracking(0.6)
                .foregroundStyle(DroppyUI.test)
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(DroppyUI.test.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(test.homeworkParts.title)
                .font(DroppyUI.font(9.5, .semibold))
                .foregroundStyle(DroppyUI.text)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(test.start.formatted(.dateTime.weekday(.abbreviated).day())) · \(when)")
                .font(DroppyUI.font(8.5, .semibold).monospacedDigit())
                .foregroundStyle(days <= 2 ? DroppyUI.test : DroppyUI.textSecondary)
                .fixedSize()
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(DroppyUI.cardRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
    }

    /// Revision for the next test: what StudyEnhanced has for that subject, and a
    /// focus session that carries the subject with it.
    private func revisionCard(test: CalendarEntry, subject: RevisionSubject) -> some View {
        let decks = revision.topics(for: subject, stage: RevisionSubject.stage(namedIn: test.title))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                IconBadge(symbol: "book.closed", tint: store.accentColor, size: 18)
                Text("REVISE · \(subject.name.uppercased())")
                    .font(DroppyUI.font(7, .bold))
                    .tracking(0.6)
                    .foregroundStyle(store.accentColor)
                Spacer(minLength: 4)
                Text(subject.code)
                    .font(DroppyUI.font(8, .semibold).monospacedDigit())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize()
            }

            if decks.isEmpty {
                Text("No \(subject.name) decks in StudyEnhanced yet")
                    .font(DroppyUI.font(9))
                    .foregroundStyle(DroppyUI.textSecondary)
            } else {
                ForEach(decks.prefix(2)) { deck in
                    HStack(spacing: 6) {
                        Text(deck.title)
                            .font(DroppyUI.font(9.5))
                            .foregroundStyle(DroppyUI.text)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(deck.cardsDone == 0 ? "not started" : "\(deck.cardsDone) cards done")
                            .font(DroppyUI.font(8).monospacedDigit())
                            .foregroundStyle(deck.cardsDone > 0 ? store.accentColor : DroppyUI.textTertiary)
                            .fixedSize()
                    }
                }
            }

            Button { startRevision(subject) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill").font(.system(size: 8, weight: .bold))
                    Text("Start focus · \(subject.name)")
                        .font(DroppyUI.font(9.5, .semibold))
                }
                .foregroundStyle(DroppyPalette.onAccent(store.accentHex))
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background(store.accentColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .modifier(HoverSheen(radius: 9, amount: 0.10))
            .help("Start a focus session for \(subject.name)")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(DroppyUI.cardRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
    }

    private func startRevision(_ subject: RevisionSubject) {
        PomodoroTimer.shared.startRevising(subject.name)
        store.playFeedback("Pop")
        tab = .focus
    }

    private func homeworkStat(_ count: Int, _ label: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(count)")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(count > 0 ? tint : DroppyUI.textTertiary)
            Text(label)
                .font(DroppyUI.font(8.5, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(
            Color.white.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
    }

    private func homeworkCount(dayOffset: Int) -> Int {
        let days = Calendar.current
        guard let day = days.date(byAdding: .day, value: dayOffset, to: days.startOfDay(for: Date())) else { return 0 }
        return pendingHomework.filter { days.isDate($0.start, inSameDayAs: day) }.count
    }

    private func homeworkRow(_ item: CalendarEntry) -> some View {
        let parts = item.homeworkParts
        let tint = subjectTint(item)
        let done = store.isDone(item)
        let isSoon = !done && (Calendar.current.isDateInToday(item.start) || Calendar.current.isDateInTomorrow(item.start))

        return Button {
            if let link = item.link { NSWorkspace.shared.open(link) }
        } label: {
            HStack(spacing: 7) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        store.toggleDone(item)
                    }
                    store.playFeedback("Pop")
                } label: {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.system(size: 13, weight: .light))
                        .foregroundStyle(done ? store.accentColor : DroppyUI.textSecondary)
                        .frame(width: 18, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .help(done ? "Mark as not done" : "Mark as done")
                .accessibilityLabel(done ? "Mark \(parts.title) as not done" : "Mark \(parts.title) as done")

                RoundedRectangle(cornerRadius: 1.5)
                    .fill(tint.opacity(done ? 0.35 : 1))
                    .frame(width: 2.5, height: 24)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        if item.isAssessment && !done {
                            Text("TEST")
                                .font(DroppyUI.font(6.5, .bold))
                                .tracking(0.5)
                                .foregroundStyle(DroppyUI.test)
                                .padding(.horizontal, 4)
                                .frame(height: 12)
                                .background(DroppyUI.test.opacity(0.14), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        }
                        Text(parts.title)
                            .font(DroppyUI.font(9.5, .semibold))
                            .strikethrough(done)
                            .foregroundStyle(.white.opacity(done ? 0.4 : 0.9))
                            .lineLimit(1)
                    }
                    Text(parts.subject ?? "Homework")
                        .font(DroppyUI.font(8))
                        .foregroundStyle(tint.opacity(done ? 0.35 : 0.75))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(done ? item.start.formatted(.dateTime.weekday(.abbreviated)) : item.start.formatted(date: .omitted, time: .shortened))
                    .font(DroppyUI.font(8, .semibold).monospacedDigit())
                    .foregroundStyle(isSoon ? DroppyUI.amber : .white.opacity(done ? 0.3 : 0.45))
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .background(
                        (isSoon ? DroppyUI.amber : Color.white).opacity(isSoon ? 0.14 : 0.06),
                        in: Capsule()
                    )
            }
            .padding(.leading, 3)
            .padding(.trailing, 7)
            .padding(.vertical, 4)
            .modifier(HoverRowStyle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(item.link == nil ? "" : "Open in Canvas")
    }

    /// Homework still to do, grouped under its due day, soonest first, then
    /// one "Done" group. The day lives in the header, so rows carry the time.
    private var homeworkGroups: [HomeworkGroup] {
        let days = Calendar.current
        var groups = Dictionary(grouping: pendingHomework) { days.startOfDay(for: $0.start) }
            .sorted { $0.key < $1.key }
            .map { day, items in
                let label: String
                if days.isDateInToday(day) { label = "Today" }
                else if days.isDateInTomorrow(day) { label = "Tomorrow" }
                else { label = day.formatted(.dateTime.weekday(.wide).day()) }
                return HomeworkGroup(id: "\(day.timeIntervalSince1970)", label: label, items: items.sorted { $0.start < $1.start })
            }
        let done = doneHomework.sorted { $0.start < $1.start }
        if !done.isEmpty {
            groups.append(HomeworkGroup(id: "done", label: "Done", items: done))
        }
        return groups
    }

    private var visibleHomework: (groups: [HomeworkGroup], hidden: Int) {
        if showAllHomework { return (homeworkGroups, 0) }
        var budget = 6
        var groups: [HomeworkGroup] = []
        for group in homeworkGroups where budget > 0 {
            let items = group.items.prefix(budget)
            groups.append(HomeworkGroup(id: group.id, label: group.label, items: Array(items)))
            budget -= items.count
        }
        let shown = groups.reduce(0) { $0 + $1.items.count }
        return (groups, calendar.homework.count - shown)
    }

    /// Per-subject tint, matching the palette the timetable itself uses, so the
    /// homework list reads like the calendar's day schedule.
    private func subjectTint(_ item: CalendarEntry) -> Color {
        let subject = item.homeworkParts.subject?.lowercased() ?? ""
        if subject.contains("math") { return Color(hex: "#8B5CF6") }
        if subject.contains("computer") { return Color(hex: "#0A84FF") }
        if subject.contains("geog") { return Color(hex: "#32D74B") }
        if subject.contains("global") || subject.contains("perspectives") { return Color(hex: "#FF9F0A") }
        return DroppyUI.amber
    }

    private struct HomeworkGroup: Identifiable {
        let id: String
        let label: String
        let items: [CalendarEntry]
    }

    // MARK: Tiny tab strip

    private var tabCapsule: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { item in
                Button {
                    tab = item
                    island.lastInteraction = Date()
                    store.playFeedback("Pop")
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: tab == item ? .semibold : .medium))
                            .foregroundStyle(tab == item ? store.accentColor : DroppyUI.textSecondary)
                            .shadow(color: tab == item ? store.accentColor.opacity(0.4) : .clear, radius: 4)
                        Text(item.shortLabel)
                            .font(DroppyUI.font(8, tab == item ? .bold : .medium))
                    }
                    .foregroundStyle(tab == item ? DroppyUI.text : DroppyUI.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background {
                        if tab == item {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [.white.opacity(0.14), .white.opacity(0.06)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [.white.opacity(0.18), .white.opacity(0.06)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 1
                                        )
                                }
                                .matchedGeometryEffect(id: "tab", in: tabSelection)
                        }
                    }
                    .contentShape(Rectangle())
                    .overlay(alignment: .topTrailing) {
                        if item == .homework,
                           pendingHomework.contains(where: { Calendar.current.isDateInToday($0.start) }) {
                            Circle()
                                .fill(DroppyUI.amber)
                                .frame(width: 4.5, height: 4.5)
                                .shadow(color: DroppyUI.amber.opacity(0.85), radius: 2.5)
                                .offset(x: -3, y: 2)
                        }
                    }
                }
                .buttonStyle(DroppyPressStyle())
                .modifier(HoverSheen(radius: 12, amount: 0.05))
                .help(item.label)
            }
        }
        .padding(4)
        .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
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
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: tab)
    }

    private var bottomNavigation: some View {
        Group {
            if activeTool != nil || showClipboard {
                VStack(spacing: 7) {
                    if let currentTool = activeTool {
                        HStack(spacing: 6) {
                            ForEach(ToolView.allCases) { item in
                                Button {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                        activeTool = item
                                    }
                                } label: {
                                    Text(item.rawValue)
                                        .font(DroppyUI.font(9, currentTool == item ? .bold : .medium))
                                        .foregroundStyle(currentTool == item ? .white : .white.opacity(0.45))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(
                                            currentTool == item ? Color.white.opacity(0.18) : Color.white.opacity(0.06),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(DroppyPressStyle())
                            }
                        }
                    }

                    HStack(spacing: 24) {
                        dockButton(icon: "house.fill", isSelected: activeTool == nil && !showClipboard) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                activeTool = nil
                                showClipboard = false
                                tab = .today
                            }
                        }

                        dockButton(icon: "tray.fill", isSelected: activeTool == nil && !showClipboard && tab == .homework) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                activeTool = nil
                                showClipboard = false
                                tab = .homework
                            }
                        }

                        dockButton(icon: "square.grid.2x2.fill", isSelected: activeTool != nil) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                showClipboard = false
                                if activeTool == nil {
                                    activeTool = .timer
                                }
                            }
                        }

                        dockButton(icon: "doc.on.clipboard.fill", isSelected: showClipboard) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                activeTool = nil
                                showClipboard = true
                            }
                        }

                        dockButton(icon: "gearshape.fill", isSelected: false) {
                            store.playFeedback("Pop")
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(DroppyUI.cardSunken, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    tabCapsule

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            activeTool = .timer
                        }
                    } label: {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .frame(width: 32, height: 40)
                            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                            }
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Tools: Timer, Pomodoro, System Stats, Agents")

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            showClipboard = true
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .frame(width: 32, height: 40)
                            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                            }
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Clipboard")
                }
            }
        }
    }

    private func dockButton(icon: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.45))
                .frame(width: 24, height: 24)
                .background(isSelected ? Color.white.opacity(0.18) : Color.clear, in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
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
            let notchWidth = geometry.compactFrame.width
            let wing = max(46, (proxy.size.width - notchWidth) / 2)
            // One identity per wing state, so swapping content (charging, music starts,
            // focus begins, note pinned) crossfades instead of hard-cutting.
            let isChargingHUD = stats.isChargingHUDActive
            let leftID = isChargingHUD ? "charging" : (player.isPlaying ? "music" : (store.pinnedNote.map { "note-\($0.id)" } ?? "date"))
            let rightID = isChargingHUD ? "battery" : (player.isPlaying ? "music" : (pomodoro.isRunning ? "focus" : "clock"))

            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if isChargingHUD {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(DroppyUI.mint)
                        Text("Charging")
                            .font(DroppyUI.font(9.5, .semibold))
                            .foregroundStyle(DroppyUI.mint)
                    } else if player.isPlaying {
                        ArtworkTile(cornerRadius: 4)
                            .frame(width: 18, height: 18)
                            .overlay {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
                            }
                        LiveWaveform()
                            .frame(width: 20, height: 11)
                    } else if let note = store.pinnedNote {
                        Button(action: onOpenNotes) {
                            HStack(spacing: 5) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(store.accentColor)
                                Text(note.text)
                                    .font(DroppyUI.font(9.5, .medium))
                                    .foregroundStyle(DroppyUI.text)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(note.text + " — click to open Notes")
                        .accessibilityLabel("Pinned note: " + note.text)
                    } else {
                        IslandDate()
                    }
                }
                .id(leftID)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.18), value: leftID)
                .padding(.leading, 12)
                .frame(width: wing, alignment: .leading)

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    if isChargingHUD {
                        Text("\(stats.battery.level)%")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        Image(systemName: "battery.100.bolt")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DroppyUI.mint)
                    } else if player.isPlaying {
                        Text(player.trackName)
                            .font(DroppyUI.font(9.5, .medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentTransition(.opacity)
                            .animation(.easeOut(duration: 0.2), value: player.trackName)
                        Button { player.playPause() } label: {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 15, height: 15)
                                .background(.white.opacity(0.14), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Pause")
                    } else if pomodoro.isRunning {
                        Text("\(pomodoro.phase == .focus ? "Focus" : "Rest") \(islandClock(pomodoro.remaining))")
                            .font(DroppyUI.font(9.5, .medium))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                        Button { pomodoro.toggle() } label: {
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
                        // Re-evaluated each minute so the pill moves on to the next
                        // entry without waiting for a calendar refresh.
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

// MARK: - Music

private struct IslandMusicPanel: View {
    let accent: Color
    @ObservedObject private var player = NowPlayingService.shared

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                HStack(spacing: 11) {
                ArtworkTile(cornerRadius: 10)
                    .frame(width: 44, height: 44)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.white.opacity(0.13), lineWidth: 0.5)
                    }
                    .shadow(color: (player.artworkTint ?? .black).opacity(0.5), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 1) {
                    Text(player.trackName)
                        .font(DroppyUI.font(12.5, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    Text(player.artistName)
                        .font(DroppyUI.font(10))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    if let source = player.source {
                        Text(player.isPlaying ? "Playing in \(source)" : "Paused · \(source)")
                            .font(DroppyUI.font(8, .medium))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .lineLimit(1)
                            .padding(.top, 1)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: player.trackName)
                .animation(.easeOut(duration: 0.2), value: player.artistName)

                Spacer(minLength: 6)

                HStack(spacing: 14) {
                    compactIcon("backward.fill", size: 10.5) { player.previous() }
                    Button { player.playPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(.white.opacity(0.14), in: Circle())
                            .overlay { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
                            .contentShape(Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .modifier(HoverSheen(radius: 99, amount: 0.08))
                    compactIcon("forward.fill", size: 10.5) { player.next() }
                }

                if let source = player.source, let icon = player.sourceIcon(for: source) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 13, height: 13)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .help(source)
                }

                WaveformBadge(player: player, height: 12, width: 15)
                    .padding(.leading, 2)
            }

            HStack(spacing: 6) {
                Text(islandClock(player.elapsed))
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule()
                            .fill(.white.opacity(0.9))
                            .frame(width: max(3, proxy.size.width * player.progress))
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onEnded { value in
                            player.seek(toFraction: value.location.x / max(1, proxy.size.width))
                        }
                    )
                }
                .frame(height: 3)
                Text("-" + islandClock(max(0, player.duration - player.elapsed)))
            }
            .font(.system(size: 7.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.42))

            if player.source != nil {
                IslandVolumeSlider(player: player, tint: .white.opacity(0.85))
                    .padding(.top, 2)
            }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }

    private func compactIcon(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .modifier(HoverSheen(radius: 99, amount: 0.06))
    }
}

// MARK: - Focus

private struct IslandFocusPanel: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    @ObservedObject private var pomodoro = PomodoroTimer.shared

    var body: some View {
        let tint = pomodoro.phase == .focus ? store.accentColor : DroppyUI.rest
        let onTint = DroppyPalette.onAccent(pomodoro.phase == .focus ? store.accentHex : DroppyUI.restHex)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 16) {
                ZStack {
                    Circle().stroke(.white.opacity(0.09), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: max(0.002, pomodoro.progress))
                        .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text(islandClock(pomodoro.remaining))
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .tracking(-0.6)
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        Text(pomodoro.isRunning ? "running" : "paused")
                            .font(DroppyUI.font(8, .medium))
                            .foregroundStyle(pomodoro.isRunning ? tint : DroppyUI.textTertiary)
                    }
                }
                .frame(width: 104, height: 104)
                .animation(.easeOut(duration: 0.4), value: pomodoro.progress)

                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 4) {
                        lengthMenu(.focus, title: "Focus", minutes: pomodoro.focusMinutes, choices: [15, 20, 25, 30, 45, 50, 60, 90], tint: store.accentColor)
                        lengthMenu(.rest, title: "Rest", minutes: pomodoro.restMinutes, choices: [5, 10, 15, 20, 30], tint: DroppyUI.rest)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        if let subject = pomodoro.revisionSubject, pomodoro.phase == .focus {
                            focusDetail("book.closed", "Revising \(subject)")
                        }
                        focusDetail(
                            "clock",
                            pomodoro.isRunning
                                ? "Ends at \(islandShortTime(Date().addingTimeInterval(pomodoro.remaining)))"
                                : "\(Int((pomodoro.total / 60).rounded())) min \(pomodoro.phase == .focus ? "session" : "break")"
                        )
                        if let event = calendar.upcomingEvent(after: Date()) {
                            focusDetail(
                                "calendar",
                                event.start <= Date() ? "\(event.title) until \(islandShortTime(event.end))" : "Next: \(event.title) at \(islandShortTime(event.start))"
                            )
                        }
                        if let note = store.pinnedNote {
                            focusDetail("pin", note.text)
                        }
                    }

                    HStack(spacing: 4) {
                        Text("Add time")
                            .font(DroppyUI.font(8.5, .medium))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .padding(.trailing, 2)
                        ForEach([1, 5, 10], id: \.self) { minutes in
                            Button { pomodoro.addTime(TimeInterval(minutes * 60)) } label: {
                                Text("+\(minutes)m")
                                    .font(DroppyUI.font(9, .semibold).monospacedDigit())
                                    .foregroundStyle(DroppyUI.text)
                                    .padding(.horizontal, 8)
                                    .frame(height: 20)
                                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(DroppyUI.stroke, lineWidth: 1)
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(DroppyPressStyle())
                            .modifier(HoverSheen(radius: 7))
                            .help("Add \(minutes) minute\(minutes == 1 ? "" : "s") to this \(pomodoro.phase == .focus ? "session" : "break")")
                            .disabled(pomodoro.total >= PomodoroTimer.maximumDuration)
                        }
                    }

                    HStack(spacing: 8) {
                        Button { pomodoro.toggle() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: pomodoro.isRunning ? "pause.fill" : "play.fill")
                                    .contentTransition(.symbolEffect(.replace))
                                    .font(.system(size: 9.5, weight: .bold))
                                Text(pomodoro.isRunning ? "Pause" : "Start")
                                    .font(DroppyUI.font(10, .semibold))
                                    .contentTransition(.opacity)
                            }
                            .foregroundStyle(onTint)
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .background(
                                tint,
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .modifier(HoverSheen(radius: 11, amount: 0.10))

                        focusIcon("arrow.counterclockwise") { pomodoro.reset() }
                            .help("Reset")
                        focusIcon("forward.end.fill") { pomodoro.skip() }
                            .help(pomodoro.phase == .focus ? "Skip to rest" : "Skip to focus")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        // Phase flips (focus ⇄ rest) retint the ring, button and chips in one
        // smooth pass instead of snapping, without touching the per-second tick.
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: pomodoro.phase)
        .animation(.easeOut(duration: 0.2), value: pomodoro.isRunning)
    }

    /// The phase chip doubles as a menu for that phase's standard length.
    private func lengthMenu(_ phase: PomodoroTimer.Phase, title: String, minutes: Int, choices: [Int], tint: Color) -> some View {
        let active = pomodoro.phase == phase
        return Menu {
            ForEach(choices, id: \.self) { choice in
                Button {
                    pomodoro.setMinutes(choice, for: phase)
                } label: {
                    if choice == minutes {
                        Label("\(choice) minutes", systemImage: "checkmark")
                    } else {
                        Text("\(choice) minutes")
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text("\(title) · \(minutes)")
                Image(systemName: "chevron.down")
                    .font(.system(size: 6, weight: .bold))
            }
            .font(DroppyUI.font(8.5, .semibold))
            .foregroundStyle(active ? tint : DroppyUI.textTertiary)
            .padding(.horizontal, 8)
            .frame(height: 18)
            .background((active ? tint : .white).opacity(active ? 0.15 : 0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .modifier(HoverSheen(radius: 99, amount: 0.06))
        .help("\(title) length")
    }

    private func focusDetail(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(DroppyUI.textTertiary)
                .frame(width: 12)
            Text(text)
                .font(DroppyUI.font(9.5))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
        }
    }

    private func focusIcon(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.07), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .modifier(HoverSheen(radius: 99, amount: 0.06))
    }
}

// MARK: - Panel chrome
//
// Glass, hairline and shadows for the open island. Tinted by album art, so it
// observes the player itself; the shadows are cast by a plain shape rather than
// by the live content, so they are not re-blurred whenever the content changes.

private struct IslandPanelChrome: View {
    let finish: IslandFinish
    let accent: Color
    let cornerRadius: CGFloat
    /// Only the Music tab takes on the album art's colour; everywhere else the
    /// glass stays neutral so the accent and the timetable colours read cleanly.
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
    /// The entry on now, or the next one today.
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

private struct NotchContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The display the island currently lives on, so the content can recompute its
/// notch inset when displays change.
@MainActor
final class IslandScreenModel: ObservableObject {
    @Published var screen: NSScreen

    init(screen: NSScreen) {
        self.screen = screen
    }
}

/// Slim volume row for the Music tab. Drags update the published value right
/// away; the service debounces the actual AppleScript call.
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
