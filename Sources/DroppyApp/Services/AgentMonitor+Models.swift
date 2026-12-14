import Darwin
import Foundation

/// One coding agent on this Mac, as its own records describe it.
struct AgentSession: Identifiable, Equatable, Sendable {
    enum Tool: String, Sendable, CaseIterable {
        case claude = "Claude Code"
        case codex = "Codex"
        case t3 = "T3 Code"
        case grok = "Grok Bot"
        case gemini = "Gemini CLI"
        case cursor = "Cursor Agent"
        case copilot = "Copilot CLI"
        case opencode = "OpenCode"
        case antigravity = "Antigravity"
        case devin = "Devin"

        /// Seen from outside only: no hook, so no approve or steer.
        var isObserveOnly: Bool { [.gemini, .cursor, .copilot, .opencode, .antigravity, .devin].contains(self) }

        var idPrefix: String {
            switch self {
            case .claude: "claude"
            case .codex: "codex"
            case .t3: "t3"
            case .grok: "grok"
            case .gemini: "gemini"
            case .cursor: "cursor"
            case .copilot: "copilot"
            case .opencode: "opencode"
            case .antigravity: "antigravity"
            case .devin: "devin"
            }
        }
    }

    let id: String
    let tool: Tool
    let project: String
    /// The latest thing it was asked to do.
    let task: String
    /// What it's doing this moment. Only known while working.
    let activity: String?
    let isWorking: Bool
    let startedAt: Date
    /// When it last started working, or last went idle.
    let statusSince: Date
    var nativeSessionID: String? = nil
    var processID: Int32? = nil
    /// Its last run ended in failure (T3 Code records this).
    var failed: Bool = false
    /// Its last run was interrupted or cancelled rather than finished.
    var stopped: Bool = false
    /// The folder it works in, when its record says.
    var repoPath: String? = nil
    /// The agent doing the work when another app hosts it: T3 Code runs
    /// Claude, Codex, OpenCode or Antigravity underneath.
    var via: Tool? = nil
    /// Its host is waiting on you: "needs your approval", "has a question".
    var waitingFor: String? = nil
    /// When it last did anything (a step, a reply), for telling stuck from busy.
    var lastActivityAt: Date? = nil
    /// Its current turn is a command that is still running. No hook events or
    /// transcript updates arrive while it runs, so it must not read as Stuck.
    var isRunningCommand = false
    /// Recent steps parsed from the agent's transcript or store when unhooked.
    var recentSteps: [ReplayStep] = []
    /// Concise snippet of the agent's newest reply, when available.
    var lastReply: String? = nil
}

/// What the closed pill and the menu bar say: how many are working, and the
/// one that changed most recently.
struct AgentSummary: Equatable {
    let working: Int
    let tool: AgentSession.Tool
    let project: String
    let task: String

    init?(_ sessions: [AgentSession]) {
        let working = sessions.filter(\.isWorking)
        guard let lead = working.first else { return nil }
        self.working = working.count
        tool = lead.tool
        project = lead.project
        task = lead.task.isEmpty ? (lead.activity ?? "Working") : lead.task
    }
}
