import SwiftUI

/// Every coding agent on this Mac, kept basic at the owner's request: one row
/// per session (what it's doing, its state, how long), and when a hooked agent
/// asks to run something, a card with Allow, Always and Deny.
struct IslandAgentsView: View {
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var hub = AgentHub.shared
    @ObservedObject private var hooks = AgentHookCenter.shared
    var island: IslandState?
    @State private var showsLaunch = false
    /// The row whose session sheet (steps, checkpoints, hand-offs) is open.
    @State private var detailRowID: String?
    /// The finished or stuck row being handed to another agent.
    @State private var handOffRowID: String?
    @ObservedObject private var handoffs = AgentHandoffs.shared

    init(island: IslandState? = nil, showsLaunch: Bool = false) {
        self.island = island
        _showsLaunch = State(initialValue: showsLaunch)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let rows = AgentBoard.rows(sessions: monitor.sessions, hook: hub.sessions, pending: hub.pending, now: context.date)
            let tag = Self.headerTag(rows: rows, pending: hub.pending.count)
            IslandPageTemplate(
                icon: AgentsSymbol.name,
                iconTint: DroppyUI.mint,
                title: "Agents",
                subtitle: "",
                trailingHeader: {
                    Button { withAnimation(.snappy(duration: 0.2)) { showsLaunch = true } } label: {
                        Label("New", systemImage: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background(.white.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Start Claude Code, Codex or OpenCode in a project")
                },
                card: {
                    ZStack {
                        let covered = showsLaunch || detailRowID != nil || handOffRowID != nil
                        list(rows, now: context.date)
                            .opacity(covered ? 0.25 : 1)
                            .allowsHitTesting(!covered)
                        if let row = rows.first(where: { $0.id == detailRowID }), let hookID = row.hookID, let session = hub.sessions[hookID] {
                            AgentSessionSheet(title: row.title, session: session,
                                              links: handoffs.links(for: AgentHandoffs.key(for: row), rows: rows, sessions: monitor.sessions),
                                              onClose: { withAnimation(.snappy(duration: 0.2)) { detailRowID = nil } },
                                              onUndo: { checkpoint in hub.undo(to: checkpoint, agent: hookID) },
                                              onOpenLink: { link in openLink(link, rows: rows) })
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                        if let row = rows.first(where: { $0.id == handOffRowID }) {
                            AgentLaunchSheet(title: "Hand to\u{2026}", context: "From \(row.toolName) \u{00B7} \(row.title)",
                                             initialTask: handoffTask(for: row), initialFolder: repo(of: row),
                                             excluding: tool(of: row), recentFolders: recentFolders, island: island,
                                             onCancel: { withAnimation(.snappy(duration: 0.2)) { handOffRowID = nil } },
                                             onStart: { request in handOff(row, request) })
                                .frame(maxHeight: .infinity, alignment: .top)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                        if showsLaunch {
                            AgentLaunchSheet(title: "New agent", recentFolders: recentFolders, island: island,
                                             onCancel: { withAnimation(.snappy(duration: 0.2)) { showsLaunch = false } },
                                             onStart: { request in launch(request) })
                                .frame(maxHeight: .infinity, alignment: .top)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                    }
                }
            )
            .orb(OrbMood(AgentBoard.mood(rows)))
            .tag(tag.text, tint: tag.tint)
        }
        .onAppear {
            monitor.isPageVisible = true
            hooks.refresh()
        }
        .onDisappear {
            monitor.isPageVisible = false
            island?.isEditingText = false
        }
    }

    /// The header's status tag: "2 RUNNING", "1 NEEDS YOU" or "IDLE".
    static func headerTag(rows: [AgentRowModel], pending: Int) -> (text: String, tint: Color) {
        if pending > 0 { return ("\(pending) needs you", DroppyUI.amber) }
        let running = rows.filter { $0.state == .running }.count
        if running > 0 { return ("\(running) running", Color(hex: "#5FD49A")) }
        if rows.contains(where: { $0.state == .stuck || $0.state == .errored }) { return ("Needs a look", AgentDisplayState.stuck.tint) }
        return (rows.isEmpty ? "Idle" : "\(rows.count) idle", .white.opacity(0.4))
    }

    /// "2 running · 1 waiting", or "Nothing running · 2 finished recently".
    static func subtitle(_ rows: [AgentRowModel]) -> String {
        let count = { (state: AgentDisplayState) in rows.filter { $0.state == state }.count }
        var parts: [String] = []
        if count(.running) > 0 { parts.append("\(count(.running)) running") }
        if count(.waiting) > 0 { parts.append("\(count(.waiting)) waiting") }
        if count(.stuck) > 0 { parts.append("\(count(.stuck)) stuck") }
        if count(.errored) > 0 { parts.append("\(count(.errored)) errored") }
        if parts.isEmpty { parts.append(rows.isEmpty ? "Nothing running" : "Nothing running right now") }
        if count(.done) > 0 { parts.append("\(count(.done)) finished recently") }
        if count(.observing) > 0 { parts.append("\(count(.observing)) idle") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The approval card (when one waits) above the list, then what's working
    /// and what finished; it all scrolls inside the page's one fixed height.
    private func list(_ rows: [AgentRowModel], now: Date) -> some View {
        let first = hub.pending.first
        let working = rows.filter { [.waiting, .stuck, .errored, .running].contains($0.state) }
        let earlier = rows.filter { $0.state == .done || $0.state == .observing }
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                connectPrompt
                if let first {
                    ApprovalCard(item: first, island: island)
                        .id(first.id)
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                } else if let done = hub.confirmation, now.timeIntervalSince(done.date) < HubConfirmation.shownFor {
                    ConfirmationLine(confirmation: done).transition(.opacity)
                }
                if rows.isEmpty && first == nil {
                    empty.frame(height: 200)
                } else {
                    section("Working", working, now: now)
                    section("Earlier", earlier, now: now)
                }
            }
            .padding(.bottom, 6)
        }
        // A row cut by the bottom edge fades out rather than ending abruptly.
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 22)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: hub.pending.map(\.id))
        .animation(.snappy(duration: 0.25), value: rows.map(\.id))
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [AgentRowModel], now: Date) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("\(rows.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(.white.opacity(0.07), in: Capsule())
                }
                .padding(.leading, 2)
                ForEach(rows) { row in
                    AgentListRow(row: row, now: now, actions: actions(for: row)) { openTerminal(row) }
                }
            }
        }
    }

