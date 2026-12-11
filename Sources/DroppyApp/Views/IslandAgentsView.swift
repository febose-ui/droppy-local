import SwiftUI

/// Every coding agent on this Mac, one row each: the app's icon, the project,
/// a status dot with what it's doing, how long, and the last thing it did.
/// Agents waiting on you come first, with Deny and Approve right in the row.
/// Tapping a row opens its session sheet.
struct IslandAgentsView: View {
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var hub = AgentHub.shared
    @ObservedObject private var hooks = AgentHookCenter.shared
    var island: IslandState?
    @AppStorage(AgentVisibility.key(.antigravity), store: .droppy) private var antigravityEnabled = true
    @State private var hiddenFolders = LapPrivacy.hiddenFolders()
    @State private var showsAntigravity = false
    @State private var antigravityID: String?
    @State private var showsLaunch = false
    /// The row whose session sheet is open.
    @State private var detailRowID: String?
    /// The finished or stuck row being handed to another agent.
    @State private var handOffRowID: String?
    @ObservedObject private var handoffs = AgentHandoffs.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(island: IslandState? = nil, showsLaunch: Bool = false, detailRowID: String? = nil) {
        self.island = island
        _showsLaunch = State(initialValue: showsLaunch)
        _detailRowID = State(initialValue: detailRowID)
    }

