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

    /// Whether the agent's command-line tool is on this Mac at all.
    static func cliInstalled(_ agent: AgentHookInstaller.Agent, home: URL = AppRuntime.home,
                             exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> Bool {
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
        Task.detached(priority: .utility) {
            var installer = AgentHookInstaller.live
            installer.isListening = { listening }
            var result: [AgentHookInstaller.Agent: AgentHookInstaller.Status] = [:]
            for agent in AgentHookInstaller.Agent.allCases { result[agent] = installer.status(agent) }
            let found = result
            await MainActor.run { self.statuses = found }
        }
    }

    func connect(_ agent: AgentHookInstaller.Agent) { run(agent, connecting: true) }
    func disconnect(_ agent: AgentHookInstaller.Agent) { run(agent, connecting: false) }

    private func run(_ agent: AgentHookInstaller.Agent, connecting: Bool) {
        guard busy == nil, !AppRuntime.isIsolated else { return }
        busy = agent
        message = nil
        Task.detached(priority: .userInitiated) {
            let installer = AgentHookInstaller.live
            let text: String
            do {
                if connecting {
                    let report = try installer.connect(agent)
                    let backup = report.backup.map { " Backup: \(($0.path as NSString).abbreviatingWithTildeInPath)." } ?? ""
                    let trust = report.trustRecorded == false ? " Codex didn't confirm trust; open Codex's hooks screen to trust it." : ""
                    text = "\(agent.displayName) connected.\(backup)\(trust) New sessions use it; running ones need a restart."
                } else {
                    let report = try installer.disconnect(agent)
                    text = report.restoredBackup
                        ? "\(agent.displayName) disconnected: the backup from before Connect was put back."
                        : "\(agent.displayName) disconnected: Droppy's entries were removed and everything else kept."
                }
            } catch AgentHookInstaller.Failure.unreadableConfig(let path) {
                text = "Couldn't read \((path as NSString).abbreviatingWithTildeInPath), so it was left alone."
            } catch AgentHookInstaller.Failure.noHookSource {
                text = "This copy of Droppy doesn't include the hook. Reinstall it from the repo."
            } catch {
                text = "Couldn't change \(agent.displayName)'s settings: \(error.localizedDescription)"
            }
            await MainActor.run {
                self.busy = nil
                self.message = text
                self.refresh(force: true)
            }
        }
    }
}
