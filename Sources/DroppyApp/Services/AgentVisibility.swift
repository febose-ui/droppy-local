import Foundation

enum AgentVisibility {
    static func key(_ tool: AgentSession.Tool) -> String {
        switch tool {
        case .claude: "settings.agents.show.claude"
        case .codex: "settings.agents.show.codex"
        case .t3: "settings.agents.show.t3"
        case .grok: "settings.agents.show.grok"
        case .gemini: "settings.agents.show.gemini"
        case .cursor: "settings.agents.show.cursor"
        case .copilot: "settings.agents.show.copilot"
        case .opencode: "settings.agents.show.opencode"
        case .antigravity: "settings.agents.show.antigravity"
        case .devin: "settings.agents.show.devin"
        }
    }

    static func enabled(in defaults: UserDefaults) -> Set<AgentSession.Tool> {
        Set(AgentSession.Tool.allCases.filter { defaults.object(forKey: key($0)) as? Bool ?? true })
    }
}