    /// A sheet grows out of the list unless Reduce Motion asks for a plain fade.
    private var sheetTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98))
    }

    var body: some View {
        Group {
            if showsAntigravity && antigravityEnabled {
                AntigravityTasksView(hosted: monitor.sessions, hidden: hiddenFolders, initialID: antigravityID) {
                    showsAntigravity = false
                    antigravityID = nil
                }
            } else {
                agentList
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            hiddenFolders = LapPrivacy.hiddenFolders()
            monitor.isPageVisible = true
            hooks.refresh()
        }
        .onDisappear {
            monitor.isPageVisible = false
            island?.isEditingText = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            hiddenFolders = LapPrivacy.hiddenFolders()
        }
        .onChange(of: antigravityEnabled) { _, enabled in
            if !enabled {
                showsAntigravity = false
                antigravityID = nil
            }
        }
    }

    private var agentList: some View {
        // Elapsed labels resolve in minutes: tick every 5s while an agent is
        // actively running/waiting and every 30s when idle to save CPU/battery.
        let hasActiveWork = !hub.pending.isEmpty
            || monitor.sessions.contains(where: \.isWorking)
            || hub.sessions.values.contains(where: { $0.state == .running || $0.state == .waitingApproval })
        let cadence: TimeInterval = hasActiveWork ? 5 : 30
        return TimelineView(.periodic(from: .now, by: cadence)) { context in
            let rows = AgentBoard.rows(sessions: monitor.sessions, hook: hub.sessions, pending: hub.pending, now: context.date)
            let tag = Self.headerTag(rows: rows, pending: hub.pending.count)
            IslandPageTemplate(
                icon: AgentsSymbol.name,
                iconTint: DroppyUI.mint,
                title: L10n.s("Agents"),
                subtitle: "",
                trailingHeader: {
                    HStack(spacing: DroppyUI.Space.s) {
                        if antigravityEnabled { antigravityButton }
                        newButton
                    }
                },
                card: {
                    let covered = showsLaunch || detailRowID != nil || handOffRowID != nil
                    ZStack {
                        list(rows, now: context.date, covered: covered)
                            .opacity(covered ? 0.25 : 1)
                            .allowsHitTesting(!covered)
                        if let row = rows.first(where: { $0.id == detailRowID }) {
                            sheet(for: row, rows: rows, now: context.date)
                                .transition(sheetTransition)
                        }
                        if let row = rows.first(where: { $0.id == handOffRowID }) {
                            AgentLaunchSheet(title: L10n.s("Hand to\u{2026}"), context: L10n.f("From %@ \u{00B7} %@", row.toolName, row.title),
                                             initialTask: handoffTask(for: row), initialFolder: repo(of: row),
                                             excluding: tool(of: row), recentFolders: recentFolders, island: island,
                                             onCancel: { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { handOffRowID = nil } },
                                             onStart: { request in handOff(row, request) })
                                .frame(maxHeight: .infinity, alignment: .top)
                                .transition(sheetTransition)
                        }
                        if showsLaunch {
                            AgentLaunchSheet(title: L10n.s("New agent"), recentFolders: recentFolders, island: island,
                                             onCancel: { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showsLaunch = false } },
                                             onStart: { request in launch(request) })
                                .frame(maxHeight: .infinity, alignment: .top)
                                .transition(sheetTransition)
                        }
                    }
                }
            )
            .orb(OrbMood(AgentBoard.mood(rows)))
            .tag(tag.text, tint: tag.tint)
        }
    }

    private var antigravityButton: some View {
        Button { showsAntigravity = true } label: {
            AgentToolTile(tool: AgentSession.Tool.antigravity.rawValue, size: 22)
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Antigravity tasks"))
        .help(L10n.s("Antigravity tasks"))
    }

    private var newButton: some View {
        Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showsLaunch = true } } label: {
            Label(L10n.s("New"), systemImage: "plus")
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.text.opacity(0.9))
                .lineLimit(1)
                .padding(.horizontal, DroppyUI.Space.m)
                .frame(height: 22)
                .background(DroppyUI.cardRaised, in: Capsule())
                .fixedSize()
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("New agent"))
        .help(L10n.s("Start Claude Code, Codex or OpenCode in a project"))
    }

    /// The header's status tag: "2 RUNNING", "1 NEEDS YOU" or "IDLE".
    static func headerTag(rows: [AgentRowModel], pending: Int) -> (text: String, tint: Color) {
        let waiting = max(pending, rows.filter { $0.state == .waiting }.count)
        if waiting > 0 { return (L10n.f("%lld needs you", waiting), DroppyUI.amber) }
        let running = rows.filter { $0.state == .running }.count
        if running > 0 { return (L10n.f("%lld running", running), AgentDisplayState.running.tint) }
        if rows.contains(where: { $0.state == .stuck || $0.state == .errored }) { return (L10n.s("Needs a look"), AgentDisplayState.stuck.tint) }
        return (rows.isEmpty ? L10n.s("Idle") : L10n.f("%lld idle", rows.count), DroppyUI.textTertiary)
    }

    /// "2 running · 1 waiting", or "Nothing running · 2 finished recently".
    static func subtitle(_ rows: [AgentRowModel]) -> String {
        let count = { (state: AgentDisplayState) in rows.filter { $0.state == state }.count }
        var parts: [String] = []
        if count(.running) > 0 { parts.append(L10n.f("%lld running", count(.running))) }
        if count(.waiting) > 0 { parts.append(L10n.f("%lld waiting", count(.waiting))) }
        if count(.stuck) > 0 { parts.append(L10n.f("%lld stuck", count(.stuck))) }
        if count(.errored) > 0 { parts.append(L10n.f("%lld errored", count(.errored))) }
        if parts.isEmpty { parts.append(rows.isEmpty ? L10n.s("Nothing running") : L10n.s("Nothing running right now")) }
        if count(.done) > 0 { parts.append(L10n.f("%lld finished recently", count(.done))) }
        if count(.observing) > 0 { parts.append(L10n.f("%lld idle", count(.observing))) }
        return parts.joined(separator: " \u{00B7} ")
    }

    // MARK: List

    /// One entry in the list: a section heading or a row (with its waiting
    /// approval, if any). One ForEach for all of them, so a row that moves
    /// from Working to Earlier slides there instead of popping.
    private enum Item: Identifiable {
        case heading(String, count: Int, tint: Color)
        case row(AgentRowModel, approval: PendingApproval?)

        var id: String {
            switch self {
            case .heading(let title, _, _): "heading-\(title)"
            case .row(let row, _): row.id
            }
        }

        /// What the list animates on: order, and which rows hold an approval.
        var key: String {
            switch self {
            case .heading(let title, let count, _): "\(title)\(count)"
            case .row(let row, let approval): "\(row.id)|\(approval?.id ?? "")"
            }
        }
    }

    /// The groups the list falls into, most urgent first. A stuck or failed
    /// agent is not "Working": it gets its own group, so it can't pass for busy.
    enum AgentSection: CaseIterable {
        case needsYou, needsLook, working, earlier

        var title: String {
            switch self {
            case .needsYou: L10n.s("Needs you")
            case .needsLook: L10n.s("Needs a look")
            case .working: L10n.s("Working")
            case .earlier: L10n.s("Earlier")
            }
        }

        var tint: Color {
            switch self {
            case .needsYou: DroppyUI.amber
            case .needsLook: AgentDisplayState.stuck.tint
            case .working, .earlier: DroppyUI.textTertiary
            }
        }

        static func of(_ state: AgentDisplayState) -> AgentSection {
            switch state {
            case .waiting: .needsYou
            case .stuck, .errored: .needsLook
            case .running: .working
            case .done, .observing: .earlier
            }
        }
    }

    /// Each section's rows, in order; empty sections are left out.
    private func items(_ rows: [AgentRowModel]) -> [Item] {
        AgentSection.allCases.flatMap { section -> [Item] in
            let members = rows.filter { AgentSection.of($0.state) == section }
            guard !members.isEmpty else { return [] }
            return [.heading(section.title, count: members.count, tint: section.tint)] + members.map { .row($0, approval: approval(for: $0)) }
        }
    }

    /// The approval this row's agent is waiting on, by its hook or session id.
    private func approval(for row: AgentRowModel) -> PendingApproval? {
        let keys = Set([row.hookID, row.monitor?.nativeSessionID].compactMap { $0?.lowercased() })
        guard !keys.isEmpty else { return nil }
        return hub.pending.first { keys.contains($0.request.agentId.lowercased()) }
    }

    /// `covered` is true while a sheet is open over the list; the rows under it
    /// must not take keys then.
    private func list(_ rows: [AgentRowModel], now: Date, covered: Bool) -> some View {
        let items = items(rows)
        let matched = Set(items.compactMap { item -> String? in
            if case .row(_, let approval) = item { return approval?.id }
            return nil
        })
        // An approval whose agent has no row yet still gets answered here.
        let orphans = hub.pending.filter { !matched.contains($0.id) }
        let firstApproval = items.lazy.compactMap { item -> String? in
            if case .row(_, let approval) = item { return approval?.id }
            return nil
        }.first ?? orphans.first?.id
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                connectPrompt
                if let done = hub.confirmation, now.timeIntervalSince(done.date) < HubConfirmation.shownFor {
                    ConfirmationLine(confirmation: done).transition(.opacity)
                }
                ForEach(orphans) { item in
                    ApprovalCard(item: item, island: island, autoFocus: item.id == firstApproval, covered: covered)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if rows.isEmpty && hub.pending.isEmpty {
                    if monitor.hasCompletedInitialScan {
                        AgentsEmptyState { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showsLaunch = true } }
                            .frame(maxWidth: .infinity)
                            .frame(height: 280)
                            .transition(.opacity)
                    } else {
                        QuietLoadingState(title: L10n.s("Looking for agents…"))
                            .frame(height: 280)
                            .transition(.opacity)
                    }
                }
                ForEach(items) { item in
                    switch item {
                    case .heading(let title, let count, let tint):
                        AgentSectionHeading(
                            title: title,
                            count: count,
                            tint: tint,
                            actionTitle: title == AgentSection.needsYou.title && hub.pending.count > 1 ? L10n.s("Approve all") : nil,
                            onAction: { hub.approveAll() }
                        )
                            .padding(.top, item.id == items.first?.id ? 0 : DroppyUI.Space.xs)
                            .transition(.opacity)
                    case .row(let row, let approval):
                        Group {
                            if let approval {
                                AgentApprovalRow(row: row, item: approval, now: now, island: island,
                                                 autoFocus: approval.id == firstApproval, covered: covered) { openSheet(row) }
                            } else {
                                AgentListRow(row: row, now: now, actions: actions(for: row)) { openSheet(row) }
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity.combined(with: .scale(scale: 0.97))
                        ))
                    }
                }
            }
            .padding(.bottom, DroppyUI.Space.s)
        }
        .bottomScrollFade()
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: items.map(\.key))
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: orphans.map(\.id))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: rows.isEmpty)
    }

    private func openSheet(_ row: AgentRowModel) {
        if antigravityEnabled, let session = row.monitor, session.tool == .antigravity || session.via == .antigravity {
            antigravityID = session.nativeSessionID?.lowercased() ?? session.id
            showsAntigravity = true
        } else {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { detailRowID = row.id }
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
            HStack(spacing: DroppyUI.Space.m) {
                AgentToolTile(tool: agent.displayName, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(status?.installed == true || status?.stale == true ? L10n.f("%@ needs a repair", agent.displayName) : L10n.f("%@ isn't connected", agent.displayName))
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .allowsTightening(true)
                    Text(L10n.s("Approvals show up here once it is"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: DroppyUI.Space.s)
                if hooks.busy == agent {
                    ProgressView().controlSize(.small)
                } else {
                    Button(status?.installed == true || status?.stale == true ? L10n.s("Repair") : L10n.s("Connect")) { hooks.connect(agent) }
                        .buttonStyle(.plain)
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(AgentInk.onBright)
                        .padding(.horizontal, DroppyUI.Space.m)
                        .frame(height: 24)
                        .background(.white.opacity(0.92), in: Capsule())
                        .accessibilityHint(L10n.f("Backs up %@ first; other hooks stay", agent == .claude ? "~/.claude/settings.json" : "~/.codex/hooks.json"))
                        .help(L10n.f("Backs up %@ first; other hooks stay", agent == .claude ? "~/.claude/settings.json" : "~/.codex/hooks.json"))
                }
            }
            .padding(DroppyUI.Space.m)
            .notchSurface()
        }
        if let message = hooks.message, hooks.busy == nil, needs.isEmpty == false || message.contains("connected") {
            Text(message)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Session sheet

    private func sheet(for row: AgentRowModel, rows: [AgentRowModel], now: Date) -> some View {
        AgentSessionSheet(
            row: row,
            session: row.hookID.flatMap { hub.sessions[$0] },
            now: now,
            links: handoffs.links(for: AgentHandoffs.key(for: row), rows: rows, sessions: monitor.sessions),
            canOpenTerminal: pid(of: row).flatMap { AgentTerminalLauncher.ttyName(of: $0) } != nil,
            canJump: row.monitor != nil || pid(of: row) != nil,
            canStop: canStop(row),
            steerReceipt: row.hookID.flatMap { hub.receipts[$0] },
            onClose: { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { detailRowID = nil } },
            onUndo: { checkpoint in if let id = row.hookID { hub.undo(to: checkpoint, agent: id) } },
            onOpenLink: { link in openLink(link, rows: rows) },
            onOpenTerminal: { openTerminal(row) },
            onJump: { jump(to: row) },
            onStop: { stop(row) },
            onSteer: row.hookID.flatMap { id in { text in hub.steer(id, text: text) } },
            onEditingChanged: { editing in island?.isEditingText = editing }
        )
    }

    // MARK: Launch, resume, open terminal, stop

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

    /// The process Stop may interrupt: a terminal agent's own, never a host
    /// app's (a T3 thread's process is T3 itself).
    private func interruptiblePID(of row: AgentRowModel) -> Int32? {
        if let session = row.monitor {
            guard session.via == nil, [.claude, .codex, .gemini, .cursor, .copilot].contains(session.tool) else { return nil }
            return session.processID ?? row.hookID.flatMap { hub.sessions[$0]?.pid }
        }
        return row.hookID.flatMap { hub.sessions[$0]?.pid }
    }

    private func canStop(_ row: AgentRowModel) -> Bool {
        guard [.running, .waiting, .stuck].contains(row.state) else { return false }
        let steerable = row.hookID.flatMap { hub.sessions[$0] }.map { $0.kind.canSteer } ?? false
        return steerable || approval(for: row) != nil || interruptiblePID(of: row) != nil
    }

    /// Its terminal tab to the front (by tty), else its app.
    private func openTerminal(_ row: AgentRowModel) {
        if AgentTerminalLauncher.openTerminal(pid: pid(of: row)) { return }
        jump(to: row)
    }

    /// The app the agent runs in (Terminal, T3 Code, the agent's own app).
    private func jump(to row: AgentRowModel) {
        if let session = row.monitor {
            AgentLauncher.open(session) {}
        } else if let pid = pid(of: row) {
            _ = AgentLauncher.activateOwner(of: pid)
        }
    }

    private func stop(_ row: AgentRowModel) {
        // The approval's own agent id: a row can match its approval by the
        // session's native id while having no hook id of its own.
        let agent = approval(for: row)?.request.agentId ?? row.hookID
        let stopped = hub.stop(agent: agent, pid: interruptiblePID(of: row))
        let name = AgentNames.short(row.viaName ?? row.toolName)
        LiveActivityCenter.shared.announce(stopped ? L10n.f("Stopped %@", name) : L10n.f("Couldn't stop %@", name),
                                           symbol: stopped ? "stop.fill" : "exclamationmark.triangle.fill",
                                           tint: stopped ? DroppyUI.dangerHex : DroppyUI.cautionHex)
        if stopped { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { detailRowID = nil } }
    }

    private func actions(for row: AgentRowModel) -> [AgentRowAction] {
        var actions = [AgentRowAction(symbol: "terminal", title: L10n.s("Open terminal")) { openTerminal(row) }]
        if [.done, .observing, .stuck, .errored].contains(row.state) {
            actions.append(AgentRowAction(symbol: "arrowshape.turn.up.right", title: L10n.s("Hand to\u{2026}")) {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { handOffRowID = row.id }
            })
        }
        if let session = row.monitor, row.state == .done || row.state == .observing, AgentTerminalLauncher.canResume(session) {
            actions.append(AgentRowAction(symbol: "arrow.clockwise", title: L10n.s("Resume")) { resume(session) })
        }
        return actions
    }

    // MARK: Hand to…

    private func repo(of row: AgentRowModel) -> String? {
        row.monitor?.repoPath ?? row.hookID.flatMap { hub.sessions[$0]?.repoPath }
    }

    private func tool(of row: AgentRowModel) -> AgentSession.Tool? {
        if let tool = row.monitor?.tool { return tool }
        return row.hookID.flatMap { hub.sessions[$0]?.kind }.flatMap(\.sessionTool)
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
                hub.noteHandoff(from: hookID, text: L10n.f("Handed to %@ \u{00B7} %@", request.tool.rawValue, AgentHandoffs.firstLine(request.task)))
            }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { handOffRowID = nil }
            LiveActivityCenter.shared.announce(L10n.f("Handed to %@", request.tool.rawValue), symbol: "arrowshape.turn.up.right.fill", tint: DroppyUI.cautionHex)
        case .failure(let error):
            report(error, tool: request.tool)
        }
    }

    /// The other end of a hand-off: its sheet.
    private func openLink(_ link: AgentSessionLink, rows: [AgentRowModel]) {
        guard let id = link.rowID, rows.contains(where: { $0.id == id }) else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { detailRowID = id }
    }

    private func resume(_ session: AgentSession) {
        switch AgentTerminalLauncher.resume(session) {
        case .success: LiveActivityCenter.shared.announce(L10n.f("Resuming %@", session.tool.rawValue), symbol: "arrow.clockwise", tint: DroppyUI.restHex)
        case .failure(let error): report(error, tool: session.tool)
        }
    }

    private func launch(_ request: AgentLaunchRequest) {
        switch AgentTerminalLauncher.start(tool: request.tool, task: request.task, folder: request.folder, ownWorktree: request.ownWorktree) {
        case .success:
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showsLaunch = false }
            LiveActivityCenter.shared.announce(L10n.f("Started %@", request.tool.rawValue), symbol: "play.fill", tint: DroppyUI.restHex)
        case .failure(let error):
            report(error, tool: request.tool)
        }
    }

    private func report(_ error: AgentTerminalLauncher.StartError, tool: AgentSession.Tool) {
        let text: String = switch error {
        case .notInstalled: L10n.f("%@ isn't installed", tool.rawValue)
        case .folderMissing: L10n.s("That folder is gone")
        case .notResumable: L10n.s("Can't resume this one")
        case .couldNotWrite: L10n.s("Couldn't open Terminal")
        case .worktreeFailed: L10n.s("Couldn't make the worktree")
        }
        LiveActivityCenter.shared.announce(text, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.cautionHex)
    }
}

