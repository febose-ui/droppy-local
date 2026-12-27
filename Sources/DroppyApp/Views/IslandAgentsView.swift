import SwiftUI

/// Every coding agent on this Mac, one row each: the app's icon, the project,
/// a status dot with what it's doing, how long, and the last thing it did.
/// Agents waiting on you come first, with Deny and Approve right in the row.
/// Tapping a row opens its session sheet.
struct IslandAgentsView: View {
    @ObservedObject var monitor = AgentMonitor.shared
    @ObservedObject var hub = AgentHub.shared
    @ObservedObject var hooks = AgentHookCenter.shared
    var island: IslandState?
    @AppStorage(AgentVisibility.key(.antigravity), store: .droppy) var antigravityEnabled = true
    @State var hiddenFolders = LapPrivacy.hiddenFolders()
    @State var showsAntigravity = false
    @State var antigravityID: String?
    @State var showsLaunch = false
    /// The row whose session sheet is open.
    @State var detailRowID: String?
    /// The finished or stuck row being handed to another agent.
    @State var handOffRowID: String?
    @ObservedObject var handoffs = AgentHandoffs.shared
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.snapshotNow) private var snapshotNow

    init(island: IslandState? = nil, showsLaunch: Bool = false, detailRowID: String? = nil) {
        self.island = island
        _showsLaunch = State(initialValue: showsLaunch)
        _detailRowID = State(initialValue: detailRowID)
    }

    /// A sheet grows out of the list unless Reduce Motion asks for a plain fade.
    var sheetTransition: AnyTransition {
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
            let next = LapPrivacy.hiddenFolders()
            if next != hiddenFolders { hiddenFolders = next }
        }
        .onChange(of: antigravityEnabled) { _, enabled in
            if !enabled {
                showsAntigravity = false
                antigravityID = nil
            }
        }
    }

    var agentList: some View {
        // Elapsed labels resolve in minutes: tick every 5s while an agent is
        // actively running/waiting and every 30s when idle to save CPU/battery.
        let hasActiveWork = !hub.pending.isEmpty
            || monitor.sessions.contains(where: \.isWorking)
            || hub.sessions.values.contains(where: { $0.state == .running || $0.state == .waitingApproval })
        let cadence: TimeInterval = hasActiveWork ? 5 : 30
        return TimelineView(.periodic(from: .now, by: cadence)) { context in
            let now = snapshotNow ?? context.date
            let rows = AgentBoard.rows(sessions: monitor.sessions, hook: hub.sessions, pending: hub.pending, now: now)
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
                        list(rows, now: now, covered: covered)
                            .opacity(covered ? 0.25 : 1)
                            .allowsHitTesting(!covered)
                        if let row = rows.first(where: { $0.id == detailRowID }) {
                            sheet(for: row, rows: rows, now: now)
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

    var antigravityButton: some View {
        Button { showsAntigravity = true } label: {
            AgentToolTile(tool: AgentSession.Tool.antigravity.rawValue, size: 22)
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Antigravity tasks"))
        .help(L10n.s("Antigravity tasks"))
    }

    var newButton: some View {
        Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showsLaunch = true } } label: {
            Label(L10n.s("New"), systemImage: "plus")
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.text.opacity(0.94))
                .lineLimit(1)
                .padding(.horizontal, DroppyUI.Space.m)
                .frame(height: 22)
                .liquidGlassPill(in: Capsule(style: .continuous), interactive: true, darkVeil: 0.16)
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
    enum Item: Identifiable {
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
    func items(_ rows: [AgentRowModel]) -> [Item] {
        AgentSection.allCases.flatMap { section -> [Item] in
            let members = rows.filter { AgentSection.of($0.state) == section }
            guard !members.isEmpty else { return [] }
            return [.heading(section.title, count: members.count, tint: section.tint)] + members.map { .row($0, approval: approval(for: $0)) }
        }
    }

    /// The approval this row's agent is waiting on, by its hook or session id.
    func approval(for row: AgentRowModel) -> PendingApproval? {
        let keys = Set([row.hookID, row.monitor?.nativeSessionID].compactMap { $0?.lowercased() })
        guard !keys.isEmpty else { return nil }
        return hub.pending.first { keys.contains($0.request.agentId.lowercased()) }
    }

    /// `covered` is true while a sheet is open over the list; the rows under it
    /// must not take keys then.
    func list(_ rows: [AgentRowModel], now: Date, covered: Bool) -> some View {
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
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
                if rows.isEmpty && hub.pending.isEmpty {
                    if monitor.hasCompletedInitialScan {
                        AgentsEmptyState { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showsLaunch = true } }
                            .frame(maxWidth: .infinity)
                            .frame(height: AgentsEmptyStateLayout.frameHeight(scale: DroppyUI.typeScale))
                            .transition(.opacity)
                    } else {
                        QuietLoadingState(title: L10n.s("Looking for agents…"))
                            .frame(height: AgentsEmptyStateLayout.frameHeight(scale: DroppyUI.typeScale))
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
                        .transition(reduceMotion ? .opacity : .asymmetric(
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

    func openSheet(_ row: AgentRowModel) {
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
    var connectPrompt: some View {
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

    func sheet(for row: AgentRowModel, rows: [AgentRowModel], now: Date) -> some View {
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

}
