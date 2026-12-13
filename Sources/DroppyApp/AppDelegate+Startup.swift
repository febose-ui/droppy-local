import AppKit
import Combine
import CoreFoundation
import SwiftUI

extension AppDelegate {
    func scheduleDeferredMenuAndStatusItem() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.deferredMenuAndStatusDelay) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                var phaseBegan = ProcessInfo.processInfo.systemUptime
                self.setupMainMenu()
                ValidationRecorder.event("deferred-startup-phase", fields: [
                    "phase": "main-menu",
                    "milliseconds": String((ProcessInfo.processInfo.systemUptime - phaseBegan) * 1000),
                ])
                phaseBegan = ProcessInfo.processInfo.systemUptime
                if !AppRuntime.isIsolated { self.setupStatusItem() }
                self.agentMenuBarItem.start(hostItem: self.statusItem)
                ValidationRecorder.event("deferred-startup-phase", fields: [
                    "phase": "status-item",
                    "milliseconds": String((ProcessInfo.processInfo.systemUptime - phaseBegan) * 1000),
                ])
            }
        }
    }

    func scheduleDeferredStartupServices() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            Task { @MainActor in await self?.startDeferredStartupServices() }
        }
    }

    func startDeferredStartupServices() async {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        // Global chords and folder/watch services are important, but none of
        // them lays out the first island frame. Registering them after the
        // launch path keeps their IO and event-tap setup out of startup-ready;
        // a quarter-second deferral is not user-visible for a global shortcut.
        setupHotkeys()
        applyServiceSettings()
        func deferredPhase(_ name: String) {
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("deferred-startup-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        AgentMonitor.shared.startBackgroundPolling()
        // bin/agent-hook talks to the notch here: approvals for the Agents page.
        // Hooked sessions are kept as laps in ~/.notchagent/data.db again (no
        // Laps page): the session sheet, checkpoints and hand-offs read them.
        // The overlap watch stays off with its card.
        if !AppRuntime.isIsolated {
            AgentHub.shared.attach(LapRecorder())
            // A git snapshot before each approved command, for "Undo to checkpoint".
            AgentHub.shared.checkpointer = { repo, label in
                guard SettingsKey.bool(SettingsKey.agentsCheckpoints, default: true) else { return nil }
                return await StructuredOffMain.immediate(priority: .userInitiated) { AgentCheckpoints.take(in: repo, label: label) }
            }
            AgentHub.shared.startServer()
            startAwayWatch()
            NoteReminders.shared.openNotes = { [weak self] in self?.activeNotchPanel?.open(at: .page(.notes)) }
            NoteReminders.shared.start(store: store)
        }
        deferredPhase("agents")
        LyricsService.shared.start()
        await Task.yield()
        deferredPhase("lyrics")
        basket = BasketController()
        await Task.yield()
        deferredPhase("basket-controller")
        LiveActivityCenter.shared.start()
        await Task.yield()
        deferredPhase("basket-live-activity")
        // The isolated tray route runs nothing that watches other apps or
        // listens for other processes; see `ReviewTrayRoute`.
        let reviewTray = ReviewTrayRoute.active != nil
        if !reviewTray {
            // Meetings only watches public window titles; it requests no permission.
            CallMonitor.shared.start()
            await Task.yield()
            deferredPhase("call-monitor")
            // All parity droplets are local; their enable keys decide what starts.
            DropletRegistry.shared.startAll()
            DropletsParityB.startAll()
            deferredPhase("droplets")
            // Finder's "Send to Droppy Local Basket" service and the opt-in local
            // MCP server. The server is off by default and every write asks here.
            // An isolated copy must not answer Finder for the installed app.
            if !AppRuntime.isIsolated {
                NSRegisterServicesProvider(DroppyServiceProvider(), DroppyServiceProvider.portName)
            }
            MCPServer.shared.onWriteApproval = { completion in
                onMain {
                    MCPApprovalController.shared.ask(
                        L10n.s("A connected tool wants to change your basket, clipboard or timers."),
                        completion: completion
                    )
                }
            }
            await Task.yield()
            deferredPhase("services-provider")
            MCPServer.shared.startIfEnabled()
            // A client driving the app over pipes opts in once, at launch:
            // `--mcp-stdio` or `DROPPY_MCP_STDIO=1`. The flag itself is the opt-in,
            // so this starts even while the Settings switch is off.
            if MCPServer.stdioRequested(arguments: CommandLine.arguments,
                                        environment: ProcessInfo.processInfo.environment) {
                MCPServer.shared.startStdioSession()
            }
            deferredPhase("mcp")
            await Task.yield()
            // Pulse is opt-in: start() only registers its global key when the owner
            // has turned it on in Settings. It never prompts for Accessibility.
            LauncherCenter.shared.start()
        }
        basket?.applySettings()
        if !AppRuntime.isIsolated { WhatsNewWindowController.shared.showIfNeeded() }
        deferredPhase("launcher-settings")
        if let basket { ReviewTrayRoute.run(store: basket.store(forSlot: 0)) }
    }

}