enum AgentInk {
    /// Text on the emerald and amber fills.
    static let onBright = Color.black.opacity(0.85)
}

private enum AgentsSymbol {
    static let name = NotchHUDView.Tab.agents.icon
}

/// The tooltip every row shares: the tool, the project and task (or whichever
/// one exists), and what a click does. Long names that truncate on the row stay
/// readable here.
private func agentRowHelp(_ row: AgentRowModel) -> String {
    let name: String
    if row.hasRealProject, row.hasRealTitle, row.project != row.title {
        name = L10n.f("%@ \u{00B7} %@", row.project, row.title)
    } else if row.hasRealProject {
        name = row.project
    } else if row.hasRealTitle {
        name = row.title
    } else {
        name = L10n.s("no project")
    }
    return L10n.f("%@ \u{00B7} %@ \u{00B7} click for the session", row.toolName, name)
}

extension View {
    /// The look every sheet over the Agents list shares.
    func agentSheetChrome() -> some View {
        padding(DroppyUI.Space.l)
            .background(DroppyUI.panel, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.strokeStrong, lineWidth: 1)
            }
    }
}

// MARK: Empty state

private struct AgentsEmptyState: View {
    let start: () -> Void

    var body: some View {
        VStack(spacing: DroppyUI.Space.l) {
            VStack(spacing: DroppyUI.Space.m) {
                AgentOrb(state: .observing, size: 9, breathes: false)
                    .accessibilityHidden(true)
                Text(L10n.s("No agents running"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(DroppyUI.text.opacity(0.9))
                Button(action: start) {
                    Label(L10n.s("Start an agent"), systemImage: "plus")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(AgentInk.onBright)
                        .padding(.horizontal, DroppyUI.Space.l)
                        .frame(height: 28)
                        .background(.white.opacity(0.92), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Start Claude Code, Codex or OpenCode in a project"))
            }
            // The page keeps its full height even with nothing running, so
            // use the room for a short guide instead of leaving a black void.
            VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
                CapsText(L10n.s("HOW IT WORKS"), tint: DroppyUI.textTertiary, size: 9.5)
                AgentHowToRow(symbol: "terminal", tint: AgentDisplayState.running.tint,
                              title: L10n.s("Start one"), detail: L10n.s("Claude Code, Codex or OpenCode in a folder"))
                AgentHowToRow(symbol: "hand.raised", tint: DroppyUI.amber,
                              title: L10n.s("Approve here"), detail: L10n.s("Commands ask in the notch when one needs you"))
                AgentHowToRow(symbol: "clock.arrow.circlepath", tint: AgentDisplayState.done.tint,
                              title: L10n.s("Follow along"), detail: L10n.s("Live steps and checkpoints live in each session"))
            }
            .padding(DroppyUI.Space.l)
            .frame(maxWidth: 320, alignment: .leading)
            .notchSurface()
        }
    }
}

/// One static line in the empty state's short guide.
private struct AgentHowToRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: DroppyUI.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(detail)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: state)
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

/// A small action in a row's right-click menu.
struct AgentRowAction: Identifiable {
    let symbol: String
    let title: String
    let action: () -> Void
    var id: String { title }
}

/// "Needs you 2": a section's name and how many rows it holds.
private struct AgentSectionHeading: View {
    let title: String
    let count: Int
    let tint: Color
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: DroppyUI.Space.s) {
            Text(title)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .allowsTightening(true)
                .accessibilityAddTraits(.isHeader)
            Text("\(count)")
                .font(DroppyUI.number(9.5, .semibold))
                .foregroundStyle(DroppyUI.textTertiary)
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(DroppyUI.card, in: Capsule())
                .contentTransition(.numericText())
                .fixedSize()
            Spacer(minLength: 0)
            if let actionTitle, let onAction {
                Button(actionTitle, action: onAction)
                    .buttonStyle(.plain)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(AgentInk.onBright)
                    .lineLimit(1)
                    .padding(.horizontal, DroppyUI.Space.s + 2)
                    .frame(height: 18)
                    .background(AgentDisplayState.done.tint, in: Capsule())
                    .fixedSize()
                    .help(actionTitle)
            }
        }
        .padding(.leading, 2)
    }
}

