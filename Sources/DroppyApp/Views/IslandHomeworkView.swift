import SwiftUI

/// The Homework page: Canvas deadlines and quick-added local tasks, sorted by
/// due date into Overdue / Today / Tomorrow / This week / Later. Each row has
/// its subject's colour bar and ticks off in place; done work folds away.
struct IslandHomeworkView: View {
    static func composerStacks(scale: CGFloat = DroppyUI.typeScale) -> Bool { scale >= 1.25 }

    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    let island: IslandState
    @ObservedObject private var revision: RevisionService

    @State private var draft = ""
    @State var showDone = false
    @State private var showTonight = false
    @State var hovered: String?
    /// The one row showing its Canvas brief, if any.
    @State var expandedBrief: String?
    @FocusState private var composing: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.snapshotNow) private var snapshotNow
    private let fixedNow: Date?

    init(store: DroppyStore, calendar: CalendarService, island: IslandState, revision: RevisionService? = nil,
         initialTonightFilter: Bool = false, initialDoneExpanded: Bool = false, fixedNow: Date? = nil) {
        _store = ObservedObject(initialValue: store)
        _calendar = ObservedObject(initialValue: calendar)
        self.island = island
        _revision = ObservedObject(initialValue: revision ?? RevisionService.shared)
        _showTonight = State(initialValue: initialTonightFilter)
        _showDone = State(initialValue: initialDoneExpanded)
        self.fixedNow = fixedNow
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = fixedNow ?? snapshotNow ?? context.date
            let all = store.allHomework(from: calendar)
            let snapshot = HomeworkBoard.snapshot(all, isDone: store.isDone, tonightOnly: showTonight, now: now)

            IslandPageTemplate(
                icon: "checklist",
                iconTint: DroppyUI.amber,
                title: L10n.s("Homework"),
                subtitle: HomeworkBoard.headerSubtitle(pending: snapshot.pendingCount, overdue: snapshot.overdueCount, done: snapshot.done.count),
                trailingHeader: {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            if snapshot.overdueCount > 0 {
                                Text(L10n.f("%lld overdue", snapshot.overdueCount))
                                    .foregroundStyle(DroppyUI.test)
                                Text("\u{00B7}")
                                    .foregroundStyle(DroppyUI.textTertiary)
                            }
                            Text(L10n.f("%lld this week", snapshot.dueThisWeekCount))
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                        .font(DroppyUI.bodyFont(.medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        // Hidden when there is nothing for tonight, so the
                        // header stays uncluttered; kept while the filter is on
                        // so it can always be tapped off again.
                        if snapshot.tonightCount > 0 || showTonight { tonightChip(count: snapshot.tonightCount) }
                    }
                },
                card: {
                    let loadState = ScheduleLoadState(accessDenied: calendar.accessDenied,
                                                      isLoading: calendar.isLoading,
                                                      hasLoadedRange: calendar.loadedRange != nil)
                    if loadState == .ready {
                        VStack(spacing: 8) {
                            composer
                            list(snapshot: snapshot, now: now, tonightOnly: showTonight)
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
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { showTonight = on }
        island.lastInteraction = Date()
    }

    private func tonightChip(count: Int) -> some View {
        Button {
            setTonightFilter(!showTonight)
        } label: {
            HStack(spacing: 4) {
                if showTonight {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 7.5, weight: .bold))
                        .accessibilityHidden(true)
                }
                Text(L10n.f("Tonight %lld", count))
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(showTonight ? Color.black : DroppyUI.amber)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(DroppyUI.amber.opacity(showTonight ? 0.9 : 0.14), in: Capsule())
            .overlay {
                Capsule().strokeBorder(DroppyUI.amber.opacity(showTonight ? 0 : 0.22), lineWidth: 0.5)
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

    // MARK: Quick add

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var composer: some View {
        let trimmed = trimmedDraft
        let now = trimmed.isEmpty ? .distantPast : Date()
        let preview = trimmed.isEmpty ? nil : HomeworkBoard.parseQuickAdd(trimmed, now: now)
        let canAdd = preview != nil

        return Group {
            if Self.composerStacks() {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .accessibilityHidden(true)
                        TextField(L10n.s("Add a task \u{2014} \u{201C}Essay plan fri #Geography\u{201D}"), text: $draft)
                            .accessibilityLabel(L10n.s("Add a task"))
                            .textFieldStyle(.plain)
                            .font(DroppyUI.emphasisFont())
                            .frame(height: DroppyUI.scaled(15))
                            .focused($composing)
                            .onSubmit(add)
                    }
                    HStack(spacing: 6) {
                        if let preview {
                            let due = islandDueLabel(preview.due, now: now)
                            Text(due)
                                .font(DroppyUI.bodyFont())
                                .monospacedDigit()
                                .foregroundStyle(DroppyUI.textSecondary)
                                .lineLimit(1)
                                .fixedSize()
                                .accessibilityLabel(L10n.f("Due %@", due))
                                .help(L10n.f("Due %@", due))
                        }
                        Spacer(minLength: 0)
                        Button(action: add) {
                            Text(L10n.s("Add"))
                                .font(DroppyUI.captionFont(.semibold))
                                .foregroundStyle(canAdd ? DroppyUI.Palette.usageInk : DroppyUI.textTertiary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(canAdd ? DroppyUI.amber : Color.white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .disabled(!canAdd)
                    }
                }
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .accessibilityHidden(true)
                    TextField(L10n.s("Add a task \u{2014} \u{201C}Essay plan fri #Geography\u{201D}"), text: $draft)
                        .accessibilityLabel(L10n.s("Add a task"))
                        .textFieldStyle(.plain)
                        .font(DroppyUI.emphasisFont())
                        .frame(height: DroppyUI.scaled(15))
                        .focused($composing)
                        .onSubmit(add)
                    if let preview {
                        let due = islandDueLabel(preview.due, now: now)
                        Text(due)
                            .font(DroppyUI.bodyFont())
                            .monospacedDigit()
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel(L10n.f("Due %@", due))
                            .help(L10n.f("Due %@", due))
                    }
                    Button(action: add) {
                        Text(L10n.s("Add"))
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(canAdd ? DroppyUI.Palette.usageInk : DroppyUI.textTertiary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(canAdd ? DroppyUI.amber : Color.white.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(!canAdd)
                }
                .frame(height: 30)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 30)
        .background {
            if Self.composerStacks() {
                Color.clear.notchSurface(tint: composing ? DroppyUI.amber : nil, highlighted: composing, corner: 14)
            } else {
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(composing ? 0.36 : 0.26))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                composing ? LiquidGlassRim.pill(tint: DroppyUI.amber) : LiquidGlassRim.card(),
                                lineWidth: 0.6
                            )
                    }
            }
        }
        .onChange(of: draft) { _, _ in island.lastInteraction = Date() }
        // Typing a task with the pointer off the panel used to let the island
        // collapse and take the half-typed task with it; every other field
        // in the island holds it open the same way.
        .onChange(of: composing) { _, focused in island.isEditingText = focused }
        .onDisappear { island.isEditingText = false }
    }

    private func add() {
        guard !trimmedDraft.isEmpty else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
            if store.addLocalTask(from: trimmedDraft) != nil { draft = "" }
        }
        island.lastInteraction = Date()
    }
}
