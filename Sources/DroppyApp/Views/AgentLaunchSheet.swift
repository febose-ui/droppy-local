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

    @State private var tool: AgentSession.Tool
    @State private var folder: String?
    @State private var task: String
    @State private var ownWorktree = false
    @FocusState private var typing: Bool

    init(title: String, context: String? = nil, initialTask: String = "", initialFolder: String? = nil,
         excluding: AgentSession.Tool? = nil, recentFolders: [String], island: IslandState? = nil,
         onCancel: @escaping () -> Void, onStart: @escaping (AgentLaunchRequest) -> Void) {
        self.title = title
        self.context = context
        self.initialTask = initialTask
        self.initialFolder = initialFolder
        self.excluding = excluding
        self.recentFolders = recentFolders
        self.island = island
        self.onCancel = onCancel
        self.onStart = onStart

        let choiceList = AgentTerminalLauncher.tools.filter { $0 != excluding }
        let installedChoices = choiceList.filter { AgentTerminalLauncher.cliPath(for: $0) != nil }
        let initialPath = initialFolder ?? recentFolders.first
        _tool = State(initialValue: installedChoices.contains(.claude) ? .claude : (installedChoices.first ?? .claude))
        _folder = State(initialValue: initialPath)
        _task = State(initialValue: initialTask)
        _resolvedInstalled = State(initialValue: installedChoices)
        _isRepo = State(initialValue: initialPath.map { AgentWorktrees.isGitRepo(URL(fileURLWithPath: $0)) } ?? false)
    }

    private var choices: [AgentSession.Tool] { AgentTerminalLauncher.tools.filter { $0 != excluding } }
    /// Resolved once on appear so typing doesn't stat PATH on every keystroke.
    /// Falls back to `choices` before appear (e.g. offscreen snapshot renders).
    @State private var resolvedInstalled: [AgentSession.Tool]?
    private var installed: [AgentSession.Tool] { resolvedInstalled ?? choices }
    /// Worked out when the folder changes, not on every redraw (it runs git).
    @State private var isRepo = false
    private var canStart: Bool {
        folder != nil && installed.contains(tool) && !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(spacing: DroppyUI.Space.s) {
                Text(title)
                    .font(DroppyUI.display(15))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.9)
                    .help(title)
                Spacer(minLength: DroppyUI.Space.s)
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(DroppyUI.captionFont(.bold))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .frame(width: 22, height: 22)
                        .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.18)
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L10n.s("Close"))
                .help(L10n.s("Close"))
            }
            if let context {
                Text(context)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(context)
            }
            // The form scrolls inside the sheet's fixed height, so a long task
            // never pushes Cancel and Start out of reach.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
                    toolChoices
                    folderMenu
                    taskField
                    worktreeToggle
                }
                .padding(.bottom, DroppyUI.Space.l)
            }
            .bottomScrollFade(16)
            .frame(maxHeight: .infinity)
            footer
        }
        .agentSheetChrome()
        .onChange(of: typing) { _, focused in island?.isEditingText = focused }
        .onChange(of: folder) { _, path in
            isRepo = path.map { AgentWorktrees.isGitRepo(URL(fileURLWithPath: $0)) } ?? false
            if !isRepo { ownWorktree = false }
        }
        // Initial task, folder, repo state and installed tools are seeded in
        // the initializer: seeding them here made the first layout depend on
        // when onAppear happened to run, which moved the vertical TextField
        // and everything below it between otherwise identical offscreen renders.
    }

    /// One equal-width chip per tool; the installed one is fully lit.
    private var toolChoices: some View {
        HStack(spacing: DroppyUI.Space.s) {
            ForEach(choices, id: \.self) { candidate in
                let available = installed.contains(candidate)
                let selected = tool == candidate
                Button { tool = candidate } label: {
                    HStack(spacing: 6) {
                        AgentToolTile(tool: candidate.rawValue, size: 16)
                        Text(candidate.rawValue)
                            .font(DroppyUI.bodyFont(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .allowsTightening(true)
                    }
                    .foregroundStyle(DroppyUI.text.opacity(available ? 0.95 : 0.35))
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background {
                        let chipShape = RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                        if selected {
                            Color.clear.liquidGlassPill(in: chipShape, tint: DroppyUI.amber, interactive: false, darkVeil: 0.16)
                        } else {
                            chipShape.fill(DroppyUI.card)
                                .overlay { chipShape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5) }
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(!available)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityValue(available ? Text(verbatim: "") : Text(L10n.s("Unavailable")))
                .help(available ? candidate.rawValue : L10n.f("%@ isn't installed", candidate.rawValue))
            }
        }
    }

    private var taskField: some View {
        TextField("", text: $task, prompt: Text(L10n.s("What should it do?")).foregroundStyle(.white.opacity(0.35)), axis: .vertical)
            .textFieldStyle(.plain)
            .font(DroppyUI.emphasisFont())
            .foregroundStyle(.white)
            .lineLimit(2...7)
            .focused($typing)
            .padding(9)
            .accessibilityLabel(L10n.s("What should it do?"))
            .notchSurface(tint: typing ? DroppyUI.amber : nil, highlighted: typing, corner: DroppyUI.rSmall)
            .onTapGesture { island?.makeKey(); typing = true }
    }

    private var worktreeToggle: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.s("Run in its own worktree"))
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.text.opacity(isRepo ? 0.9 : 0.4))
                Text(isRepo ? L10n.s("A separate checkout on a new droppy/ branch, so agents don't edit the same files")
                            : L10n.s("Only for a folder in a git repository"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $ownWorktree)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(!isRepo)
                .accessibilityLabel(L10n.s("Run in its own worktree"))
        }
    }

    private var footer: some View {
        HStack(spacing: DroppyUI.Space.s) {
            Spacer(minLength: 0)
            Button(L10n.s("Cancel"), action: onCancel)
                .buttonStyle(DroppyPressStyle())
                .font(DroppyUI.emphasisFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .padding(.horizontal, DroppyUI.Space.m)
                .frame(height: 28)
            Button {
                guard canStart, let folder else { return }
                onStart(AgentLaunchRequest(tool: tool, folder: URL(fileURLWithPath: folder), task: task, ownWorktree: ownWorktree && isRepo))
            } label: {
                Text(L10n.s("Start in Terminal"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .foregroundStyle(canStart ? AgentInk.onBright : DroppyUI.textTertiary)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(canStart ? DroppyUI.amber : DroppyUI.card, in: Capsule())
                    .overlay {
                        if !canStart {
                            Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                        }
                    }
                    .fixedSize()
            }
            .buttonStyle(DroppyPressStyle())
            .disabled(!canStart)
            .keyboardShortcut(.defaultAction)
        }
    }

    private var folderMenu: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(recentFolders, id: \.self) { path in
                    Button(path.replacingOccurrences(of: AppRuntime.home.path, with: "~")) { folder = path }
                }
                if !recentFolders.isEmpty { Divider() }
                Button(L10n.s("Choose\u{2026}"), action: chooseFolder)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .accessibilityHidden(true)
                    Text(folder.map { $0.replacingOccurrences(of: AppRuntime.home.path, with: "~") } ?? L10n.s("Choose a project folder"))
                        .font(DroppyUI.emphasisFont())
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(folder ?? L10n.s("Choose a project folder"))
                }
                .foregroundStyle(DroppyUI.text.opacity(folder == nil ? 0.5 : 0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(L10n.s("Folder"))
            .accessibilityValue(folder.map { $0.replacingOccurrences(of: AppRuntime.home.path, with: "~") } ?? L10n.s("Choose a project folder"))
            .help(folder ?? L10n.s("Choose a project folder"))

            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9))
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .liquidGlassPill(in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous), interactive: true, darkVeil: 0.18)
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