/// The agent's app icon; a host app (T3 Code) rides as a badge on it.
struct AgentRowIcon: View {
    let row: AgentRowModel
    var size: CGFloat = 28

    var body: some View {
        AgentToolTile(tool: row.viaName ?? row.toolName, size: size)
            .overlay(alignment: .bottomTrailing) {
                if row.viaName != nil {
                    AgentToolTile(tool: row.toolName, size: size * 0.46)
                        .background(.black, in: RoundedRectangle(cornerRadius: 4, style: .continuous).inset(by: -1.5))
                        .offset(x: 4, y: 4)
                }
            }
            .help(row.viaName.map { L10n.f("%@ in %@", $0, row.toolName) } ?? row.toolName)
    }
}

/// What every row shows, in three fixed lines so nothing jumps: the project
/// and how long; the status dot and what it's doing; the last thing it did.
struct AgentRowSummary: View {
    let row: AgentRowModel
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let quiet = row.state == .done || row.state == .observing
        let status = AgentListRow.status(row)
        let last = row.caption(now: now)
        let elapsed = agentShortElapsed(now.timeIntervalSince(row.since), finished: quiet)
        HStack(alignment: .top, spacing: DroppyUI.Space.m) {
            AgentRowIcon(row: row)
                .opacity(quiet ? 0.8 : 1)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: DroppyUI.Space.s) {
                    Text(row.headline)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text.opacity(quiet ? 0.7 : 1))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                        .help(row.headline)
                    Spacer(minLength: DroppyUI.Space.s)
                    Text(elapsed)
                        .font(DroppyUI.number(11, .medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .fixedSize()
                }
                HStack(spacing: DroppyUI.Space.xs) {
                    AgentOrb(state: row.state, size: 6)
                        .frame(width: 12, height: 12)
                        .padding(.leading, -3)
                        .accessibilityHidden(true)
                    Text(status)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(row.state.tint.opacity(quiet ? 0.85 : 1))
                        .lineLimit(1)
                        .allowsTightening(true)
                        .contentTransition(.opacity)
                        .help(status)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: status)
                Text(last)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .allowsTightening(true)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: last)
                    .help(last)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@, %@, %@. %@", row.toolName, row.headline, status, last))
        .accessibilityValue(elapsed)
        .accessibilityHint(L10n.s("Open session"))
    }
}

