import AppKit
import SwiftUI

/// What the launch sheet starts.
struct AgentLaunchRequest {
    var tool: AgentSession.Tool
    var folder: URL
    var task: String
    var ownWorktree: Bool
}

/// New agent / Hand to: pick Claude Code, Codex or OpenCode, a project folder
/// and the task, optionally in its own worktree, then start it in Terminal.
struct AgentLaunchSheet: View {
    let title: String
    /// "From Codex · Migrate orders table" for a hand-off.
    var context: String?
    var initialTask = ""
    var initialFolder: String?
    /// A hand-off doesn't go back to the agent it came from.
    var excluding: AgentSession.Tool?
    let recentFolders: [String]
    var island: IslandState?
    let onCancel: () -> Void
    let onStart: (AgentLaunchRequest) -> Void

    @State private var tool: AgentSession.Tool = .claude
    @State private var folder: String?
    @State private var task = ""
    @State private var ownWorktree = false
    @FocusState private var typing: Bool

    private var choices: [AgentSession.Tool] { AgentTerminalLauncher.tools.filter { $0 != excluding } }
    private var installed: [AgentSession.Tool] { choices.filter { AgentTerminalLauncher.cliPath(for: $0) != nil } }
    /// Worked out when the folder changes, not on every redraw (it runs git).
    @State private var isRepo = false
    private var canStart: Bool {
        folder != nil && installed.contains(tool) && !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack {
                Text(title).font(DroppyUI.display(15)).foregroundStyle(DroppyUI.text)
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(DroppyUI.captionFont(.bold))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(DroppyUI.card, in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L10n.s("Close"))
                .help(L10n.s("Close"))
            }
            if let context {
                Text(context).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.whiteForeground(0.55)).lineLimit(2)
            }
            HStack(spacing: DroppyUI.Space.s) {
                ForEach(choices, id: \.self) { candidate in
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
                        .background(.white.opacity(tool == candidate ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                                .strokeBorder(tool == candidate ? DroppyUI.amber.opacity(0.6) : .clear, lineWidth: 1)
                        }
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(!available)
                    .help(available ? candidate.rawValue : L10n.f("%@ isn't installed", candidate.rawValue))
                }
            }
            folderMenu
            TextField("", text: $task, prompt: Text(L10n.s("What should it do?")).foregroundStyle(DroppyUI.whitePlaceholder(0.35)), axis: .vertical)
                .textFieldStyle(.plain)
                .accessibilityLabel(L10n.s("What should it do?"))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(.white)
                .lineLimit(2...7)
                .focused($typing)
                .padding(9)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .onTapGesture { island?.makeKey(); typing = true }
            Toggle(isOn: $ownWorktree) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s("Run in its own worktree")).font(DroppyUI.emphasisFont(.medium)).foregroundStyle(DroppyUI.whiteForeground(isRepo ? 0.9 : 0.4))
                    Text(isRepo ? L10n.s("A separate checkout on a new droppy/ branch, so agents don't edit the same files")
                                : L10n.s("Only for a folder in a git repository"))
                        .font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.whiteForeground(0.4))
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .accessibilityLabel(L10n.s("Run in its own worktree"))
            .disabled(!isRepo)
            HStack {
                Spacer()
                Button(L10n.s("Cancel"), action: onCancel)
                    .buttonStyle(DroppyPressStyle())
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.whiteForeground(0.6))
                Button {
                    guard canStart, let folder else { return }
                    onStart(AgentLaunchRequest(tool: tool, folder: URL(fileURLWithPath: folder), task: task, ownWorktree: ownWorktree && isRepo))
                } label: {
                    Text(L10n.s("Start in Terminal")).font(DroppyUI.emphasisFont(.semibold)).foregroundStyle(AgentInk.onBright)
                        .padding(.horizontal, DroppyUI.Space.l).frame(height: 28)
                        .background(DroppyUI.amber.opacity(canStart ? 1 : 0.35), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(!canStart)
                .keyboardShortcut(.defaultAction)
            }
        }
        .agentSheetChrome()
        .onChange(of: typing) { _, focused in island?.isEditingText = focused }
        .onChange(of: folder, initial: true) { _, path in
            isRepo = path.map { AgentWorktrees.isGitRepo(URL(fileURLWithPath: $0)) } ?? false
            if !isRepo { ownWorktree = false }
        }
        .onAppear {
            task = initialTask
            folder = initialFolder ?? recentFolders.first
            if !installed.contains(tool), let first = installed.first { tool = first }
        }
    }

    private var folderMenu: some View {
        Menu {
            ForEach(recentFolders, id: \.self) { path in
                Button(path.replacingOccurrences(of: AppRuntime.home.path, with: "~")) { folder = path }
            }
            if !recentFolders.isEmpty { Divider() }
            Button(L10n.s("Choose\u{2026}"), action: chooseFolder)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder").font(DroppyUI.bodyFont())
                Text(folder.map { $0.replacingOccurrences(of: AppRuntime.home.path, with: "~") } ?? L10n.s("Choose a project folder"))
                    .font(DroppyUI.emphasisFont()).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(DroppyUI.captionFont())
            }
            .foregroundStyle(DroppyUI.whiteForeground(folder == nil ? 0.5 : 0.9))
            .padding(.horizontal, DroppyUI.Space.m)
            .frame(height: 30)
            .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.s("Use folder")
        panel.directoryURL = folder.map { URL(fileURLWithPath: $0) } ?? AppRuntime.home
        island?.isEditingText = true
        NSApp.activate()
        panel.begin { response in
            if response == .OK, let url = panel.url { folder = url.path }
        }
    }
}
