import SwiftUI
import UniformTypeIdentifiers

/// Where each widget's tile routes when tapped. The Mac tile is informational
/// and has no page. Kept here so the model stays plain data.
private extension HomeWidget {
    var page: NotchHUDView.Tab? {
        switch self {
        case .schedule: .today
        case .homework: .homework
        case .agents: .agents
        case .notes: .notes
        case .clips: .clipboard
        case .mac: nil
        }
    }
}

/// Home's overview: the owner's saved pages of up to four tiles, a favourites
/// strip and (when there is more than one page) a floating page control. The
/// Edit bar adds, removes, stars and reorders tiles, saving on every change.
/// Tiles that watch busy services (agents, clips, system stats) stay their own
/// views with their own polls, so a redraw is still scoped to one tile.
struct HomeOverviewGrid: View {
    @ObservedObject var store: DroppyStore
    let open: (NotchHUDView.Tab) -> Void

    private static let widgetDragType = UTType(exportedAs: "local.febose.droppy.homewidget")

    private let layoutStore = HomeLayoutStore()
    @State private var layout = HomeWidgetLayout.default
    @State private var currentPage = 0
    @State private var editing = false
    @State private var dragging: HomeWidget?

    var body: some View {
        VStack(spacing: DroppyUI.Space.s) {
            pageGrid
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar
                .frame(height: 24)
        }
        .onAppear(perform: load)
    }

    // MARK: - Pages

    private var clampedPage: Int { min(max(0, currentPage), max(0, layout.pages.count - 1)) }

    private var currentWidgets: [HomeWidget] {
        guard !layout.pages.isEmpty else { return [] }
        return layout.pages[clampedPage]
    }

    private var pageGrid: some View {
        Grid(horizontalSpacing: DroppyUI.Space.s + 2, verticalSpacing: DroppyUI.Space.s + 2) {
            GridRow { cell(at: 0); cell(at: 1) }
            GridRow { cell(at: 2); cell(at: 3) }
        }
    }

