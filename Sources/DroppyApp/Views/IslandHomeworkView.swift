import SwiftUI

/// The Homework page: Canvas deadlines and quick-added local tasks, sorted by
/// due date into Overdue / Today / Tomorrow / This week / Later. Each row has
/// its subject's colour bar and ticks off in place; done work folds away.
struct IslandHomeworkView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    @ObservedObject var island: IslandState
    @ObservedObject private var revision: RevisionService

    @State var draft = ""
    @State var showDone = false
    @State private var showTonight = false
    @State var hovered: String?
    /// The one row showing its Canvas brief, if any.
    @State var expandedBrief: String?
    @FocusState var composing: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let fixedNow: Date?

    init(store: DroppyStore, calendar: CalendarService, island: IslandState, revision: RevisionService? = nil,
         initialTonightFilter: Bool = false, initialDoneExpanded: Bool = false, fixedNow: Date? = nil) {
        _store = ObservedObject(initialValue: store)
        _calendar = ObservedObject(initialValue: calendar)
        _island = ObservedObject(initialValue: island)
        _revision = ObservedObject(initialValue: revision ?? RevisionService.shared)
        _showTonight = State(initialValue: initialTonightFilter)
        _showDone = State(initialValue: initialDoneExpanded)
        self.fixedNow = fixedNow
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = fixedNow ?? context.date
            let all = store.allHomework(calendar.homework)
            let pending = all.filter { !store.isDone($0) }
            let done = all.filter { store.isDone($0) }
            let overdue = HomeworkBoard.overdueCount(pending, now: now)
            let week = HomeworkBoard.dueThisWeek(pending, now: now)
            let tonight = HomeworkBoard.tonight(pending, now: now)

            IslandPageTemplate(
                icon: "checklist",
                iconTint: DroppyUI.amber,
                title: L10n.s("Homework"),
                subtitle: HomeworkBoard.headerSubtitle(pending: pending.count, overdue: overdue, done: done.count),
                trailingHeader: {
                    HStack(spacing: 6) {
                        if overdue > 0 { TagPill(text: L10n.f("%lld overdue", overdue), tint: DroppyUI.danger) }
                        TagPill(text: L10n.f("%lld this week", week), tint: DroppyUI.amber)
                        // Hidden when there is nothing for tonight, so the
                        // header stays uncluttered; kept while the filter is on
                        // so it can always be tapped off again.
                        if !tonight.isEmpty || showTonight { tonightChip(count: tonight.count) }
                    }
                },
                card: {
                    let loadState = ScheduleLoadState(accessDenied: calendar.accessDenied,
                                                      isLoading: calendar.isLoading,
                                                      hasLoadedRange: calendar.loadedRange != nil)
                    if loadState == .ready {
                        VStack(spacing: 8) {
                            composer
                            list(
                                pending: HomeworkBoard.visiblePending(pending, tonightOnly: showTonight, now: now),
                                done: done, now: now, totalPendingCount: pending.count, tonightOnly: showTonight
                            )
                        }
                    } else {
                        homeworkStateCard(loadState)
                    }
                }
            )
        }
        .task { await revision.refresh() }
    }

    @ViewBuilder
    private func homeworkStateCard(_ state: ScheduleLoadState) -> some View {
        switch state {
        case .loading:
            QuietLoadingState(title: L10n.s("Loading homework…"))
        case .permissionDenied:
            EmptyState(
                icon: "calendar.badge.exclamationmark",
                title: L10n.s("Calendar access is off"),
                subtitle: L10n.s("Homework and deadlines can't be read until Calendar access is on."),
                actionTitle: L10n.s("Open Permissions"),
                action: {
                    NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.permissions)
                },
                secondaryActionTitle: L10n.s("Retry"),
                secondaryAction: {
                    Task { await calendar.refresh() }
                }
            )
        case .ready:
            EmptyView()
        }
    }

    /// A compact toggle beside the existing counts — no new section, no height
    /// change. Tapping narrows the list to the tonight set; tapping again
    /// restores every group. It stays visible while on even at zero, so a last
    /// ticked-off item never leaves a filter you cannot switch off.
    func setTonightFilter(_ on: Bool) {
        withAnimation(ListMotion.animation(.easeOut(duration: 0.16), reduceMotion: reduceMotion)) { showTonight = on }
        island.lastInteraction = Date()
    }

    private func tonightChip(count: Int) -> some View {
        Button {
            setTonightFilter(!showTonight)
        } label: {
            HStack(spacing: 4) {
                if showTonight {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(DroppyUI.captionFont(.bold))
                        .accessibilityHidden(true)
                }
                Text(L10n.f("Tonight %lld", count))
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(showTonight ? Color.black : DroppyUI.amber)
            .padding(.horizontal, DroppyUI.Space.sm)
            .padding(.vertical, DroppyUI.Space.xs)
            .background(DroppyUI.amber.opacity(showTonight ? 0.9 : 0.14), in: Capsule())
            .overlay {
                Capsule().strokeBorder(DroppyUI.amber.opacity(showTonight ? 0 : 0.2), lineWidth: 1)
            }
            .clipShape(Capsule())
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.f("Tonight, %lld items", count))
        .accessibilityValue(showTonight ? L10n.s("Filter on, showing only tonight") : L10n.s("Filter off, showing all homework"))
        .help(showTonight ? L10n.s("Show all homework") : L10n.s("Show only work due tonight"))
    }
}

