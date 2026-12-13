import AppKit
import Darwin

/// Opens a real owner application; it never guesses a provider's thread URL.
@MainActor
enum AgentLauncher {
    static func candidatePaths(for tool: AgentSession.Tool) -> [String] {
        let names: [String] = switch tool {
        case .claude: ["Claude Code.app"]
        case .codex: ["Codex.app"]
        case .t3: ["T3 Code (Nightly).app", "T3 Code (Beta).app", "T3 Code.app"]
        case .grok: ["Grok Bot Local.app"]
        case .cursor: ["Cursor.app"]
        case .opencode: ["OpenCode.app"]
        case .antigravity: ["Antigravity.app"]
        // Terminal CLIs: their terminal is found from the process instead.
        case .gemini, .copilot, .devin: []
        }
        return names.flatMap { ["/Applications/" + $0, AppRuntime.home.appendingPathComponent("Applications/" + $0).path] }
    }

    static func applicationPath(for tool: AgentSession.Tool, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? {
        candidatePaths(for: tool).first(where: exists)
    }

    static func open(_ session: AgentSession, fallback: @escaping @MainActor () -> Void) {
        if let pid = session.processID, activateOwner(of: pid) { return }
        open(tool: session.tool, fallback: fallback)
    }

    static func open(tool: AgentSession.Tool, fallback: @escaping @MainActor () -> Void) {
        if let running = NSWorkspace.shared.runningApplications.first(where: { app in
            app.bundleURL.map { candidatePaths(for: tool).contains($0.path) } ?? false
        }) {
            running.activate(options: [])
            return
        }
        guard let path = applicationPath(for: tool) else { unavailable(tool, fallback: fallback); return }
        // AppKit may invoke this completion off-main, but the fallback itself
        // is only dereferenced after the explicit main-actor hop.
        let fallbackBox = UncheckedSendableBox(fallback)
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { onMain { unavailable(tool, fallback: fallbackBox.value) } }
        }
    }

    static func activateOwner(of start: Int32) -> Bool {
        var pid = start
        for _ in 0..<16 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited {
                return app.activate(options: [])
            }
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { break }
            let parent = Int32(info.pbi_ppid)
            guard parent != pid else { break }
            pid = parent
        }
        return false
    }

    private static func unavailable(_ tool: AgentSession.Tool, fallback: @MainActor () -> Void) {
        LiveActivityCenter.shared.post("agents", symbol: "app.dashed", tint: "#34D399",
                                      title: L10n.s("App unavailable"), detail: tool.rawValue, duration: 3)
        fallback()
    }
}