    /// "Codex isn't connected to the notch · Connect": only for an agent whose
    /// CLI is installed and whose hook is missing or needs repair.
    @ViewBuilder
    private var connectPrompt: some View {
        let needs = AgentHookInstaller.Agent.allCases.filter { agent in
            guard let status = hooks.statuses[agent], AgentHookCenter.cliInstalled(agent) else { return false }
            return !status.isGood && (status.reachable || !status.installed)
        }
        ForEach(needs) { agent in
            let status = hooks.statuses[agent]
            HStack(spacing: 10) {
                AgentToolTile(tool: agent.displayName, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(status?.installed == true || status?.stale == true ? "\(agent.displayName) needs a repair" : "\(agent.displayName) isn't connected")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                    Text("Approvals show up here once it is")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer(minLength: 6)
                if hooks.busy == agent {
                    ProgressView().controlSize(.small)
                } else {
                    Button(status?.installed == true || status?.stale == true ? "Repair" : "Connect") { hooks.connect(agent) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background(.white.opacity(0.92), in: Capsule())
                        .help("Backs up \(agent == .claude ? "~/.claude/settings.json" : "~/.codex/hooks.json") first; other hooks stay")
                }
            }
            .padding(10)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        if let message = hooks.message, hooks.busy == nil, needs.isEmpty == false || message.contains("connected") {
            Text(message).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Launch, resume, open terminal

    /// Where agents have worked lately, newest first: the folder menu's shortcuts.
    private var recentFolders: [String] {
        var seen = Set<String>()
        let paths = monitor.sessions.sorted { $0.statusSince > $1.statusSince }.compactMap(\.repoPath)
            + hub.sessions.values.sorted { $0.lastEventAt > $1.lastEventAt }.map(\.repoPath)
        return paths.filter { seen.insert($0).inserted && AgentTerminalLauncher.isFolder(URL(fileURLWithPath: $0)) }.prefix(6).map { $0 }
    }

    /// The agent's own process: the monitor's record, else the hook's.
    private func pid(of row: AgentRowModel) -> Int32? {
        row.monitor?.processID ?? row.hookID.flatMap { hub.sessions[$0]?.pid }
    }

    /// Its terminal tab to the front (by tty), else its app.
    private func openTerminal(_ row: AgentRowModel) {
        if AgentTerminalLauncher.openTerminal(pid: pid(of: row)) { return }
        if let session = row.monitor { AgentLauncher.open(session) {} }
    }

    private func actions(for row: AgentRowModel) -> [AgentRowAction] {
        var actions = [AgentRowAction(symbol: "terminal", title: "Open terminal") { openTerminal(row) }]
        if row.hookID != nil {
            actions.append(AgentRowAction(symbol: "list.bullet.rectangle", title: "Steps and checkpoints") {
                withAnimation(.snappy(duration: 0.2)) { detailRowID = row.id }
            })
        }
        if [.done, .observing, .stuck, .errored].contains(row.state) {
            actions.append(AgentRowAction(symbol: "arrowshape.turn.up.right", title: "Hand to\u{2026}") {
                withAnimation(.snappy(duration: 0.2)) { handOffRowID = row.id }
            })
        }
        if let session = row.monitor, row.state == .done || row.state == .observing, AgentTerminalLauncher.canResume(session) {
            actions.append(AgentRowAction(symbol: "arrow.clockwise", title: "Resume") { resume(session) })
        }
        return actions
    }

    // MARK: Hand to…

    private func repo(of row: AgentRowModel) -> String? {
        row.monitor?.repoPath ?? row.hookID.flatMap { hub.sessions[$0]?.repoPath }
    }

    private func tool(of row: AgentRowModel) -> AgentSession.Tool? {
        if let tool = row.monitor?.tool { return tool }
        return row.hookID.flatMap { hub.sessions[$0]?.kind }.flatMap { AgentSession.Tool(rawValue: $0 == .claude ? "Claude Code" : $0.displayName) }
    }

    /// The original task, what it did and what it changed, ready to edit.
    private func handoffTask(for row: AgentRowModel) -> String {
        let session = row.hookID.flatMap { hub.sessions[$0] }
        return AgentHandoffs.task(fromTool: row.toolName, project: row.project, task: session?.task ?? row.title,
                                  steps: session?.steps ?? [], changedFiles: AgentHandoffs.changedFiles(repo: repo(of: row), edited: session?.editedFiles ?? []))
    }

    private func handOff(_ row: AgentRowModel, _ request: AgentLaunchRequest) {
        switch AgentTerminalLauncher.start(tool: request.tool, task: request.task, folder: request.folder, ownWorktree: request.ownWorktree) {
        case .success(let launch):
            if let key = AgentHandoffs.key(for: row) {
                handoffs.add(AgentHandoff(id: UUID().uuidString, fromKey: key, fromTool: row.toolName, launch: launch, task: request.task))
            }
            if let hookID = row.hookID {
                hub.noteHandoff(from: hookID, text: "Handed to \(request.tool.rawValue) \u{00B7} \(AgentHandoffs.firstLine(request.task))")
            }
            withAnimation(.snappy(duration: 0.2)) { handOffRowID = nil }
            LiveActivityCenter.shared.announce("Handed to \(request.tool.rawValue)", symbol: "arrowshape.turn.up.right.fill", tint: "#FBBF24")
        case .failure(let error):
            report(error, tool: request.tool)
        }
    }

    /// The other end of a hand-off: its sheet when hooked, else its terminal.
    private func openLink(_ link: AgentSessionLink, rows: [AgentRowModel]) {
        guard let id = link.rowID, let row = rows.first(where: { $0.id == id }) else { return }
        if row.hookID != nil {
            withAnimation(.snappy(duration: 0.2)) { detailRowID = row.id }
        } else {
            openTerminal(row)
        }
    }

    private func resume(_ session: AgentSession) {
        switch AgentTerminalLauncher.resume(session) {
        case .success: LiveActivityCenter.shared.announce("Resuming \(session.tool.rawValue)", symbol: "arrow.clockwise", tint: "#5FD49A")
        case .failure(let error): report(error, tool: session.tool)
        }
    }

    private func launch(_ request: AgentLaunchRequest) {
        switch AgentTerminalLauncher.start(tool: request.tool, task: request.task, folder: request.folder, ownWorktree: request.ownWorktree) {
        case .success:
            withAnimation(.snappy(duration: 0.2)) { showsLaunch = false }
            LiveActivityCenter.shared.announce("Started \(request.tool.rawValue)", symbol: "play.fill", tint: "#5FD49A")
        case .failure(let error):
            report(error, tool: request.tool)
        }
    }

    private func report(_ error: AgentTerminalLauncher.StartError, tool: AgentSession.Tool) {
        let text: String = switch error {
        case .notInstalled: "\(tool.rawValue) isn't installed"
        case .folderMissing: "That folder is gone"
        case .notResumable: "Can't resume this one"
        case .couldNotWrite: "Couldn't open Terminal"
        case .worktreeFailed: "Couldn't make the worktree"
        }
        LiveActivityCenter.shared.announce(text, symbol: "exclamationmark.triangle.fill", tint: "#FBBF24")
    }

    private var empty: some View {
        VStack(spacing: 8) {
            AgentOrb(state: .observing, size: 16, breathes: false)
            Text("All quiet")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text("Agents you start in Claude Code, Codex or T3 Code show up here.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity)
    }
}

enum AgentInk {
    /// Text on the emerald and amber fills.
    static let onBright = Color.black.opacity(0.85)
}

private enum AgentsSymbol {
    static let name = NotchHUDView.Tab.agents.icon
}

// MARK: Orb

/// A dot in the state's colour. Live states breathe, unless Reduce Motion is on.
struct AgentOrb: View {
    let state: AgentDisplayState
    var size: CGFloat = 8
    var breathes = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inhale = false

    var body: some View {
        let live = breathes && state.isLive && !reduceMotion
        ZStack {
            Circle()
                .fill(state.tint.opacity(0.28))
                .frame(width: size * 2, height: size * 2)
                .scaleEffect(live ? (inhale ? 1 : 0.55) : 0.55)
                .opacity(live ? (inhale ? 0.0 : 0.9) : 0)
            Circle()
                .fill(state.tint)
                .frame(width: size, height: size)
                .scaleEffect(live && inhale ? 1.08 : 1)
        }
        .frame(width: size * 2, height: size * 2)
        .onAppear { if live { start() } }
        .onChange(of: live) { _, now in if now { start() } else { inhale = false } }
        .accessibilityLabel(state.label)
    }

    private func start() {
        inhale = false
        withAnimation(.easeInOut(duration: state == .waiting ? 0.8 : 1.6).repeatForever(autoreverses: false)) { inhale = true }
    }
}

// MARK: Rows

/// One session as a soft card: the tool's tile, the task, a coloured dot with
/// what it's doing in plain words, and how long. Clicking opens its app.
/// A small action on a row: shown on hover and in the right-click menu.
struct AgentRowAction: Identifiable {
    let symbol: String
    let title: String
    let action: () -> Void
    var id: String { title }
}

struct AgentListRow: View {
    let row: AgentRowModel
    let now: Date
    var actions: [AgentRowAction] = []
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let quiet = row.state == .done || row.state == .observing
        Button(action: open) {
            HStack(alignment: .center, spacing: 11) {
                AgentToolTile(tool: row.viaName ?? row.toolName, size: 28)
                    .overlay(alignment: .bottomTrailing) {
                        // The host app (T3 Code) as a small badge on the agent's icon.
                        if row.viaName != nil {
                            AgentToolTile(tool: row.toolName, size: 13)
                                .background(.black, in: RoundedRectangle(cornerRadius: 4, style: .continuous).inset(by: -1.5))
                                .offset(x: 4, y: 4)
                        }
                    }
                    .opacity(quiet ? 0.8 : 1)
                    .help(row.viaName.map { "\($0) in \(row.toolName)" } ?? row.toolName)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(quiet ? 0.7 : 0.95))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        AgentOrb(state: row.state, size: 5)
                            .frame(width: 10, height: 10)
                        (Text(AgentListRow.doing(row)).foregroundStyle(row.state.tint.opacity(quiet ? 0.8 : 1))
                         + Text("  \(row.project)").foregroundStyle(.white.opacity(0.35)))
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if hovering && !actions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(actions) { item in
                            Button(action: item.action) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .frame(width: 26, height: 24)
                                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(DroppyPressStyle())
                            .help(item.title)
                        }
                    }
                    .transition(.opacity)
                } else {
                    Text(elapsed)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.42))
                        .fixedSize()
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 10)
            .background(.white.opacity(hovering ? 0.075 : (quiet ? 0.025 : 0.045)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(quiet ? 0.03 : 0.06), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .contextMenu {
            ForEach(actions) { item in Button(item.title, action: item.action) }
        }
        .help("Open \(row.toolName)'s terminal \u{00B7} \(row.project)")
        .accessibilityLabel("\(row.title), \(AgentListRow.doing(row)), \(row.project)")
    }

    /// "Running a command", "Editing checkout.ts", "Waiting for you", "Done":
    /// the state's word only when the detail doesn't already say it.
    static func doing(_ row: AgentRowModel) -> String {
        if row.state == .waiting {
            guard let detail = row.detail, !detail.isEmpty else { return "Waiting for you" }
            return detail.prefix(1).uppercased() + detail.dropFirst()
        }
        guard let detail = row.detail?.trimmingCharacters(in: .whitespaces), !detail.isEmpty,
              row.state == .running || row.state == .stuck || row.state == .errored
        else { return row.state == .observing ? "Idle" : row.state.label }
        if row.state == .running { return detail.prefix(1).uppercased() + detail.dropFirst() }
        return "\(row.state.label) \u{00B7} \(detail)"
    }

    private var elapsed: String {
        let seconds = now.timeIntervalSince(row.since)
        return row.state.isLive || row.state == .stuck
            ? agentDuration(seconds, showsSeconds: row.state.isLive)
            : "\(agentDuration(seconds, showsSeconds: false)) ago"
    }
}

private struct ConfirmationLine: View {
    let confirmation: HubConfirmation

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
            Text(confirmation.text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(AgentDisplayState.running.tint)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(AgentDisplayState.running.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }
}

// MARK: Approval card

/// "Bash · Codex wants to run $ psql production -f migrate.sql", with Allow
/// (Return), Always (Shift+Return) and Deny (Esc). Keys only reach the card
/// after it's clicked, so an arriving request never takes the terminal's typing.
struct ApprovalCard: View {
    let item: PendingApproval
    var island: IslandState?
    @ObservedObject private var hub = AgentHub.shared
    @FocusState private var focused: Bool

    var body: some View {
        let request = item.request
        let rule = item.proposedRule
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                AgentToolTile(tool: request.agentType.displayName, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(request.agentType.shortName) wants to run")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("\(request.tool) \u{00B7} \(project)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 0)
                Circle().fill(DroppyUI.amber).frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
            Text((AlwaysAllowRule.isShell(request.tool) ? "$ " : "") + request.command)
                .font(NotchType.mono(12.5))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 1)
                }
                .help(request.command)
            HStack(spacing: 6) {
                ChoiceButton(title: "Deny", key: "esc", style: .deny) { hub.decide(item.id, .deny) }
                ChoiceButton(title: "Always", key: "\u{21E7}\u{21B5}", style: .plain, enabled: rule != nil) { hub.decide(item.id, .alwaysAllow) }
                    .help(rule.map { "Always allow \u{201C}\($0.label)\u{201D} in \(project)" } ?? "Not offered for commands that chain, redirect or can do too much")
                ChoiceButton(title: "Allow", key: "\u{21B5}", style: .allow) { hub.decide(item.id, .allow) }
            }
        }
        .padding(13)
        .background(Color(hex: "#15120B"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(DroppyUI.amber.opacity(focused ? 0.7 : 0.28), lineWidth: 1)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down) { press in
            guard focused else { return .ignored }
            switch press.key {
            case .return:
                if press.modifiers.contains(.shift) {
                    if rule != nil { hub.decide(item.id, .alwaysAllow) }
                } else {
                    hub.decide(item.id, .allow)
                }
                return .handled
            case .escape:
                hub.decide(item.id, .deny)
                return .handled
            default:
                return .ignored
            }
        }
        .simultaneousGesture(TapGesture().onEnded {
            island?.makeKey()
            focused = true
        })
        .onChange(of: focused) { _, value in
            island?.isEditingText = value
            island?.lastInteraction = Date()
        }
        .onAppear {
            // Only when the island already has the keyboard (opened by shortcut or click).
            if NSApp.keyWindow is NotchPanel { focused = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(request.agentType.shortName) wants to run \(request.command)")
    }

    private var project: String { URL(fileURLWithPath: item.request.repoPath).lastPathComponent }
}

/// One of the approval card's three equal-width choices.
private struct ChoiceButton: View {
    enum Style { case allow, plain, deny }
    let title: String
    let key: String
    let style: Style
    var enabled = true
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(key).font(.system(size: 10, weight: .medium)).opacity(0.55)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(background.opacity(hovering && enabled ? 0.85 : 1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch style {
        case .allow: AgentInk.onBright
        case .plain: .white.opacity(0.9)
        case .deny: Color(hex: "#FF8A80")
        }
    }

    private var background: Color {
        switch style {
        case .allow: Color(hex: "#34D399")
        case .plain: .white.opacity(0.08)
        case .deny: Color(hex: "#FF8A80").opacity(0.12)
        }
    }
}

func agentDuration(_ interval: TimeInterval, showsSeconds: Bool = true) -> String {
    let total = max(0, Int(interval))
    if total < 60 { return "\(total)s" }
    if total < 3600 { return showsSeconds ? "\(total / 60)m \(total % 60)s" : "\(total / 60)m" }
    if total < 86400 { return "\(total / 3600)h \((total % 3600) / 60)m" }
    return "\(total / 86400)d \((total % 86400) / 3600)h"
}