    @ViewBuilder
    private func cell(at index: Int) -> some View {
        if index < currentWidgets.count {
            tileCell(currentWidgets[index], page: clampedPage, index: index)
        } else if editing {
            emptyCell(page: clampedPage, index: index)
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// A dashed slot in edit mode: a drop target for a tile from another slot.
    private func emptyCell(page: Int, index: Int) -> some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.stroke, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            .onDrop(of: [Self.widgetDragType],
                    delegate: HomeWidgetDrop(targetPage: page, targetIndex: index,
                                             dragging: $dragging, layout: $layout,
                                             persist: persist))
            .opacity(dragging == nil ? 1 : 0.7)
    }

    // MARK: - Tiles

    @ViewBuilder
    private func tile(for widget: HomeWidget) -> some View {
        switch widget {
        case .schedule: HomeScheduleTile { open(.today) }
        case .homework: HomeHomeworkTile(store: store) { open(.homework) }
        case .agents: HomeAgentsTile { open(.agents) }
        case .notes: HomeNotesTile(store: store) { open(.notes) }
        case .clips: HomeClipsTile { open(.clipboard) }
        case .mac: HomeMacTile()
        }
    }

    @ViewBuilder
    private func tileCell(_ widget: HomeWidget, page: Int, index: Int) -> some View {
        let tileView = tile(for: widget).id(widget.rawValue)
        if editing {
            ZStack(alignment: .topLeading) {
                tileView.allowsHitTesting(false)
                editControls(for: widget)
            }
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            .onDrag { dragProvider(for: widget) }
            .onDrop(of: [Self.widgetDragType],
                    delegate: HomeWidgetDrop(targetPage: page, targetIndex: index,
                                             dragging: $dragging, layout: $layout,
                                             persist: persist))
            .opacity(dragging == widget ? 0.5 : 1)
        } else {
            tileView
        }
    }

    private func editControls(for widget: HomeWidget) -> some View {
        VStack(spacing: 0) {
            HStack {
                editControl(systemName: "xmark", label: L10n.f("Remove %@", widget.label), tint: DroppyUI.test) {
                    apply(layout.removing(widget))
                }
                Spacer(minLength: 0)
                editControl(systemName: layout.favorites.contains(widget) ? "star.fill" : "star",
                            label: layout.favorites.contains(widget) ? L10n.f("Unfavourite %@", widget.label) : L10n.f("Favourite %@", widget.label),
                            tint: DroppyUI.amber) { apply(layout.togglingFavorite(widget)) }
            }
            Spacer(minLength: 0)
            HStack {
                editControl(systemName: "chevron.left", label: L10n.f("Move %@ left", widget.label)) {
                    move(widget, by: -1)
                }
                Spacer(minLength: 0)
                editControl(systemName: "chevron.right", label: L10n.f("Move %@ right", widget.label)) {
                    move(widget, by: 1)
                }
            }
        }
        .padding(DroppyUI.Space.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func editControl(systemName: String, label: String, tint: Color = DroppyUI.text,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .background(Color.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: - Bottom bar: favourites / palette, page dots, Edit or Done

    private var bottomBar: some View {
        HStack(spacing: DroppyUI.Space.s) {
            if editing { paletteStrip } else { favoritesStrip }
            Spacer(minLength: 0)
            if layout.pages.count > 1 { pageControl }
            editToggle
        }
    }

    private var favoritesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DroppyUI.Space.xs) {
                ForEach(layout.favorites, id: \.self) { widget in
                    Button { if let page = widget.page { open(page) } } label: {
                        Image(systemName: widget.symbol)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(widget.tint)
                            .frame(width: 18, height: 18)
                            .background(widget.tint.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(widget.label)
                    .accessibilityLabel(widget.label)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var paletteStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DroppyUI.Space.xs) {
                ForEach(HomeWidget.allCases.filter { !layout.placed.contains($0) }, id: \.self) { widget in
                    Button { apply(layout.adding(widget, toPage: clampedPage)) } label: {
                        HStack(spacing: 3) {
                            Image(systemName: widget.symbol)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(widget.tint)
                            Text(widget.label)
                                .font(DroppyUI.font(9.5))
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(DroppyUI.card, in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.f("Add %@", widget.label))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var pageControl: some View {
        HStack(spacing: 4) {
            ForEach(layout.pages.indices, id: \.self) { page in
                Button { withAnimation(.easeOut(duration: 0.15)) { currentPage = page } } label: {
                    Circle()
                        .fill(page == clampedPage ? DroppyUI.accent : DroppyUI.textTertiary)
                        .frame(width: 5, height: 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.f("Home page %lld", page + 1))
            }
        }
    }

    private var editToggle: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { editing.toggle() } } label: {
            CapsText(editing ? L10n.s("Done") : L10n.s("Edit"),
                     tint: editing ? DroppyUI.accent : DroppyUI.textSecondary, size: 9.5)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(DroppyUI.card, in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(editing ? L10n.s("Done editing") : L10n.s("Edit widgets"))
    }

    // MARK: - Mutations

    private func load() {
        let loaded = layoutStore.load()
        layout = loaded
        currentPage = min(max(0, currentPage), max(0, loaded.pages.count - 1))
    }

    /// Every edit persists at once; there is no separate Save step.
    private func apply(_ newLayout: HomeWidgetLayout?) {
        guard let newLayout else { return }
        layout = newLayout
        layoutStore.save(newLayout)
    }

    private func persist() { layoutStore.save(layout) }

    private func move(_ widget: HomeWidget, by delta: Int) {
        guard let from = layout.position(of: widget) else { return }
        let destination = from.index + delta
        guard destination >= 0, destination < layout.pages[from.page].count else { return }
        apply(layout.moving(fromPage: from.page, fromIndex: from.index,
                            toPage: from.page, toIndex: destination))
    }

    private func dragProvider(for widget: HomeWidget) -> NSItemProvider {
        dragging = widget
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.widgetDragType.identifier,
                                            visibility: .ownProcess) { done in
            done(Data(widget.rawValue.utf8), nil)
            return nil
        }
        return provider
    }
}

/// Drag a tile onto another slot. The layout binding is live, so repeated
/// `dropEntered` calls during one drag always reorder the current arrangement.
struct HomeWidgetDrop: DropDelegate {
    let targetPage: Int
    let targetIndex: Int
    @Binding var dragging: HomeWidget?
    @Binding var layout: HomeWidgetLayout
    let persist: () -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func dropEntered(info: DropInfo) {
        guard let dragging, let from = layout.position(of: dragging) else { return }
        guard from.page != targetPage || from.index != targetIndex else { return }
        guard let moved = layout.moving(fromPage: from.page, fromIndex: from.index,
                                        toPage: targetPage, toIndex: targetIndex) else { return }
        layout = moved
        persist()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// One overview tile: an icon and label, a value, and a line of detail.
struct HomeTile: View {
    let icon: String
    let label: String
    var tint: Color = DroppyUI.textSecondary
    let value: String
    let detail: String
    /// Red or amber when the detail needs you ("1 overdue", "Wants to run Bash").
    var detailTint: Color = DroppyUI.textSecondary
    var action: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(DroppyPressStyle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.15), value: hovering)
                .help(L10n.f("Open %@", label))
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DroppyUI.Space.s) {
                // A tinted well behind the glyph, painted through a mask. In
                // the shelf a symbol's own foreground style came out white for
                // some glyphs (checklist, sparkles, note.text); a mask can't.
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 21, height: 21)
                    tint
                        .frame(width: 12, height: 11)
                        .mask {
                            Image(systemName: icon)
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                }
                .accessibilityHidden(true)
                CapsText(label, tint: DroppyUI.textTertiary, size: 9.5)
                Spacer(minLength: 0)
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .opacity(hovering ? 1 : 0)
                }
            }
            Spacer(minLength: DroppyUI.Space.xs)
            Text(value)
                .font(DroppyUI.font(12.5, .semibold))
                .foregroundStyle(DroppyUI.text)
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(.opacity)
            Text(detail)
                .font(DroppyUI.font(11, detailTint == DroppyUI.textSecondary ? .regular : .medium))
                .foregroundStyle(detailTint)
                .lineLimit(1)
        }
        .padding(DroppyUI.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .notchSurface(tint: tint, highlighted: hovering)
        .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The lesson you're in (and when it ends), else the next one.
private struct HomeScheduleTile: View {
    let action: () -> Void
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            // The same Now / Next as the Schedule page: no tutor time, homework
            // deadlines or all-day entries.
            let slots = calendar.nowAndNext(on: now, now: now)
            if let next = slots.current ?? slots.next {
                let current = slots.current != nil
                HomeTile(icon: "calendar", label: current ? L10n.s("Now") : L10n.s("Next"),
                         tint: Color(hex: next.colorHex ?? "#3B82F6"), value: next.title,
                         detail: current ? L10n.f("ends in %@", islandTimeLeft(next.end.timeIntervalSince(now)))
                                         : L10n.f("%@ \u{00B7} in %@", islandShortTime(next.start), islandTimeLeft(next.start.timeIntervalSince(now))),
                         action: action)
            } else {
                HomeTile(icon: "calendar", label: L10n.s("Schedule"), value: L10n.s("Done for today"),
                         detail: now.formatted(.dateTime.weekday(.wide)), action: action)
            }
        }
    }
}

/// How much is left, and what's overdue or next.
private struct HomeHomeworkTile: View {
    @ObservedObject var store: DroppyStore
    let action: () -> Void
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        let pending = store.pendingHomework(store.allHomework(calendar.homework)).sorted { $0.start < $1.start }
        // Counted the way the Homework page groups them, so the two agree.
        let overdue = HomeworkBoard.groups(pending, now: Date()).first { $0.bucket == .overdue }?.items.count ?? 0
        HomeTile(icon: "checklist", label: L10n.s("Homework"),
                 tint: overdue > 0 ? DroppyUI.test : (pending.isEmpty ? DroppyUI.mint : DroppyUI.amber),
                 value: pending.isEmpty ? L10n.s("All done") : L10n.f("%lld to do", pending.count),
                 detail: overdue > 0 ? L10n.f("%lld overdue", overdue) : (pending.first?.homeworkDisplayTitle ?? L10n.s("Nothing due")),
                 detailTint: overdue > 0 ? DroppyUI.test : DroppyUI.textSecondary,
                 action: action)
    }
}

/// Who needs you, else how many are working and on what.
private struct HomeAgentsTile: View {
    let action: () -> Void
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        let working = monitor.sessions.filter(\.isWorking)
        if let waiting = hub.pending.first {
            HomeTile(icon: "sparkles", label: L10n.s("Agents"), tint: DroppyUI.amber,
                     value: hub.pending.count > 1 ? L10n.f("%lld need you", hub.pending.count) : L10n.f("%@ needs you", waiting.request.agentType.shortName),
                     detail: L10n.f("Wants to run %@", waiting.request.tool), detailTint: DroppyUI.amber, action: action)
        } else if let first = working.first {
            HomeTile(icon: "sparkles", label: L10n.s("Agents"), tint: AgentDisplayState.running.tint,
                     value: L10n.f("%lld running", working.count),
                     // T3 scratch threads have no project; the task says enough.
                     detail: first.project == "No project" ? first.task : L10n.f("%@ \u{00B7} %@", first.project, first.task), action: action)
        } else {
            HomeTile(icon: "sparkles", label: L10n.s("Agents"), value: L10n.s("None running"),
                     detail: L10n.s("Start one from Agents"), action: action)
        }
    }
}

/// To-dos left and the one due soonest.
private struct HomeNotesTile: View {
    @ObservedObject var store: DroppyStore
    let action: () -> Void

    var body: some View {
        let pending = NoteDue.ordered(store.notes).pending
        let overdue = pending.contains { NoteDue.isOverdue($0) }
        HomeTile(icon: "note.text", label: L10n.s("Notes"),
                 tint: overdue ? DroppyUI.test : (pending.isEmpty ? DroppyUI.mint : DroppyUI.amber),
                 value: pending.isEmpty ? (store.notes.isEmpty ? L10n.s("No notes") : L10n.s("All done")) : L10n.f("%lld to do", pending.count),
                 detail: pending.first?.text.components(separatedBy: .newlines).first ?? L10n.s("Add one from Notes"),
                 detailTint: overdue ? DroppyUI.test : DroppyUI.textSecondary,
                 action: action)
    }
}

/// Where Home's Clips tile reads from: the live history, or fixtures in snapshots.
@MainActor
enum HomeClipsSource {
    static var service: ClipboardService = .shared
}

/// How many clips are kept, and the newest.
private struct HomeClipsTile: View {
    let action: () -> Void
    @ObservedObject private var clipboard = HomeClipsSource.service

    var body: some View {
        let latest = clipboard.items.first
        HomeTile(icon: "doc.on.clipboard", label: L10n.s("Clips"), tint: DroppyUI.accent,
                 value: clipboard.items.isEmpty ? L10n.s("Nothing yet") : (clipboard.items.count == 1 ? L10n.f("%lld clip", clipboard.items.count) : L10n.f("%lld clips", clipboard.items.count)),
                 detail: latest.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first ?? "" }
                    ?? (clipboard.isPaused ? L10n.s("History paused") : L10n.s("Copy something")),
                 action: action)
    }
}

/// Battery (or CPU on a Mac without one), CPU and memory.
private struct HomeMacTile: View {
    @ObservedObject private var stats = SystemStatsService.shared

    var body: some View {
        let cpu = L10n.f("CPU %lld%%", Int((stats.cpuUsageFraction * 100).rounded()))
        // Used memory only: "9.6 / 16 GB" didn't fit beside the CPU.
        let memory = String(format: "%.1f GB", Double(stats.memory.usedBytes) / 1_073_741_824)
        if stats.battery.hasBattery {
            HomeTile(icon: stats.battery.symbolName, label: L10n.s("Mac"),
                     tint: stats.battery.isCharging ? DroppyUI.mint : (stats.battery.level <= 20 ? DroppyUI.test : DroppyUI.textSecondary),
                     value: stats.battery.isCharging ? L10n.f("%lld%% \u{00B7} charging", stats.battery.level) : L10n.f("%lld%%", stats.battery.level),
                     detail: stats.battery.level <= 20 && !stats.battery.isCharging ? L10n.s("Low \u{00B7} plug in soon") : L10n.f("%@ \u{00B7} %@", cpu, memory),
                     detailTint: stats.battery.level <= 20 && !stats.battery.isCharging ? DroppyUI.test : DroppyUI.textSecondary)
        } else {
            HomeTile(icon: "cpu", label: L10n.s("Mac"), value: cpu, detail: memory)
        }
    }
}

/// What's left of today, when nothing is playing: up to three timed
/// entries (the one you're in first), each with its colour and times.
struct HomeAgenda: View {
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let left = Self.remaining(calendar.events(on: now), now: now)
            VStack(alignment: .leading, spacing: DroppyUI.Space.xs) {
                CapsText(L10n.s("Later today"), tint: DroppyUI.textTertiary, size: 9.5)
                    .padding(.bottom, 2)
                if left.isEmpty {
                    // Fill the fixed-height area with a quiet empty state. Before
                    // this, one small line sat at the top and left the rest of Home
                    // reading as an accidental black void.
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DroppyUI.mint.opacity(0.85))
                            .accessibilityHidden(true)
                        Text(L10n.s("Nothing else on today"))
                            .font(DroppyUI.font(11, .medium))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.055), lineWidth: 1)
                    }
                } else {
                    ForEach(left.prefix(3)) { entry in
                        HStack(spacing: DroppyUI.Space.s + 2) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color(hex: entry.colorHex ?? "#3B82F6"))
                                .frame(width: 3, height: 15)
                            Text(entry.title)
                                .font(DroppyUI.font(11, .medium))
                                .foregroundStyle(DroppyUI.text.opacity(entry.start <= now ? 1 : 0.85))
                                .lineLimit(1)
                            if entry.start <= now {
                                CapsText(L10n.s("Now"), tint: DroppyUI.rest, size: 9.5)
                            }
                            Spacer(minLength: DroppyUI.Space.s)
                            Text(L10n.f("%@ \u{2013} %@", islandShortTime(entry.start), islandShortTime(entry.end)))
                                .font(DroppyUI.number(11, .medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                        .frame(height: 20)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 2)
        }
    }

    /// Timed entries still to finish today, soonest first, without tutor
    /// time or homework deadlines (they have their own tile).
    static func remaining(_ entries: [CalendarEntry], now: Date) -> [CalendarEntry] {
        entries
            .filter { $0.category != "sch-tutor-time" && !$0.isHomeworkDeadline && !$0.isAllDay && $0.end > now }
            .sorted { $0.start < $1.start }
    }
}
