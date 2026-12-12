import SwiftUI

/// The Homework page: Canvas deadlines and quick-added local tasks, sorted by
/// due date into Overdue / Today / Tomorrow / This week / Later. Each row has
/// its subject's colour bar and ticks off in place; done work folds away.
struct IslandHomeworkView: View {
    static func composerStacks(scale: CGFloat = DroppyUI.typeScale) -> Bool { scale >= 1.25 }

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
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            if overdue > 0 {
                                Text(L10n.f("%lld overdue", overdue))
                                    .foregroundStyle(DroppyUI.test)
                                Text("\u{00B7}")
                                    .foregroundStyle(DroppyUI.textTertiary)
                            }
                            Text(L10n.f("%lld this week", week))
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                        .font(DroppyUI.bodyFont(.medium))
                        .monospacedDigit()
                        .lineLimit(1)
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
        let now = Date()
        let preview = HomeworkBoard.parseQuickAdd(trimmedDraft, now: now)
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
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .notchSurface(tint: composing ? DroppyUI.amber : nil, highlighted: composing, corner: 10)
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
                    .font(.system(size: 24))
                    .foregroundStyle(DroppyUI.mint)
                    .accessibilityHidden(true)
                Text(L10n.s("All caught up"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(.white)
                Text(L10n.s("Nothing due in the next 10 days. Add a task above."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                // Lazy: a term's worth of assignments must not build every row
                // in a plain VStack on the first layout.
                LazyVStack(alignment: .leading, spacing: 0) {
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
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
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
                            .padding(.vertical, 6)
                        } else if emptyState == .allComplete {
                            Text(L10n.s("Everything is done \u{2014} nice."))
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(DroppyUI.mint)
                                .padding(.vertical, 6)
                        }
                    }
                    ForEach(HomeworkBoard.groups(pending, now: now), id: \.bucket) { group in
                        sectionHeader(L10n.s(group.bucket.title), count: group.items.count,
                                      tint: group.bucket == .overdue ? DroppyUI.test : DroppyUI.textSecondary)
                            .transition(ListMotion.fade)
                        ForEach(group.items) {
                            row($0, now: now)
                                .transition(ListMotion.row)
                        }
                    }
                    if !done.isEmpty {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { showDone.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showDone ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .contentTransition(.symbolEffect(.replace))
                                    .accessibilityHidden(true)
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
                        .padding(.top, 4)
                        if showDone {
                            ForEach(done.sorted { $0.start > $1.start }) {
                                row($0, now: now)
                                    .transition(ListMotion.row)
                            }
                        }
                    }
                }
                .padding(.bottom, 12)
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
            .padding(.top, 6)
            .padding(.bottom, 1)
            .accessibilityAddTraits(.isHeader)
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
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.14), in: Capsule())
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
            }
        }
        .padding(.leading, 49)
        .padding(.trailing, 4)
        .padding(.top, 4)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A test says what to revise when StudyEnhanced knows the subject.
    private func detail(for item: CalendarEntry, subject: String) -> String {
        guard item.isAssessment,
              let revising = RevisionSubject.matching(item.homeworkParts.subject ?? item.title)
        else { return subject }
        return L10n.f("%@ \u{00B7} revise %@", subject, revising.name)
    }

    /// The assignment title and metadata shared by plain rows and rows whose
    /// brief is a real keyboard-focusable button. Keeping one layout prevents
    /// the accessible state from shifting or truncating text differently.
    private func titleAndDetail(item: CalendarEntry, subject: String, isDone: Bool, showsBrief: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.homeworkDisplayTitle)
                .font(DroppyUI.emphasisFont(.semibold))
                .strikethrough(isDone)
                .foregroundStyle(isDone ? .white.opacity(0.4) : .white)
                .lineLimit(2)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .help(item.homeworkDisplayTitle)
            HStack(spacing: 5) {
                if item.isAssessment {
                    Text(L10n.s("TEST"))
                        .font(DroppyUI.captionFont(.bold))
                        .tracking(0.5)
                        .foregroundStyle(DroppyUI.test)
                        .fixedSize()
                }
                Text(detail(for: item, subject: subject))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
                    .help(detail(for: item, subject: subject))
                if item.notes != nil || item.link != nil {
                    Image(systemName: showsBrief ? "chevron.up" : "text.alignleft")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                    store.toggleHomeworkDone(item)
                }
                island.lastInteraction = Date()
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isDone ? DroppyUI.mint : .white.opacity(0.4))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.doneToggle(isDone: isDone, subject: item.homeworkDisplayTitle))
            .accessibilityValue(isDone ? L10n.s("Done") : L10n.s("To do"))
            .help(isDone ? L10n.s("Mark as not done") : L10n.s("Mark done"))

            Group {
                if hasBrief {
                    Button { toggleBrief(item) } label: {
                        titleAndDetail(item: item, subject: subject, isDone: isDone, showsBrief: showsBrief)
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityHint(showsBrief ? L10n.s("Hide the assignment brief") : L10n.s("Show the assignment brief"))
                } else {
                    titleAndDetail(item: item, subject: subject, isDone: isDone, showsBrief: showsBrief)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())

            if isLocal {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { store.removeLocalTask(item) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Delete task: %@", item.homeworkDisplayTitle))
                .help(L10n.s("Delete task"))
                // The slot is always reserved, so revealing the bin never
                // shifts the title or the due label beside it.
                .opacity(hovered == item.id ? 1 : 0)
                .allowsHitTesting(hovered == item.id)
                .accessibilityHidden(hovered != item.id)
                .frame(width: 28)
            }

            Text(islandDueLabel(item.start, now: now))
                .font(DroppyUI.bodyFont((isOverdue || dueSoon) ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isOverdue ? DroppyUI.test : (dueSoon ? DroppyUI.amber : DroppyUI.textSecondary))
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
        }
            if showsBrief {
                brief(item, tint: color)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .notchSurface(tint: isOverdue ? DroppyUI.test : nil, highlighted: isOverdue, corner: 10)
        .modifier(HoverSheen(radius: 10, amount: 0.04))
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

