import SwiftUI

/// IslandAgentsView — the verbs that act on the world: launch, resume, open
/// terminal, stop, hand off. Split from the page; same struct, nothing here
/// is visible outside the module.
extension IslandAgentsView {
    // MARK: Launch, resume, open terminal, stop

    /// Where agents have worked lately, newest first: the folder menu's shortcuts.
    var recentFolders: [String] {
        var seen = Set<String>()
        let paths = monitor.sessions.sorted { $0.statusSince > $1.statusSince }.compactMap(\.repoPath)
            + hub.sessions.values.sorted { $0.lastEventAt > $1.lastEventAt }.map(\.repoPath)
        return paths.filter { seen.insert($0).inserted && AgentTerminalLauncher.isFolder(URL(fileURLWithPath: $0)) }.prefix(6).map { $0 }
    }

    /// The agent's own process: the monitor's record, else the hook's.
    func pid(of row: AgentRowModel) -> Int32? {
        row.monitor?.processID ?? row.hookID.flatMap { hub.sessions[$0]?.pid }
    }

    /// The process Stop may interrupt: a terminal agent's own, never a host
    /// app's (a T3 thread's process is T3 itself).
    func interruptiblePID(of row: AgentRowModel) -> Int32? {
        if let session = row.monitor {
            guard session.via == nil, [.claude, .codex, .gemini, .cursor, .copilot].contains(session.tool) else { return nil }
            return session.processID ?? row.hookID.flatMap { hub.sessions[$0]?.pid }
        }
        return row.hookID.flatMap { hub.sessions[$0]?.pid }
    }

    func canStop(_ row: AgentRowModel) -> Bool {
        guard [.running, .waiting, .stuck].contains(row.state) else { return false }
        let steerable = row.hookID.flatMap { hub.sessions[$0] }.map { $0.kind.canSteer } ?? false
        return steerable || approval(for: row) != nil || interruptiblePID(of: row) != nil
    }

    /// Its terminal tab to the front (by tty), else its app.
    func openTerminal(_ row: AgentRowModel) {
        if AgentTerminalLauncher.openTerminal(pid: pid(of: row)) { return }
        jump(to: row)
    }

    /// The app the agent runs in (Terminal, T3 Code, the agent's own app).
    func jump(to row: AgentRowModel) {
        if let session = row.monitor {
            AgentLauncher.open(session) {}
        } else if let pid = pid(of: row) {
            _ = AgentLauncher.activateOwner(of: pid)
        }
    }

    func stop(_ row: AgentRowModel) {
        // The approval's own agent id: a row can match its approval by the
        // session's native id while having no hook id of its own.
        let agent = approval(for: row)?.request.agentId ?? row.hookID
        let stopped = hub.stop(agent: agent, pid: interruptiblePID(of: row))
        let name = AgentNames.short(row.viaName ?? row.toolName)
        LiveActivityCenter.shared.announce(stopped ? L10n.f("Stopped %@", name) : L10n.f("Couldn't stop %@", name),
                                           symbol: stopped ? "stop.fill" : "exclamationmark.triangle.fill",
                                           tint: stopped ? DroppyUI.dangerHex : DroppyUI.cautionHex)
        if stopped { withAnimation(quickMotion) { detailRowID = nil } }
    }

    func actions(for row: AgentRowModel) -> [AgentRowAction] {
        var actions = [AgentRowAction(symbol: "terminal", title: L10n.s("Open terminal")) { openTerminal(row) }]
        if [.done, .observing, .stuck, .errored].contains(row.state) {
            actions.append(AgentRowAction(symbol: "arrowshape.turn.up.right", title: L10n.s("Hand to\u{2026}")) {
                withAnimation(quickMotion) { handOffRowID = row.id }
            })
        }
        if let session = row.monitor, row.state == .done || row.state == .observing, AgentTerminalLauncher.canResume(session) {
            actions.append(AgentRowAction(symbol: "arrow.clockwise", title: L10n.s("Resume")) { resume(session) })
        }
        return actions
    }

    // MARK: Hand to…

    func repo(of row: AgentRowModel) -> String? {
        row.monitor?.repoPath ?? row.hookID.flatMap { hub.sessions[$0]?.repoPath }
    }

    func tool(of row: AgentRowModel) -> AgentSession.Tool? {
        if let tool = row.monitor?.tool { return tool }
        return row.hookID.flatMap { hub.sessions[$0]?.kind }.flatMap(\.sessionTool)
    }

    /// The original task, what it did and what it changed, ready to edit.
    func handoffTask(for row: AgentRowModel) -> String {
        let session = row.hookID.flatMap { hub.sessions[$0] }
        return AgentHandoffs.task(fromTool: row.toolName, project: row.project, task: session?.task ?? row.title,
                                  steps: session?.steps ?? [], changedFiles: AgentHandoffs.changedFiles(repo: repo(of: row), edited: session?.editedFiles ?? []))
    }

    func handOff(_ row: AgentRowModel, _ request: AgentLaunchRequest) {
        switch AgentTerminalLauncher.start(tool: request.tool, task: request.task, folder: request.folder, ownWorktree: request.ownWorktree) {
        case .success(let launch):
            if let key = AgentHandoffs.key(for: row) {
                handoffs.add(AgentHandoff(id: UUID().uuidString, fromKey: key, fromTool: row.toolName, launch: launch, task: request.task))
            }
            if let hookID = row.hookID {
                hub.noteHandoff(from: hookID, text: L10n.f("Handed to %@ \u{00B7} %@", request.tool.rawValue, AgentHandoffs.firstLine(request.task)))
            }
            withAnimation(quickMotion) { handOffRowID = nil }
            LiveActivityCenter.shared.announce(L10n.f("Handed to %@", request.tool.rawValue), symbol: "arrowshape.turn.up.right.fill", tint: DroppyUI.cautionHex)
        case .failure(let error):
            report(error, tool: request.tool)
        }
    }

    /// The other end of a hand-off: its sheet.
    func openLink(_ link: AgentSessionLink, rows: [AgentRowModel]) {
        guard let id = link.rowID, rows.contains(where: { $0.id == id }) else { return }
        withAnimation(quickMotion) { detailRowID = id }
    }

    func resume(_ session: AgentSession) {
        switch AgentTerminalLauncher.resume(session) {
        case .success: LiveActivityCenter.shared.announce(L10n.f("Resuming %@", session.tool.rawValue), symbol: "arrow.clockwise", tint: DroppyUI.activityHex)
        case .failure(let error): report(error, tool: session.tool)
        }
    }

    func launch(_ request: AgentLaunchRequest) {
        switch AgentTerminalLauncher.start(tool: request.tool, task: request.task, folder: request.folder, ownWorktree: request.ownWorktree) {
        case .success:
            withAnimation(quickMotion) { showsLaunch = false }
            LiveActivityCenter.shared.announce(L10n.f("Started %@", request.tool.rawValue), symbol: "play.fill", tint: DroppyUI.activityHex)
        case .failure(let error):
            report(error, tool: request.tool)
        }
    }

    func report(_ error: AgentTerminalLauncher.StartError, tool: AgentSession.Tool) {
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
