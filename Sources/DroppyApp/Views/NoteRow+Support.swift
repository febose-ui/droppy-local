import SwiftUI
import UniformTypeIdentifiers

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
                .font(DroppyUI.captionFont(urgency == .overdue || urgency == .today ? .semibold : .medium).monospacedDigit())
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
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 22, height: 22)
                        .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.18)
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
                        .background {
                            let chipShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                            if tool == candidate {
                                Color.clear.liquidGlassPill(in: chipShape, tint: DroppyUI.amber, interactive: false, darkVeil: 0.16)
                            } else {
                                chipShape.fill(.white.opacity(0.04))
                                    .overlay { chipShape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5) }
                            }
                        }
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(!available)
                    .accessibilityAddTraits(tool == candidate ? .isSelected : [])
                    .help(available ? candidate.rawValue : L10n.f("%@ isn't installed", candidate.rawValue))
                }
            }

            HStack(spacing: 6) {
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
                            .font(DroppyUI.emphasisFont())
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .foregroundStyle(.white.opacity(folder == nil ? 0.5 : 0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.45))
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .liquidGlassPill(in: RoundedRectangle(cornerRadius: 9, style: .continuous), interactive: true, darkVeil: 0.18)

            Text(L10n.f("Starts %@ in Terminal in that folder, with the note (body, checklist and links) as the task. The note follows the session.", tool.rawValue))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(.white.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)

            let canStart = folder != nil && installed.contains(tool)
            HStack {
                Spacer()
                Button(L10n.s("Cancel"), action: onCancel)
                    .buttonStyle(DroppyPressStyle())
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(.white.opacity(0.6))
                Button {
                    if let folder { onStart(tool, URL(fileURLWithPath: folder)) }
                } label: {
                    Text(L10n.s("Start"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(canStart ? AgentInk.onBright : DroppyUI.textTertiary)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(canStart ? DroppyUI.amber : DroppyUI.card, in: Capsule())
                        .overlay {
                            if !canStart {
                                Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                            }
                        }
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(!canStart)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DroppyUI.Palette.handoffSurface.opacity(0.92))
        }
        .notchSurface(corner: 14)
        .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
        .frame(maxHeight: .infinity, alignment: .center)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.42))
                .onTapGesture(perform: onCancel)
        }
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