/// One session as a soft card. Clicking opens its session sheet; the
/// right-click menu has Open terminal, Hand to… and Resume.
struct AgentListRow: View {
    let row: AgentRowModel
    let now: Date
    var actions: [AgentRowAction] = []
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let quiet = row.state == .done || row.state == .observing
        Button(action: open) {
            AgentRowSummary(row: row, now: now)
                .padding(DroppyUI.Space.m)
                .notchSurface(tint: row.state.tint, highlighted: hovering)
                .overlay(alignment: .leading) {
                    if !quiet {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(row.state.tint)
                            .frame(width: 2.5, height: 26)
                            .shadow(color: row.state.tint.opacity(0.5), radius: 4)
                            .padding(.leading, 3)
                    }
                }
                .overlay {
                    if row.state == .errored {
                        RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                            .strokeBorder(DroppyUI.test.opacity(0.38), lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
        .contextMenu {
            Button(L10n.s("Open session"), action: open)
            if !actions.isEmpty { Divider() }
            ForEach(actions) { item in Button(item.title, action: item.action) }
        }
        // The row-level actions the right-click menu offers, for VoiceOver and
        // the keyboard rotor, so they don't depend on a pointer.
        .accessibilityActions {
            ForEach(actions) { item in Button(item.title, action: item.action) }
        }
        .help(agentRowHelp(row))
    }

    /// The row's short status, the state's word first where it matters:
    /// "Thinking", "Editing 3 files", "Waiting for you", "Stuck · quiet for
    /// 12m", "Failed", "Done".
    static func status(_ row: AgentRowModel) -> String {
        let detail = row.detail?.trimmingCharacters(in: .whitespaces)
        let said = (detail?.isEmpty ?? true) ? nil : detail
        switch row.state {
        case .waiting:
            return L10n.s("Waiting for you")
        case .running:
            guard let said else { return L10n.s("Thinking") }
            if row.filesEdited > 1, said.lowercased().hasPrefix("editing") { return L10n.f("Editing %lld files", row.filesEdited) }
            return capitalizedFirst(said)
        case .stuck:
            return said.map { L10n.f("Stuck \u{00B7} %@", $0) } ?? L10n.s("Stuck")
        case .errored:
            return said.map { L10n.f("Failed \u{00B7} %@", $0) } ?? L10n.s("Failed")
        case .done:
            return said == "stopped" ? L10n.s("Stopped") : L10n.s("Done")
        case .observing:
            return L10n.s("Idle")
        }
    }

    /// "Running a command", "Editing checkout.ts", "Waiting for you", "Done":
    /// the state's word only when the detail doesn't already say it.
    static func doing(_ row: AgentRowModel) -> String {
        if row.state == .waiting {
            guard let detail = row.detail, !detail.isEmpty else { return L10n.s("Waiting for you") }
            return capitalizedFirst(detail)
        }
        guard let detail = row.detail?.trimmingCharacters(in: .whitespaces), !detail.isEmpty,
              row.state == .running || row.state == .stuck || row.state == .errored
        else { return row.state == .observing ? L10n.s("Idle") : row.state.label }
        if row.state == .running { return capitalizedFirst(detail) }
        return L10n.f("%@ \u{00B7} %@", row.state.label, detail)
    }

    private static func capitalizedFirst(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// A row whose agent is waiting on you: the row itself, softly lit amber, the
/// command it wants to run, and Deny / Approve. Return approves, Esc denies,
/// Shift-Return always allows (also in the right-click menu), once the row
/// has been clicked, so an arriving request never takes the terminal's typing.
struct AgentApprovalRow: View {
    let row: AgentRowModel
    let item: PendingApproval
    let now: Date
    var island: IslandState?
    var autoFocus = true
    /// A sheet is open over the list: this row must not answer keys.
    var covered = false
    let open: () -> Void
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        let request = item.request
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            Button(action: open) {
                AgentRowSummary(row: row, now: now).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(agentRowHelp(row))
            ApprovalCommand(request: request)
            ApprovalChoices(item: item)
        }
        .padding(DroppyUI.Space.m)
        .modifier(ApprovalSurface())
        .modifier(ApprovalKeys(item: item, island: island, autoFocus: autoFocus, covered: covered))
        .contextMenu {
            Button(L10n.s("Open session"), action: open)
            if let rule = item.proposedRule {
                Button(L10n.f("Always allow \u{201C}%@\u{201D}", rule.label)) { hub.decide(item.id, .alwaysAllow) }
            }
        }
    }
}

/// The softly lit pane an approval sits on, shared by the row and an orphaned
/// card so both read as the same request.
private struct ApprovalSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.background {
            ZStack {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .fill(DroppyUI.Palette.deepCardSurface)
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .fill(LinearGradient(colors: [DroppyUI.amber.opacity(0.09), .clear],
                                         startPoint: .top, endPoint: .bottom))
            }
        }
    }
}

/// "$ psql production -f migrate.sql" in an inset block.
private struct ApprovalCommand: View {
    let request: ApprovalRequest

    var body: some View {
        let shell = AlwaysAllowRule.isShell(request.tool)
        Text((shell ? "$ " : "\(request.tool) \u{00B7} ") + request.command)
            .font(NotchType.mono(11.5))
            .foregroundStyle(DroppyUI.text.opacity(0.92))
            .lineLimit(2)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.vertical, DroppyUI.Space.s + 1)
            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous).strokeBorder(DroppyUI.stroke, lineWidth: 1)
            }
            .accessibilityLabel(L10n.f("Wants to run %@", request.command))
            .help(request.command)
    }
}

