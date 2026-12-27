import SwiftUI

extension IslandHomeworkView {
    // MARK: List

    @ViewBuilder
    func list(snapshot: HomeworkBoard.BoardSnapshot, now: Date, tonightOnly: Bool) -> some View {
        let emptyState = HomeworkBoard.emptyState(
            visiblePendingCount: snapshot.visiblePendingCount,
            totalPendingCount: snapshot.pendingCount,
            doneCount: snapshot.done.count,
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
                // Single flat LazyVStack child list (headers + entries) so
                // SwiftUI materializes only visible rows rather than an entire
                // bucket of hundreds of assignments on first layout.
                LazyVStack(alignment: .leading, spacing: 0) {
                    if snapshot.visiblePendingCount == 0 {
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
                    let flatRows = snapshot.flatRows
                    ForEach(Array(flatRows.enumerated()), id: \.element.id) { index, item in
                        switch item {
                        case .header(let bucket, let count):
                            sectionHeader(L10n.s(bucket.title), count: count,
                                          tint: bucket == .overdue ? DroppyUI.test : DroppyUI.textSecondary,
                                          isFirst: index == 0)
                                .transition(ListMotion.fade)
                        case .entry(let entry):
                            let showDivider: Bool = {
                                guard index > 0, case .entry(let prev) = flatRows[index - 1] else { return false }
                                let prevOverdue = HomeworkBoard.rowUrgency(isDone: store.isDone(prev), due: prev.start, now: now) == .overdue
                                let currOverdue = HomeworkBoard.rowUrgency(isDone: store.isDone(entry), due: entry.start, now: now) == .overdue
                                return !prevOverdue && !currOverdue
                            }()
                            VStack(spacing: 0) {
                                if showDivider {
                                    NotchHairline()
                                        .padding(.leading, 38)
                                        .padding(.trailing, 8)
                                }
                                row(entry, now: now)
                            }
                            .transition(ListMotion.row)
                        }
                    }
                    if !snapshot.done.isEmpty {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { showDone.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showDone ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                                    .accessibilityHidden(true)
                                sectionLabel(L10n.s("Done"), count: snapshot.done.count, tint: DroppyUI.textTertiary)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(DroppyUI.textTertiary)
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(L10n.f("Done, %lld items", snapshot.done.count))
                        .accessibilityValue(showDone ? L10n.s("Expanded") : L10n.s("Collapsed"))
                        .padding(.top, 4)
                        if showDone {
                            let sortedDone = snapshot.done.sorted { $0.start > $1.start }
                            ForEach(Array(sortedDone.enumerated()), id: \.element.id) { index, doneItem in
                                VStack(spacing: 0) {
                                    if index > 0 {
                                        NotchHairline()
                                            .padding(.leading, 38)
                                            .padding(.trailing, 8)
                                    }
                                    row(doneItem, now: now)
                                }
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
                    pending: snapshot.visiblePendingIDs, done: showDone ? snapshot.done.map(\.id) : [], doneCount: snapshot.done.count, showDone: showDone
                ))
            }
            .frame(maxHeight: .infinity)
            .bottomScrollFade()
        }
    }

    private func sectionHeader(_ title: String, count: Int, tint: Color, isFirst: Bool = false) -> some View {
        sectionLabel(title, count: count, tint: tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, isFirst ? 2 : 10)
            .padding(.bottom, 3)
            .padding(.horizontal, 4)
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
                            .accessibilityHidden(true)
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
        .padding(.leading, 38)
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
        let color = Color(hex: HomeworkBoard.colorHex(forSubject: subject))
        return VStack(alignment: .leading, spacing: 2) {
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
                Circle()
                    .fill(color.opacity(isDone ? 0.35 : 0.92))
                    .frame(width: 5.5, height: 5.5)
                    .accessibilityHidden(true)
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
        HStack(spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                    store.toggleHomeworkDone(item)
                }
                island.lastInteraction = Date()
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isDone ? DroppyUI.mint : .white.opacity(0.36))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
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
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, isOverdue ? 8 : 4)
        .background {
            if isOverdue {
                Color.clear.notchSurface(tint: DroppyUI.test, highlighted: true, corner: 10)
            }
        }
        .padding(.vertical, isOverdue ? 2 : 0)
        .modifier(HoverSheen(radius: 10, amount: 0.055))
        .animation(ListMotion.animation(ListMotion.quick, reduceMotion: reduceMotion), value: hovered == item.id)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .accessibilityActions {
            if isLocal {
                Button(L10n.s("Delete task")) { store.removeLocalTask(item) }
            }
        }
        .contextMenu {
            Button(isDone ? L10n.s("Mark as not done") : L10n.s("Mark done")) { store.toggleHomeworkDone(item) }
            if let link = item.link { Button(L10n.s("Open in Canvas")) { NSWorkspace.shared.open(link) } }
            if isLocal { Button(L10n.s("Delete task"), role: .destructive) { store.removeLocalTask(item) } }
        }
    }
}
