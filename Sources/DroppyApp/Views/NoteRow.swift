import SwiftUI
import UniformTypeIdentifiers

struct NoteRow: View {
    let note: IslandNote
    let isShown: Bool
    let canShowInIsland: Bool
    var isSelected = false
    var handoff: NoteHandoffs.Status?
    var activeTag: String?
    let act: (Action) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Action {
        case toggleDone, toggleStar, showInIsland, beginEdit, delete
        case setDue(Date?, hasTime: Bool)
        case snooze(NoteSnooze)
        case handOff, openHandoff
        case filterTag(String)
    }

    private var showsControls: Bool { hovering || isSelected }
    private var bodyPreview: String? {
        note.body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }
    private var hasFacts: Bool {
        doneAgo != nil || isShown || (note.dueAt != nil && !note.isCompleted) || !note.checklist.isEmpty || bodyPreview != nil || !note.attachments.isEmpty || handoff != nil || !note.tags.isEmpty
    }

    var body: some View {
        HStack(alignment: .center, spacing: DroppyUI.Space.m) {
            Button { act(.toggleDone) } label: {
                Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(DroppyUI.font(16))
                    .foregroundStyle(note.isCompleted ? DroppyUI.success : DroppyUI.whiteForeground(hovering ? 0.5 : 0.3))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.doneToggle(isDone: note.isCompleted,
                                                              subject: NoteText.displayTitle(note.text)))
            .accessibilityValue(note.isCompleted ? L10n.s("Done") : L10n.s("To do"))
            .help(note.isCompleted ? L10n.s("Mark as not done") : L10n.s("Mark as done"))

            VStack(alignment: .leading, spacing: 3) {
                Text(NoteText.displayTitle(note.text))
                    .font(DroppyUI.emphasisFont())
                    .strikethrough(note.isCompleted, color: .white.opacity(0.35))
                    .foregroundStyle(DroppyUI.whiteForeground(note.isCompleted ? 0.4 : 0.95))
                    .lineLimit(2)
                if hasFacts { facts }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { act(.beginEdit) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.f("Open note: %@", NoteText.displayTitle(note.text)))
            .accessibilityHint(L10n.s("Opens this note for editing"))
            .accessibilityAction(named: L10n.s("Edit note")) { act(.beginEdit) }

            if note.isImportant || showsControls {
                Button { act(.toggleStar) } label: {
                    Image(systemName: note.isImportant ? "star.fill" : "star")
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : DroppyUI.whiteForeground(0.4))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.starToggle(isStarred: note.isImportant,
                                                                  subject: NoteText.displayTitle(note.text)))
                .accessibilityAddTraits(note.isImportant ? .isSelected : [])
                .help(note.isImportant ? L10n.s("Unstar (S)") : L10n.s("Star (S)"))
            }

            menu
                .opacity(showsControls ? 1 : 0)
                .allowsHitTesting(showsControls)
                .accessibilityHidden(!showsControls)
        }
        .padding(.vertical, DroppyUI.Space.sm)
        .padding(.horizontal, DroppyUI.Space.m)
        .notchSurface(tint: isShown ? DroppyUI.caution : nil,
                      highlighted: hovering || isSelected, corner: DroppyUI.rSmall)
        .overlay {
            if isSelected || isShown {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .strokeBorder(isSelected ? Color.white.opacity(0.34) : DroppyUI.caution.opacity(0.4),
                                  lineWidth: 1)
            }
        }
        .onHover { hovering = $0 }
        .animation(ListMotion.animation(.easeOut(duration: 0.15), reduceMotion: reduceMotion), value: hovering)
    }

    /// "Done 2h ago" on a finished note.
    private var doneAgo: String? {
        guard note.isCompleted, let done = note.completedAt else { return nil }
        return L10n.f("Done %@", NoteDue.ago(done))
    }