/// Deny, Always (when a safe rule exists), and Approve.
private struct ApprovalChoices: View {
    let item: PendingApproval
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        // Once the hub has answered, the item leaves `pending`; keep the buttons
        // from taking a second click while the row fades out.
        let live = hub.pending.contains { $0.id == item.id }
        HStack(spacing: DroppyUI.Space.s) {
            ChoiceButton(title: L10n.s("Deny"), key: "esc", style: .deny, enabled: live) { hub.decide(item.id, .deny) }
            if let rule = item.proposedRule {
                ChoiceButton(title: L10n.s("Always"), key: "\u{21E7}\u{21B5}", style: .always, enabled: live) { hub.decide(item.id, .alwaysAllow) }
                    .help(L10n.f("Always allow \u{201C}%@\u{201D} in this repo", rule.label))
            }
            ChoiceButton(title: L10n.s("Approve"), key: "\u{21B5}", style: .allow, enabled: live) { hub.decide(item.id, .allow) }
        }
    }
}

/// What an approval's keys do. Return approves, Shift-Return always allows
/// (only when there is a rule to allow), Esc denies. A key does nothing unless
/// the row has focus and no sheet covers the list, so Esc meant to close a
/// sheet never denies a command waiting behind it.
enum ApprovalKeyPolicy {
    enum Decision: Equatable { case allow, alwaysAllow, deny }

