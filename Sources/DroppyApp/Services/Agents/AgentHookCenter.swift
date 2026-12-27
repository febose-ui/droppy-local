import Combine
import Foundation

/// Hook status for the UI: worked out off the main thread (asking Codex about
/// trust starts its app server), then published.
@MainActor
final class AgentHookCenter: ObservableObject {
    static let shared = AgentHookCenter()

    @Published private(set) var statuses: [AgentHookInstaller.Agent: AgentHookInstaller.Status] = [:]
    @Published private(set) var busy: AgentHookInstaller.Agent?
    @Published private(set) var message: String?
    private var lastRefresh: Date?
    private var refreshGeneration: UInt64 = 0
    private var refreshTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?

    /// Whether the agent's command-line tool is on this Mac at all.
    static func cliInstalled(_ agent: AgentHookInstaller.Agent, home: URL = AppRuntime.home) -> Bool {
        AgentTerminalLauncher.cliPath(for: agent == .claude ? .claude : .codex, home: home) != nil
    }

    static func cliInstalled(_ agent: AgentHookInstaller.Agent, home: URL = AppRuntime.home,
                             exists: (String) -> Bool) -> Bool {
        AgentTerminalLauncher.cliPath(for: agent == .claude ? .claude : .codex, home: home, exists: exists) != nil
    }

    private var previewMode = false

    /// Fixed statuses for snapshots.
    func seedForPreview(_ statuses: [AgentHookInstaller.Agent: AgentHookInstaller.Status], message: String? = nil) {
        previewMode = true
        self.statuses = statuses
        self.message = message
    }

    func refresh(force: Bool = false) {
        guard !AppRuntime.isIsolated, !previewMode else { return }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 30 { return }
        lastRefresh = Date()
        let listening = AgentHub.shared.isListening
        refreshTask?.cancel()
        refreshGeneration &+= 1
        let generation = refreshGeneration
        refreshTask = Task { [weak self] in
            let found = await StructuredOffMain.immediate(priority: .utility) {
                var installer = AgentHookInstaller.live
                installer.isListening = { listening }
                var result: [AgentHookInstaller.Agent: AgentHookInstaller.Status] = [:]
                for agent in AgentHookInstaller.Agent.allCases { result[agent] = installer.status(agent) }
                return result
            }
            guard let self, !Task.isCancelled else { return }
            self.applyRefresh(found, generation: generation)
        }
    }

    private func applyRefresh(_ found: [AgentHookInstaller.Agent: AgentHookInstaller.Status], generation: UInt64) {
        guard generation == refreshGeneration else { return }
        statuses = found
        refreshTask = nil
    }

    private func finishAction(_ text: String) {
        busy = nil
        actionTask = nil
        message = text
        refresh(force: true)
    }

    /// Cancellation seam used by owner-close tests and by any future closeable
    /// surface: the shared production center is app-lifetime, but its work is
    /// still explicitly owned rather than detached.
    func cancelPendingWork() {
        refreshTask?.cancel()
        actionTask?.cancel()
        refreshTask = nil
        actionTask = nil
        busy = nil
    }

    func connect(_ agent: AgentHookInstaller.Agent) { run(agent, connecting: true) }
    func disconnect(_ agent: AgentHookInstaller.Agent) { run(agent, connecting: false) }

    private func run(_ agent: AgentHookInstaller.Agent, connecting: Bool) {
        guard busy == nil, !AppRuntime.isIsolated else { return }
        busy = agent
        message = nil
        actionTask = Task { [weak self] in
            let text = await StructuredOffMain.immediate(priority: .userInitiated) {
                let installer = AgentHookInstaller.live
                do {
                    if connecting {
                        let report = try installer.connect(agent)
                        let backup = report.backup.map { " Backup: \(($0.path as NSString).abbreviatingWithTildeInPath)." } ?? ""
                        let trust = report.trustRecorded == false ? " Codex didn't confirm trust; open Codex's hooks screen to trust it." : ""
                        return "\(agent.displayName) connected.\(backup)\(trust) New sessions use it; running ones need a restart."
                    }
                    let report = try installer.disconnect(agent)
                    return report.restoredBackup
                        ? "\(agent.displayName) disconnected: the backup from before Connect was put back."
                        : "\(agent.displayName) disconnected: Droppy's entries were removed and everything else kept."
                } catch AgentHookInstaller.Failure.unreadableConfig(let path) {
                    return "Couldn't read \((path as NSString).abbreviatingWithTildeInPath), so it was left alone."
                } catch AgentHookInstaller.Failure.noHookSource {
                    return "This copy of Droppy doesn't include the hook. Reinstall it from the repo."
                } catch {
                    return "Couldn't change \(agent.displayName)'s settings: \(error.localizedDescription)"
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.finishAction(text)
        }
    }
}
