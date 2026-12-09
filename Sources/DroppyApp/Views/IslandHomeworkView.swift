import SwiftUI

/// The Homework page: Canvas deadlines and quick-added local tasks, sorted by
/// due date into Overdue / Today / Tomorrow / This week / Later. Each row has
/// its subject's colour bar and ticks off in place; done work folds away.
struct IslandHomeworkView: View {
    @ObservedObject var store: DroppyStore
    @ObservedObject var calendar: CalendarService
    @ObservedObject var island: IslandState
    @ObservedObject private var revision: RevisionService

    @State private var draft = ""
    @State private var showDone = false
    @State private var showTonight = false
    @State private var hovered: String?
    /// The one row showing its Canvas brief, if any.
    @State private var expandedBrief: String?
    @FocusState private var composing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let fixedNow: Date?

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
    private func setTonightFilter(_ on: Bool) {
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

    // MARK: Quick add

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var composer: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(DroppyUI.bodyFont(.bold))
                .foregroundStyle(DroppyUI.textTertiary)
                .accessibilityHidden(true)
            TextField(L10n.s("Add a task \u{2014} \u{201C}Essay plan fri #Geography\u{201D}"), text: $draft)
                .accessibilityLabel(L10n.s("Add homework task"))
                .textFieldStyle(.plain)
                .font(DroppyUI.emphasisFont())
                .focused($composing)
                .onSubmit(add)
            if let preview = HomeworkBoard.parseQuickAdd(trimmedDraft, now: Date()) {
                Text(islandDueLabel(preview.due))
                    .font(DroppyUI.bodyFont())
                    .monospacedDigit()
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Button(action: add) {
                Text(L10n.s("Add"))
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .padding(.vertical, DroppyUI.Space.xs)
                    .background(DroppyUI.amber.opacity(trimmedDraft.isEmpty ? 0.25 : 0.85), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .disabled(trimmedDraft.isEmpty)
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 28)
        .background(Color.white.opacity(composing ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onChange(of: draft) { _, _ in island.lastInteraction = Date() }
        // Typing a task with the pointer off the panel used to let the island
        // collapse and take the half-typed task with it; every other field
        // in the island holds it open the same way.
        .onChange(of: composing) { _, focused in island.isEditingText = focused }
        .onDisappear { island.isEditingText = false }
    }

    private func add() {
        guard !trimmedDraft.isEmpty else { return }
        withAnimation(ListMotion.animation(.spring(response: 0.26, dampingFraction: 0.82), reduceMotion: reduceMotion)) {
            if store.addLocalTask(from: trimmedDraft) != nil { draft = "" }
        }
        island.lastInteraction = Date()
    }

    // MARK: List

    @ViewBuilder
    private func list(pending: [CalendarEntry], done: [CalendarEntry], now: Date, totalPendingCount: Int, tonightOnly: Bool) -> some View {
        let emptyState = HomeworkBoard.emptyState(
            visiblePendingCount: pending.count,
            totalPendingCount: totalPendingCount,
            doneCount: done.count,
            tonightOnly: tonightOnly
        )
        if emptyState == .noWork {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(DroppyUI.font(24))
                    .foregroundStyle(DroppyUI.mint)
                Text(L10n.s("All caught up"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white)
                Text(L10n.s("Nothing due in the next 10 days. Add a task above."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if pending.isEmpty {
                        if emptyState == .filterEmpty {
                            HStack(spacing: 8) {
                                // With Tonight on, the rest of the week is still to do.
                                Text(L10n.s("Nothing left for tonight."))
                                    .font(DroppyUI.bodyFont(.medium))
                                    .foregroundStyle(DroppyUI.mint)
                                Button {
                                    setTonightFilter(false)
                                } label: {
                                    Text(L10n.s("Show all homework"))
                                        .font(DroppyUI.bodyFont(.semibold))
                                        .foregroundStyle(DroppyUI.amber)
                                        .padding(.horizontal, DroppyUI.Space.sm)
                                        .padding(.vertical, DroppyUI.Space.xs)
                                        .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                                        .overlay {
                                            Capsule().strokeBorder(DroppyUI.amber.opacity(0.28), lineWidth: 1)
                                        }
                                        .clipShape(Capsule())
                                        .frame(minHeight: 28)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(DroppyPressStyle())
                                .help(L10n.s("Show all homework"))
                            }
                            .padding(.vertical, DroppyUI.Space.s)
                        } else if emptyState == .allComplete {
                            Text(L10n.s("Everything is done \u{2014} nice."))
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(DroppyUI.mint)
                                .padding(.vertical, DroppyUI.Space.s)
                        }
                    }
                    ForEach(HomeworkBoard.groups(pending, now: now), id: \.bucket) { group in
                        sectionHeader(L10n.s(group.bucket.title), count: group.items.count,
                                      tint: group.bucket == .overdue ? DroppyUI.danger : DroppyUI.textSecondary)
                            .transition(ListMotion.fade)
                        ForEach(group.items) {
                            row($0, now: now)
                                .transition(ListMotion.row)
                        }
                    }
                    if !done.isEmpty {
                        Button {
                            withAnimation(ListMotion.animation(.easeOut(duration: 0.16), reduceMotion: reduceMotion)) { showDone.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showDone ? "chevron.down" : "chevron.right")
                                    .font(DroppyUI.captionFont(.bold))
                                sectionLabel(L10n.s("Done"), count: done.count, tint: DroppyUI.textTertiary)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(DroppyUI.textTertiary)
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(L10n.f("Done, %lld items", done.count))
                        .accessibilityValue(showDone ? L10n.s("Expanded") : L10n.s("Collapsed"))
                        .padding(.top, DroppyUI.Space.xs)
                        if showDone {
                            ForEach(done.sorted { $0.start > $1.start }) {
                                row($0, now: now)
                                    .transition(ListMotion.row)
                            }
                        }
                    }
                }
                .padding(.bottom, DroppyUI.Space.ml)
                // Homework that arrives from a refresh, a tick or a deleted
                // task slides in or out instead of popping; the key is the
                // list's identity, so typing in the composer never triggers it.
                .listMotion(value: HomeworkListKey(
                    pending: pending.map(\.id), done: showDone ? done.map(\.id) : [], doneCount: done.count, showDone: showDone
                ))
            }
            .frame(maxHeight: .infinity)
            .bottomScrollFade()
        }
    }

    private func sectionHeader(_ title: String, count: Int, tint: Color) -> some View {
        sectionLabel(title, count: count, tint: tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, DroppyUI.Space.s)
            .padding(.bottom, 1)
    }

    private func sectionLabel(_ title: String, count: Int, tint: Color) -> some View {
        HStack(spacing: 5) {
            Text(title).font(DroppyUI.bodyFont(.semibold)).foregroundStyle(tint)
            Text("\(count)").font(DroppyUI.bodyFont()).monospacedDigit().foregroundStyle(DroppyUI.textTertiary)
                .contentTransition(.numericText())
        }
    }

    /// What the list animates on: which rows there are and in what order.
    private struct HomeworkListKey: Equatable {
        let pending: [String]
        let done: [String]
        let doneCount: Int
        let showDone: Bool
    }

    private func toggleBrief(_ item: CalendarEntry) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
            expandedBrief = expandedBrief == item.id ? nil : item.id
        }
        island.lastInteraction = Date()
    }

    /// What the assignment asks for, as Canvas wrote it, and a way to it.
    private func brief(_ item: CalendarEntry, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let notes = item.notes {
                Text(notes)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.white.opacity(0.82))
                    .lineSpacing(2)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let link = item.link {
                Button {
                    NSWorkspace.shared.open(link)
                    island.lastInteraction = Date()
                } label: {
                    HStack(spacing: 4) {
                        Text(L10n.s("Open in Canvas"))
                        Image(systemName: "arrow.up.right")
                            .font(DroppyUI.captionFont(.bold))
                    }
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .padding(.vertical, DroppyUI.Space.xs)
                    .background(tint.opacity(0.14), in: Capsule())
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
            }
        }
        .padding(.leading, 49)
        .padding(.trailing, DroppyUI.Space.xs)
        .padding(.top, DroppyUI.Space.xs)
        .padding(.bottom, DroppyUI.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A test says what to revise when StudyEnhanced knows the subject.
    private func detail(for item: CalendarEntry, subject: String) -> String {
        guard item.isAssessment,
              let revising = RevisionSubject.matching(item.homeworkParts.subject ?? item.title)
        else { return subject }
        return L10n.f("%@ \u{00B7} revise %@", subject, revising.name)
    }

    private func row(_ item: CalendarEntry, now: Date) -> some View {
        let isDone = store.isDone(item)
        let subject = item.homeworkParts.subject ?? (HomeworkBoard.isLocal(item) ? L10n.s("My task") : L10n.s("General"))
        let color = Color(hex: HomeworkBoard.colorHex(forSubject: subject))
        let isLocal = HomeworkBoard.isLocal(item)
        let urgency = HomeworkBoard.rowUrgency(isDone: isDone, due: item.start, now: now)
        // Overdue keeps its red treatment; work due in the next 24 hours gets
        // amber on the time so "due soon" shows on the row, not just the pill.
        let isOverdue = urgency == .overdue
        let dueSoon = urgency == .dueSoon

        let hasBrief = item.notes != nil || item.link != nil
        let showsBrief = hasBrief && expandedBrief == item.id

        return VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color.opacity(isDone ? 0.35 : 1))
                .frame(width: 3, height: 26)
                .shadow(color: color.opacity(isDone ? 0 : 0.4), radius: 4)

            Button {
                withAnimation(ListMotion.animation(.spring(response: 0.26, dampingFraction: 0.82), reduceMotion: reduceMotion)) { store.toggleHomeworkDone(item) }
                island.lastInteraction = Date()
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(DroppyUI.titleFont())
                    .foregroundStyle(isDone ? DroppyUI.mint : .white.opacity(0.4))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.doneToggle(isDone: isDone, subject: item.homeworkDisplayTitle))
            .accessibilityValue(isDone ? L10n.s("Done") : L10n.s("To do"))
            .help(isDone ? L10n.s("Mark as not done") : L10n.s("Mark done"))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.homeworkDisplayTitle)
                    .font(DroppyUI.emphasisFont(.medium))
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? .white.opacity(0.4) : .white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    if item.isAssessment {
                        Text(L10n.s("TEST"))
                            .font(DroppyUI.captionFont(.bold))
                            .tracking(0.5)
                            .foregroundStyle(DroppyUI.danger)
                    }
                    Text(detail(for: item, subject: subject))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                    if hasBrief {
                        Image(systemName: showsBrief ? "chevron.up" : "text.alignleft")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if hasBrief { toggleBrief(item) } }
            .accessibilityAddTraits(hasBrief ? .isButton : [])
            .accessibilityHint(hasBrief ? (showsBrief ? L10n.s("Hide the assignment brief") : L10n.s("Show the assignment brief")) : "")

            if isLocal && hovered == item.id {
                Button {
                    withAnimation(ListMotion.animation(.easeOut(duration: 0.16), reduceMotion: reduceMotion)) { store.removeLocalTask(item) }
                } label: {
                    Image(systemName: "trash")
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Delete task: %@", item.homeworkDisplayTitle))
                .help(L10n.s("Delete task"))
            }

            Text(islandDueLabel(item.start, now: now))
                .font(DroppyUI.bodyFont((isOverdue || dueSoon) ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isOverdue ? DroppyUI.danger : (dueSoon ? DroppyUI.amber : DroppyUI.textSecondary))
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
        }
            if showsBrief {
                brief(item, tint: color)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, DroppyUI.Space.xxs)
        .padding(.horizontal, DroppyUI.Space.sm)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            (isOverdue ? DroppyUI.danger : color).opacity(isOverdue ? 0.15 : (hovered == item.id ? 0.12 : 0.06)),
                            Color.white.opacity(hovered == item.id ? 0.03 : 0.012),
                        ],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((isOverdue ? DroppyUI.danger : color).opacity(isOverdue ? 0.24 : 0.1), lineWidth: 1)
        }
        .animation(ListMotion.animation(ListMotion.quick, reduceMotion: reduceMotion), value: hovered == item.id)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .contextMenu {
            Button(isDone ? L10n.s("Mark as not done") : L10n.s("Mark done")) { store.toggleHomeworkDone(item) }
            if let link = item.link { Button(L10n.s("Open in Canvas")) { NSWorkspace.shared.open(link) } }
            if isLocal { Button(L10n.s("Delete task"), role: .destructive) { store.removeLocalTask(item) } }
        }
    }
}