    static func decision(for key: KeyEquivalent, shift: Bool, hasRule: Bool, focused: Bool, covered: Bool) -> Decision? {
        guard focused, !covered else { return nil }
        switch key {
        case .return:
            if shift { return hasRule ? .alwaysAllow : nil }
            return .allow
        case .escape:
            return .deny
        default:
            return nil
        }
    }
}

/// Keys for an approval (Return, Shift-Return, Esc) once it has focus, and
/// the amber edge that shows it has.
private struct ApprovalKeys: ViewModifier {
    let item: PendingApproval
    var island: IslandState?
    var autoFocus: Bool
    var covered = false
    @ObservedObject private var hub = AgentHub.shared
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(DroppyUI.amber.opacity(focused ? 0.7 : 0.3), lineWidth: 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(phases: .down) { press in
                guard let decision = ApprovalKeyPolicy.decision(
                    for: press.key, shift: press.modifiers.contains(.shift), hasRule: item.proposedRule != nil,
                    focused: focused, covered: covered
                ) else { return .ignored }
                switch decision {
                case .allow: hub.decide(item.id, .allow)
                case .alwaysAllow: hub.decide(item.id, .alwaysAllow)
                case .deny: hub.decide(item.id, .deny)
                }
                return .handled
            }
            // A sheet opening over the list gives up the focus, so its keys
            // go to the sheet, not to a command the person can't see.
            .onChange(of: covered) { _, isCovered in
                if isCovered { focused = false }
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
                if autoFocus, NSApp.keyWindow is NotchPanel { focused = true }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.f("%@ wants to run %@", item.request.agentType.shortName, item.request.command))
    }
}

