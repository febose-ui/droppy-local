import SwiftUI

// MARK: - List and rows
//
// The grouped homework list: Overdue / Today / Tomorrow / This week / Later
// sections, the collapsible done group and each row with its subject colour
// bar, brief expansion and tick.

extension IslandHomeworkView {
    // MARK: List

    @ViewBuilder
    func list(pending: [CalendarEntry], done: [CalendarEntry], now: Date, totalPendingCount: Int, tonightOnly: Bool) -> some View {
        let emptyState = HomeworkBoard.emptyState(
            visiblePendingCount: pending.count,
            totalPendingCount: totalPendingCount,
            doneCount: done.count,
            tonightOnly: tonightOnly
        )
        if emptyState == .noWork {
            EmptyState(
                icon: "checkmark.circle.fill",
                title: L10n.s("All caught up"),
                subtitle: L10n.s("Nothing due in the next 10 days. Add a task above."),
                iconTint: DroppyUI.mint
            )
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                // Lazy: a term's worth of assignments used to build every row
                // in a plain VStack on the first layout (~0.9s for 300).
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

    func sectionHeader(_ title: String, count: Int, tint: Color) -> some View {
        sectionLabel(title, count: count, tint: tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, DroppyUI.Space.s)
            .padding(.bottom, 1)
    }

    func sectionLabel(_ title: String, count: Int, tint: Color) -> some View {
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

    func toggleBrief(_ item: CalendarEntry) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
            expandedBrief = expandedBrief == item.id ? nil : item.id
        }
        island.lastInteraction = Date()
    }

    /// What the assignment asks for, as Canvas wrote it, and a way to it.
    func brief(_ item: CalendarEntry, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let notes = item.notes {
                Text(notes)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.whiteForeground(0.82))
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
    func detail(for item: CalendarEntry, subject: String) -> String {
        guard item.isAssessment,
              let revising = RevisionSubject.matching(item.homeworkParts.subject ?? item.title)
        else { return subject }
        return L10n.f("%@ \u{00B7} revise %@", subject, revising.name)
    }

    func row(_ item: CalendarEntry, now: Date) -> some View {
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

        return HomeworkRowChrome(
            isOverdue: isOverdue,
            color: color,
            isLocal: isLocal,
            reduceMotion: reduceMotion
        ) { isHovered in
            VStack(alignment: .leading, spacing: 0) {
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
                            .foregroundStyle(isDone ? DroppyUI.mint : DroppyUI.whiteForeground(0.4))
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
                            .foregroundStyle(isDone ? DroppyUI.whiteForeground(0.4) : .white)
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

                    if isLocal && isHovered {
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
        }
        .contextMenu {
            Button(isDone ? L10n.s("Mark as not done") : L10n.s("Mark done")) { store.toggleHomeworkDone(item) }
            if let link = item.link { Button(L10n.s("Open in Canvas")) { NSWorkspace.shared.open(link) } }
            if isLocal { Button(L10n.s("Delete task"), role: .destructive) { store.removeLocalTask(item) } }
        }
    }
}

/// Isolates hover state to one homework row so moving the pointer never
/// re-evaluates `IslandHomeworkView` or rebuilds sibling rows.
private struct HomeworkRowChrome<Content: View>: View {
    let isOverdue: Bool
    let color: Color
    let isLocal: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: (Bool) -> Content
    @State private var isHovered = false

    var body: some View {
        content(isHovered)
            .padding(.vertical, DroppyUI.Space.xxs)
            .padding(.horizontal, DroppyUI.Space.sm)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                (isOverdue ? DroppyUI.danger : color).opacity(isOverdue ? 0.15 : (isHovered ? 0.12 : 0.06)),
                                Color.white.opacity(isHovered ? 0.03 : 0.012),
                            ],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder((isOverdue ? DroppyUI.danger : color).opacity(isOverdue ? 0.24 : 0.1), lineWidth: 1)
            }
            .animation(ListMotion.animation(ListMotion.quick, reduceMotion: reduceMotion), value: isHovered)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
