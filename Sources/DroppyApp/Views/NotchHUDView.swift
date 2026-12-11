import CoreFoundation
import SwiftUI

/// A notch-first island: a pill that hugs the camera housing and a small panel
/// that opens just beneath it. Agents, schedule, notes, music and clips — no app window.
struct NotchHUDView: View {
    /// Re-render trigger when the app language changes.
    @ObservedObject private var l10n = L10n.shared

    /// Declaration order is pager order. Agents leads, ahead of the shelf.
    enum Tab: String, CaseIterable, Identifiable {
        case agents
        case usage
        case today
        case homework
        case notes
        case files
        case clipboard
        case shelf

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .shelf: "music.note"
            case .today: "calendar"
            case .files: "folder.fill"
            case .homework: "checklist"
            case .notes: "note.text"
            case .agents: "sparkles"
            case .usage: "chart.bar.xaxis"
            case .clipboard: "doc.on.clipboard.fill"
            }
        }

        var shortLabel: String {
            switch self {
            case .shelf: "Music"
            case .today: "Schedule"
            case .files: "Files"
            case .homework: "Homework"
            case .notes: "Notes"
            case .agents: "Agents"
            case .usage: "Usage"
            case .clipboard: "Clips"
            }
        }

        var label: String {
            switch self {
            case .shelf: "Shelf"
            case .today: "Schedule"
            case .files: "Today's Files"
            case .homework: "Homework & Tasks"
            case .notes: "Notes & To-dos"
            case .agents: "Agents"
            case .usage: "Usage & Limits"
            case .clipboard: "Clipboard History"
            }
        }

        /// The tab's colour signature, shared by its header pip and active pill.
        var tint: Color {
            switch self {
            case .agents: DroppyUI.mint
            case .usage: DroppyUI.Palette.usageSky
            case .today: DroppyUI.info
            case .homework: DroppyUI.amber
            case .notes: DroppyUI.caution
            case .files: DroppyUI.activity
            case .clipboard: DroppyUI.Palette.clipboardPeriwinkle
            case .shelf: .white.opacity(0.7)
            }
        }
    }

    /// A place to open at, for shortcuts and the menu bar.
    enum Destination: Equatable {
        case clipboard
        case agents
        case shelf(ShelfPage)
        case page(Tab)
        /// Notes, with the keyboard in the add field.
        case newNote
    }

    @ObservedObject var store: DroppyStore
    @ObservedObject var island: IslandState
    @ObservedObject var screenModel: IslandScreenModel
    @ObservedObject private var calendar = CalendarService.shared
    let onExpand: (Bool) -> Void
    /// Files page history source. The running app uses the shared store; snapshot
    /// review injects fixtures so a render never reads the owner's copies.
    let filesClipboard: ClipboardService?
    var onContentHeight: ((CGFloat) -> Void)?
    var onPreferredWidth: ((CGFloat) -> Void)?
    @State private var tab: Tab = .today
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.snapshotIncreaseContrast) private var snapshotIncreaseContrast
    @AppStorage(SettingsKey.shelfEnabled, store: .droppy) private var shelfEnabled = true
    @ObservedObject private var screenshotMonitor = ScreenshotMonitorService.shared
    @State private var lastCalendarRefresh = Date.distantPast
    @State private var prewarmingExpanded = false
    /// Preserved across island tab switches so returning to Clips keeps warm
    /// file-availability statuses, app-icon badges, and AirDrop capability.
    @StateObject private var clipAvailability = ClipAvailabilityStore(
        probe: ClipboardService.shared.fileProbe,
        currentItems: { ClipboardService.shared.items }
    )
    @StateObject private var clipSourceIcons = ClipSourceIconCache()
    @State private var clipNearbyCapability = ClipNearbyCapability()

    init(store: DroppyStore, island: IslandState, screenModel: IslandScreenModel, onExpand: @escaping (Bool) -> Void, initialTab: Tab = .today, initialClipboard: Bool = false, filesClipboard: ClipboardService? = nil, onContentHeight: ((CGFloat) -> Void)? = nil, onPreferredWidth: ((CGFloat) -> Void)? = nil) {
        self.store = store
        self.island = island
        self.screenModel = screenModel
        self.onExpand = onExpand
        self.filesClipboard = filesClipboard
        self.onContentHeight = onContentHeight
        self.onPreferredWidth = onPreferredWidth
        if initialClipboard {
            _tab = State(initialValue: .clipboard)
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
            if island.isExpanded || island.isPanelMounted || prewarmingExpanded {
                expandedPanel
                    .opacity(prewarmingExpanded && !island.isPanelMounted ? 0 : 1)
                    .allowsHitTesting(!prewarmingExpanded || island.isPanelMounted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .id(l10n.revision)
        .onAppear {
            DroppyUI.updateTypeScale(dynamicTypeSize)
            DroppyUI.updateIncreasedContrast(snapshotOverride: snapshotIncreaseContrast)
        }
        .onChange(of: dynamicTypeSize) { _, size in DroppyUI.updateTypeScale(size) }
        .onPreferenceChange(NotchContentHeightKey.self) { height in
            guard height > 0, !prewarmingExpanded else { return }
            onContentHeight?(height)
        }
        .onAppear {
            onPreferredWidth?(460)
        }
        .onChange(of: tab) { _, new in
            if ValidationRecorder.isEnabled {
                // Like the open probe's committed stop signal: a main-queue block
                // can still precede Core Animation's commit, so observe the first
                // beforeWaiting pass after the transaction instead. This is only
                // installed for explicitly opted-in validation launches.
                let switchedTab = new.rawValue
                let observer = CFRunLoopObserverCreateWithHandler(
                    kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_000_001
                ) { _, _ in
                    ValidationRecorder.pageSwitchCommitted(tab: switchedTab)
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            }
            onPreferredWidth?(460)
            island.lastInteraction = Date()
            // The school pages read the timetable, so landing on one checks it
            // for news rather than showing what the last poll left.
            if island.isExpanded, new == .homework || new == .today { refreshCalendar() }
        }
        .task {
            refreshCalendar()
        }
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, !island.isPanelMounted,
                  IslandPrewarmPolicy.enabled(environment: ProcessInfo.processInfo.environment),
                  IslandPrewarmCoordinator.claim(screen: screenModel.screen) else { return }
            prewarmingExpanded = true
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            prewarmingExpanded = false
        }
        .onChange(of: island.isExpanded) { _, expanded in
            if expanded {
                prewarmingExpanded = false
                refreshCalendar()
            }
        }
        .onChange(of: island.isPanelMounted) { _, mounted in
            if mounted { prewarmingExpanded = false }
            // Reset to the user's configured opening page (Schedule by default)
            // so the next open lands cleanly where expected, never forcing Agents.
            if !mounted { tab = Self.openingTab(shelfEnabled: shelfEnabled) }
        }
        .onChange(of: island.destination) { _, destination in
            guard let destination else { return }
            switch destination {
            case .clipboard: tab = .clipboard
            case .agents: tab = .agents
            case .shelf: tab = resolved(.shelf)
            case .page(let page): tab = resolved(page)
            case .newNote:
                tab = .notes
                island.composeNote = true
            }
            island.lastInteraction = Date()
            // Long enough for a shelf opening now to read it; cleared so asking
            // for the same place again counts as a change.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { island.destination = nil }
        }
        .onChange(of: shelfEnabled) { _, enabled in
            if !enabled, tab == .shelf { tab = .today }
        }
        .task(id: island.isExpanded) {
            // Adaptive background calendar polling: avoids waking the main thread
            // every 5s while the notch is collapsed.
            let intervalSeconds: Double = island.isExpanded ? Self.calendarPollSeconds : Self.closedCalendarPollSeconds
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                if island.isExpanded || Date().timeIntervalSince(lastCalendarRefresh) >= Self.closedCalendarPollSeconds {
                    refreshCalendar()
                }
            }
        }
    }

    // MARK: Compact pill — content lives on either side of the notch

    /// How often the open island checks the timetable for changes (cheap: a file stat).
    static let calendarPollSeconds: TimeInterval = 5
    /// How stale the collapsed pill's next-entry may get before it checks.
    static let closedCalendarPollSeconds: TimeInterval = 60

    private func refreshCalendar() {
        let now = Date()
        guard IslandCalendarRefreshPolicy.shouldRefresh(lastRefresh: lastCalendarRefresh, now: now) else { return }
        lastCalendarRefresh = now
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
                },
                onWingWidth: { wing in
                    if island.compactWing != wing { island.compactWing = wing }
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
                perform: { ClipboardService.shared.acceptDrop($0) }
            )
            .transition(.opacity)
        }
    }

    // MARK: Small panel

    /// With the shelf switched off there is no Music page; a request for it
    /// lands on Schedule instead of leaving a stale tab id behind the pager.
    private func resolved(_ target: Tab) -> Tab {
        target == .shelf && !shelfEnabled ? .today : target
    }

    /// Everything open is one shape with one page control. Music is the shelf's
    /// one page; with the shelf off there is no Music page.
    private var expandedPanel: some View {
        let page = resolved(tab)
        return ShelfPanel(
            topInset: topInset,
            collapsedSize: island.compactSize,
            isOpen: island.isExpanded,
            island: island,
            accent: store.accentColor,
            navSections: taskBarSections,
            activeNav: page.rawValue,
            schoolPage: page == .shelf ? nil : AnyView(panelBody(for: page)),
            showsShelfPages: shelfEnabled,
            finish: store.finish,
            onShowShelf: { if tab != .shelf { select(.shelf) } },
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
        // Escape collapses the open island when no closer handler (the Notes
        // editor, a sheet, a search field's own cancel) took the key first.
        // The zero-size button is the window key-equivalent path (works
        // without a focused control); onExitCommand covers the responder chain.
        .background {
            if !musicOutputPicker.isOpen {
                Button("") { onExpand(false) }
                    .buttonStyle(.plain)
                    .frame(width: 0, height: 0)
                    .opacity(0.001)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityHidden(true)
                    .focusable(false)
            }
        }
        .onExitCommand { if !musicOutputPicker.isOpen { onExpand(false) } }
    }

    /// The page a fresh open lands on. Defaults to Schedule (never forcing Agents),
    /// and honours the user's Opening page preference in Settings › Shelf.
    static func openingTab(shelfEnabled: Bool, defaults: UserDefaults = .droppy) -> Tab {
        switch defaults.string(forKey: SettingsKey.openingTab) {
        case "Music": shelfEnabled ? .shelf : .today
        case "Usage": .usage
        case "Homework": .homework
        case "Notes": .notes
        case "Files": .files
        case "Clips": .clipboard
        case "Agents": .agents
        default: .today
        }
    }

    /// Organised 3-group task bar:
    /// 1. Daily: Schedule · Homework · Notes
    /// 2. Media & Files: Music · Files · Clips (matches horizontal swipe order)
    /// 3. AI: Agents · Usage
    static func taskBarGroups(shelfEnabled: Bool) -> [[Tab]] {
        [
            [.today, .homework, .notes],
            shelfEnabled ? [.shelf, .files, .clipboard] : [.files, .clipboard],
            [.agents, .usage],
        ]
    }

    /// The agent tabs kept grouped at the AI section of the task bar.
    static let agentTabs: [Tab] = [.agents, .usage]

    private var taskBarSections: [[IslandNavItem]] {
        Self.taskBarGroups(shelfEnabled: shelfEnabled).map { group in
            group.map(navItem)
        }
    }

    private func navItem(_ item: Tab) -> IslandNavItem {
        IslandNavItem(
            id: item.rawValue,
            symbol: item.icon,
            title: item.label,
            caption: item.shortLabel,
            // Agents and Usage badges are observed inside isolated dock dot views
            // so background agent polls and quota updates never invalidate NotchHUDView.
            badge: item == .homework && !HomeworkBoard.tonight(pendingHomework, now: Date()).isEmpty,
            tint: item.tint
        ) { select(item) }
    }

    /// A file dragged onto the closed notch opens Clips, where it lands.
    private func openForDrop() {
        tab = .clipboard
        island.lastInteraction = Date()
        onExpand(true)
    }

    private func select(_ requested: Tab) {
        island.lastInteraction = Date()
        let target = resolved(requested)
        guard tab != target else { return }
        withAnimation(reduceMotion ? .linear(duration: 0.01) : .spring(response: 0.19, dampingFraction: 0.88)) {
            tab = target
        }
    }

    @ViewBuilder
    private func panelBody(for tab: Tab) -> some View {
        switch tab {
        case .today:
            IslandTodayView(store: store, calendar: calendar, open: { target in
                select(target)
            })
        case .agents:
            IslandAgentsView(island: island)
        case .usage:
            IslandUsageView(island: island)
        case .homework:
            IslandHomeworkView(store: store, calendar: calendar, island: island)
        case .notes:
            IslandNotesView(store: store, island: island)
        case .files:
            IslandFilesView(clipboard: filesClipboard ?? .shared, island: island, recipeStore: .shared)
        case .clipboard:
            IslandClipboardView(
                clipboard: .shared,
                island: island,
                saveToNotes: { clip in
                    guard let draft = NoteCapture.draft(clip: clip) else { return }
                    store.addNote(draft)
                    LiveActivityCenter.shared.announce("Saved to Notes", symbol: "note.text", tint: DroppyUI.cautionHex)
                },
                availability: clipAvailability,
                sourceIcons: clipSourceIcons,
                nearbyCapability: clipNearbyCapability
            )
        case .shelf:
            // Drawn by `expandedPanel`; only reached with the shelf switched off.
            EmptyView()
        }
    }

    // MARK: Homework

    private var pendingHomework: [CalendarEntry] { store.pendingHomework(store.allHomework(calendar.homework)) }
}


enum IslandCalendarRefreshPolicy {
    static let duplicateWindow: TimeInterval = 2

    static func shouldRefresh(lastRefresh: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastRefresh) >= duplicateWindow
    }
}

enum IslandPrewarmPolicy {
    static func enabled(environment: [String: String]) -> Bool {
        environment["DROPPY_ISLAND_PREWARM"] != "0"
    }
}

@MainActor
enum IslandPrewarmCoordinator {
    private static var claimed = false

    static func claim(screen: NSScreen) -> Bool {
        guard !claimed else { return false }
        let mouse = NSEvent.mouseLocation
        let preferred = NSScreen.screens.first { NotchPanel.pointerHolds(mouse, frame: $0.frame, margin: 0) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard screen == preferred else { return false }
        claimed = true
        return true
    }
}
