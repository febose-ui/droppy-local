import SwiftUI
import UniformTypeIdentifiers

/// One note as a soft card: a round check, the title (tap to open it), a line
/// of facts (due, checklist progress, body preview), and a star and menu that
/// show on hover or when the row is selected, the star staying when it's set.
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
        HStack(alignment: .center, spacing: 10) {
            Button { act(.toggleDone) } label: {
                Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(note.isCompleted ? DroppyUI.success : .white.opacity(hovering ? 0.5 : 0.3))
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
                    .foregroundStyle(.white.opacity(note.isCompleted ? 0.4 : 0.95))
                    .lineLimit(2)
                    .help(note.text)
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
                        .font(.system(size: 12))
                        .foregroundStyle(note.isImportant ? DroppyUI.amber : .white.opacity(0.4))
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
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .notchSurface(tint: isShown ? DroppyUI.caution : nil,
                      highlighted: hovering || isSelected, corner: 12)
        .overlay {
            if isSelected || isShown {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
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
        VStack(alignment: .leading, spacing: 2) {
            // Chips shrink by dropping the optional groups first, so a note with
            // many tags or attachments never paints past its card.
            ViewThatFits(in: .horizontal) {
                factRow(tags: 2, attachments: 2, showsNotchLabel: true)
                factRow(tags: 1, attachments: 1, showsNotchLabel: true)
                factRow(tags: 0, attachments: 0, showsNotchLabel: true)
                factRow(tags: 0, attachments: 0, showsNotchLabel: false)
            }
            .lineLimit(1)
            if !isShown, note.attachments.isEmpty, let bodyPreview {
                Text(bodyPreview)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(note.body)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipped()
    }

    @ViewBuilder
    private func factRow(tags: Int, attachments: Int, showsNotchLabel: Bool) -> some View {
        HStack(spacing: 8) {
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
                    .foregroundStyle(complete ? DroppyUI.success : .white.opacity(0.5))
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
            }
            ForEach(note.tags.prefix(tags), id: \.self) { tag in
                TagChip(tag: tag, active: tag == activeTag) { act(.filterTag(tag)) }
            }
            ForEach(note.attachments.prefix(attachments)) { AttachmentChip(attachment: $0) }
            if attachments > 0, note.attachments.count > attachments {
                Text("+\(note.attachments.count - attachments)")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize()
            }
            if isShown, showsNotchLabel {
                Label(L10n.s("On the closed notch"), systemImage: "pin.fill")
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(DroppyUI.caution.opacity(0.85))
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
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
                        .frame(minHeight: 17 * DroppyUI.typeScale)
                        .background(DroppyUI.success, in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .fixedSize()
            }
        }
        .layoutPriority(1)
        .fixedSize(horizontal: true, vertical: false)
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
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.45))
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

/// "Overdue" in red, today in amber, the rest quiet — clean inline metadata
/// without a redundant pill box inside each note card.
struct DueChip: View {
    let label: String
    let urgency: NoteDue.Urgency?

    var body: some View {
        let tint: Color = switch urgency {
        case .overdue: DroppyUI.danger
        case .today: DroppyUI.amber
        default: .white.opacity(0.48)
        }
        HStack(spacing: 4) {
            Image(systemName: urgency == .overdue ? "exclamationmark.circle.fill" : "calendar")
                .font(.system(size: 9.5, weight: .semibold))
            Text(label)
                .font(.system(size: 10.5, weight: urgency == .overdue || urgency == .today ? .semibold : .medium).monospacedDigit())
        }
        .foregroundStyle(tint)
        .fixedSize()
    }
}

/// Reordering by drag: the dragged note moves as it passes over a row of its
/// own group (undated, starred or plain), and the order is saved on drop.
struct NoteReorderDrop: DropDelegate {
    let target: UUID
    let store: DroppyStore
    @Binding var dragging: UUID?
    var reduceMotion = false

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        withAnimation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) { _ = store.moveNote(dragging, to: target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// Picks the agent and the folder for a hand-off, over the Notes list.
struct HandoffChooser: View {
    let note: IslandNote
    let recentFolders: [String]
    let onCancel: () -> Void
    let onStart: (AgentSession.Tool, URL) -> Void
    let island: IslandState

    @State private var tool: AgentSession.Tool = .claude
    @State private var folder: String?

    private var installed: [AgentSession.Tool] { NoteHandoffs.tools.filter { NoteHandoffs.cliPath(for: $0) != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.s("Hand to an agent")).font(DroppyUI.titleFont(.semibold)).foregroundStyle(.white)
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L10n.s("Close"))
            }
            Text(note.text)
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(2)

            HStack(spacing: 8) {
                ForEach(NoteHandoffs.tools, id: \.self) { candidate in
                    let available = installed.contains(candidate)
                    Button { tool = candidate } label: {
                        HStack(spacing: 6) {
                            AgentToolTile(tool: candidate.rawValue, size: 16)
                            Text(candidate.rawValue).font(DroppyUI.bodyFont(.semibold))
                        }
                        .foregroundStyle(.white.opacity(available ? 0.95 : 0.35))
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .background(.white.opacity(tool == candidate ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(tool == candidate ? DroppyUI.amber.opacity(0.6) : .clear, lineWidth: 1)
                        }
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(!available)
                    .accessibilityAddTraits(tool == candidate ? .isSelected : [])
                    .help(available ? candidate.rawValue : L10n.f("%@ isn't installed", candidate.rawValue))
                }
            }

            Menu {
                ForEach(recentFolders, id: \.self) { path in
                    Button(path.replacingOccurrences(of: AppRuntime.home.path, with: "~")) { folder = path }
                }
                if !recentFolders.isEmpty { Divider() }
                Button(L10n.s("Choose\u{2026}"), action: chooseFolder)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder").font(.system(size: 11))
                    Text(folder.map { $0.replacingOccurrences(of: AppRuntime.home.path, with: "~") } ?? L10n.s("Choose a project folder"))
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                }
                .foregroundStyle(.white.opacity(folder == nil ? 0.5 : 0.9))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)

            Text(L10n.f("Starts %@ in Terminal in that folder, with the note (body, checklist and links) as the task. The note follows the session.", tool.rawValue))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(.white.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(L10n.s("Cancel"), action: onCancel)
                    .buttonStyle(DroppyPressStyle())
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(.white.opacity(0.6))
                Button {
                    if let folder { onStart(tool, URL(fileURLWithPath: folder)) }
                } label: {
                    Text(L10n.s("Start")).font(DroppyUI.emphasisFont(.semibold)).foregroundStyle(AgentInk.onBright)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(DroppyUI.amber.opacity(folder == nil || !installed.contains(tool) ? 0.35 : 1), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(folder == nil || !installed.contains(tool))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .background(DroppyUI.Palette.handoffSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        .shadow(color: .black.opacity(0.6), radius: 16, y: 6)
        .frame(maxHeight: .infinity, alignment: .center)
        .background(Color.black.opacity(0.55).onTapGesture(perform: onCancel))
        .onAppear {
            if let previous = note.handoff.flatMap({ AgentSession.Tool(rawValue: $0.tool) }) { tool = previous }
            if !installed.contains(tool), let first = installed.first { tool = first }
            folder = note.handoff?.folder ?? recentFolders.first
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.s("Use folder")
        panel.directoryURL = folder.map { URL(fileURLWithPath: $0) } ?? AppRuntime.home
        island.isEditingText = true
        NSApp.activate()
        panel.begin { response in
            if response == .OK, let url = panel.url { folder = url.path }
        }
    }
}

/// A `#tag` from a note; a click shows only notes with it (again shows all).
struct TagChip: View {
    static let tint = DroppyUI.Palette.tagLavender
    let tag: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("#" + tag)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(Self.tint.opacity(active ? 1 : 0.85))
                .padding(.horizontal, 6)
                .frame(minHeight: 17 * DroppyUI.typeScale)
                .background(Self.tint.opacity(active ? 0.28 : 0.12), in: Capsule())
                .fixedSize()
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(active ? L10n.s("Show every note") : L10n.f("Only notes tagged #%@", tag))
    }
}