    private var facts: some View {
        HStack(spacing: DroppyUI.Space.sm) {
            if let doneAgo {
                Label(doneAgo, systemImage: "checkmark")
                    .font(DroppyUI.bodyFont(.medium).monospacedDigit())
                    .foregroundStyle(DroppyUI.success.opacity(0.75))
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
            }
            if let handoff, let tool = note.handoff?.tool { handoffChip(handoff, tool: tool) }
            if !note.isCompleted, let label = NoteDue.label(note) { DueChip(label: label, urgency: NoteDue.urgency(note)) }
            if !note.checklist.isEmpty {
                let complete = note.checklistDone == note.checklist.count
                Label("\(note.checklistDone)/\(note.checklist.count)", systemImage: complete ? "checklist.checked" : "checklist")
                    .font(DroppyUI.bodyFont(.semibold).monospacedDigit())
                    .foregroundStyle(complete ? DroppyUI.success : DroppyUI.whiteForeground(0.5))
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
            }
            ForEach(note.tags.prefix(3), id: \.self) { tag in
                TagChip(tag: tag, active: tag == activeTag) { act(.filterTag(tag)) }
            }
            ForEach(note.attachments.prefix(2)) { AttachmentChip(attachment: $0) }
            if note.attachments.count > 2 {
                Text("+\(note.attachments.count - 2)").font(DroppyUI.bodyFont(.semibold)).foregroundStyle(DroppyUI.whiteForeground(0.45))
            }
            if isShown {
                Label(L10n.s("On the closed notch"), systemImage: "pin.fill")
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(DroppyUI.caution.opacity(0.85))
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
            } else if let bodyPreview, note.attachments.isEmpty {
                Text(bodyPreview)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.whiteForeground(0.4))
                    .lineLimit(1)
            }
        }
    }

    /// "Codex · running a command" in the state's colour; a click opens the agent,
    /// and once it has finished, Mark done ticks the note.
    private func handoffChip(_ status: NoteHandoffs.Status, tool: String) -> some View {
        let tint: Color = switch status {
        case .running: DroppyUI.success
        case .waiting: DroppyUI.amber
        case .finished: DroppyUI.Palette.attachmentBlue
        case .starting, .unknown: .white.opacity(0.5)
        }
        return HStack(spacing: 6) {
            Button { act(.openHandoff) } label: {
                HStack(spacing: 4) {
                    AgentToolTile(tool: tool, size: 13)
                    Text(NoteHandoffs.label(status, tool: tool))
                        .font(DroppyUI.bodyFont(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(tint)
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.openHandoff(tool: tool, status: NoteHandoffs.label(status, tool: tool)))
            .help(L10n.f("Open %@", tool))
            if status == .finished {
                Button { act(.toggleDone) } label: {
                    Text(L10n.s("Mark done"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(AgentInk.onBright)
                        .padding(.horizontal, 7)
                        .frame(height: 17)
                        .background(DroppyUI.success, in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .fixedSize()
            }
        }
        .layoutPriority(1)
    }

    private var menu: some View {
        Menu {
            Button(L10n.s("Open")) { act(.beginEdit) }
            if !note.isCompleted {
                Menu(L10n.s("Due")) {
                    Button(L10n.s("This evening")) { act(.setDue(Self.evening(), hasTime: true)) }
                    Button(L10n.s("Tomorrow")) { act(.setDue(Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())), hasTime: false)) }
                    Button(L10n.s("Next week")) { act(.setDue(NoteDateParser.parse("next week")?.dueAt, hasTime: false)) }
                    if note.dueAt != nil {
                        Divider()
                        Button(L10n.s("Remove due date")) { act(.setDue(nil, hasTime: true)) }
                    }
                }
                if note.dueAt != nil {
                    Menu(L10n.s("Snooze")) {
                        ForEach(NoteSnooze.allCases) { option in Button(option.title) { act(.snooze(option)) } }
                    }
                }
            }
            if canShowInIsland, !isShown { Button(L10n.s("Show on the closed notch")) { act(.showInIsland) } }
            if !note.isCompleted { Button(note.handoff == nil ? L10n.s("Hand to an agent\u{2026}") : L10n.s("Hand to an agent again\u{2026}")) { act(.handOff) } }
            Divider()
            Button(L10n.s("Delete"), role: .destructive) { act(.delete) }
        } label: {
            Image(systemName: "ellipsis")
                .font(DroppyUI.bodyFont(.bold))
                .foregroundStyle(DroppyUI.whiteForeground(0.45))
                .frame(width: 22, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.f("More options for note: %@", NoteText.displayTitle(note.text)))
        .help(L10n.s("More"))
    }
}

extension NoteRow {
    /// 18:00 today, or three hours from now once that's gone.
    static func evening(now: Date = Date()) -> Date {
        let six = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
        return six > now ? six : now.addingTimeInterval(3 * 3600)
    }
}

/// "Overdue" in red, today in amber, the rest quiet.