private struct ConfirmationLine: View {
    let confirmation: HubConfirmation

    var body: some View {
        let tint = AgentDisplayState.done.tint
        HStack(spacing: DroppyUI.Space.s) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
            Text(confirmation.text)
                .font(DroppyUI.bodyFont(.medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 26)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        .help(confirmation.text)
    }
}

// MARK: Approval card

/// An approval whose agent has no row yet: "Codex wants to run", the command,
/// and Deny / Approve, with the same keys as a row.
struct ApprovalCard: View {
    let item: PendingApproval
    var island: IslandState?
    var autoFocus = true
    var covered = false

    var body: some View {
        let request = item.request
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(spacing: DroppyUI.Space.m) {
                AgentToolTile(tool: request.agentType.displayName, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.f("%@ wants to run", request.agentType.shortName))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .allowsTightening(true)
                    Text(URL(fileURLWithPath: request.repoPath).lastPathComponent)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(request.repoPath)
                }
                Spacer(minLength: 0)
                AgentOrb(state: .waiting, size: 6)
                    .accessibilityHidden(true)
            }
            ApprovalCommand(request: request)
            ApprovalChoices(item: item)
        }
        .padding(DroppyUI.Space.m)
        .modifier(ApprovalSurface())
        .modifier(ApprovalKeys(item: item, island: island, autoFocus: autoFocus, covered: covered))
    }
}

/// One of an approval's equal-width choices.
private struct ChoiceButton: View {
    enum Style { case allow, always, deny }
    let title: String
    let key: String
    let style: Style
    var enabled = true
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: DroppyUI.Space.xs + 1) {
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                // A small keycap, drawn once so the hint reads as a key and
                // never wraps or changes the button's height.
                Text(key)
                    .font(NotchType.caps(9.5))
                    .opacity(0.62)
                    .padding(.horizontal, 3)
                    .frame(minWidth: 14, minHeight: 14)
                    .background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(background.opacity(hovering ? 0.85 : 1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityLabel(spokenLabel)
        .accessibilityHint(spokenHint)
        .help(spokenHint)
    }

    /// The keycap is decorative; VoiceOver gets the action and what it does.
    private var spokenLabel: String {
        switch style {
        case .allow: return L10n.s("Approve")
        case .always: return L10n.s("Always allow")
        case .deny: return L10n.s("Deny")
        }
    }

    private var spokenHint: String {
        switch style {
        case .allow: return L10n.s("Allow this command")
        case .always: return L10n.s("Always allow this command in this project")
        case .deny: return L10n.s("Refuse this command")
        }
    }

    private var foreground: Color {
        switch style {
        case .allow: AgentInk.onBright
        case .always: DroppyUI.text.opacity(0.92)
        case .deny: DroppyUI.test
        }
    }

    private var background: Color {
        switch style {
        case .allow: AgentDisplayState.done.tint
        case .always: DroppyUI.cardRaised
        case .deny: DroppyUI.test.opacity(0.14)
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

/// A row's time: "<1m", "4m", "1h 5m", "2d" while working; "4m ago" once it
/// finished. Minutes only, so the text changes at most once a minute.
func agentShortElapsed(_ interval: TimeInterval, finished: Bool) -> String {
    let total = max(0, Int(interval))
    if total < 60 { return finished ? L10n.s("just now") : "<1m" }
    let text = total < 3600 ? "\(total / 60)m"
        : total < 86400 ? "\(total / 3600)h \((total % 3600) / 60)m"
        : "\(total / 86400)d"
    return finished ? L10n.f("%@ ago", text) : text
}
