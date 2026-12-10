import SwiftUI
import UniformTypeIdentifiers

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
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(DroppyUI.whiteForeground(0.5))
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L10n.s("Close"))
            }
            Text(note.text)
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(DroppyUI.whiteForeground(0.7))
                .lineLimit(2)

            HStack(spacing: 8) {
                ForEach(NoteHandoffs.tools, id: \.self) { candidate in
                    let available = installed.contains(candidate)
                    Button { tool = candidate } label: {
                        HStack(spacing: 6) {
                            AgentToolTile(tool: candidate.rawValue, size: 16)
                            Text(candidate.rawValue)
                                .font(DroppyUI.bodyFont(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(DroppyUI.whiteForeground(available ? 0.95 : 0.35))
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
                        .font(DroppyUI.emphasisFont())
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                }
                .foregroundStyle(DroppyUI.whiteForeground(folder == nil ? 0.5 : 0.9))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)

            Text(L10n.f("Starts %@ in Terminal in that folder, with the note (body, checklist and links) as the task. The note follows the session.", tool.rawValue))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.whiteForeground(0.4))
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(L10n.s("Cancel"), action: onCancel)
                    .buttonStyle(DroppyPressStyle())
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.whiteForeground(0.6))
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
