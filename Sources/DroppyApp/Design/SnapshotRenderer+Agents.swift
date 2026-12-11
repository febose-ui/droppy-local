import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderAgentScenes(scene: Scene) {
        let store = scene.store
        let island = scene.island
        let screenModel = scene.screenModel
        let geometry = scene.geometry
        let url = scene.url
        let t = scene.agentsNow
        let app = NSApplication.shared
        func renderPill(_ size: CGSize, _ name: String) { scene.renderPill(size, name) }

        // Aria-style agents: hook sessions, an approval card, an overlap and a replay.
        func step(_ n: Int, _ kind: ReplayStep.Kind, _ text: String, _ ago: TimeInterval) -> ReplayStep {
            ReplayStep(id: n, kind: kind, text: text, date: t.addingTimeInterval(-ago))
        }
        AgentMonitor.shared.seedForPreview([
            AgentSession(id: "a", tool: .claude, project: "shop", task: "Fix double checkout submission",
                         activity: "Editing checkout.ts", isWorking: true,
                         startedAt: t.addingTimeInterval(-316), statusSince: t.addingTimeInterval(-316), nativeSessionID: "s-a"),
            AgentSession(id: "b", tool: .codex, project: "shop", task: "Migrate orders table to the new schema",
                         activity: "Running a command", isWorking: true,
                         startedAt: t.addingTimeInterval(-900), statusSince: t.addingTimeInterval(-41), nativeSessionID: "s-b"),
            AgentSession(id: "c", tool: .t3, project: "droppy", task: "Tidy the Settings sidebar", activity: nil, isWorking: false,
                         startedAt: t.addingTimeInterval(-3000), statusSince: t.addingTimeInterval(-300)),
            AgentSession(id: "d", tool: .grok, project: "grokbot", task: "Nightly summary", activity: nil, isWorking: false,
                         startedAt: t.addingTimeInterval(-9000), statusSince: t.addingTimeInterval(-4000)),
        ])
        let approvalHub: () -> Void = {
            AgentHub.shared.seedForPreview(sessions: [
                HookSession(id: "s-a", kind: .claude, repoPath: "/Users/me/shop", state: .running, startedAt: t.addingTimeInterval(-316),
                            lastEventAt: t, task: "Fix double checkout submission", activity: "editing checkout.ts",
                            steps: [step(1, .prompt, "You asked: Fix double checkout submission", 316), step(2, .read, "Read checkout.ts", 300),
                                    step(3, .askedToRun, "Asked to run npm test -- checkout", 250), step(4, .allowed, "You allowed it", 240),
                                    step(5, .failed, "Failed: npm test -- checkout", 200), step(6, .steered, "You: disable the button while the request is in flight", 190),
                                    step(7, .edit, "Edited checkout.ts", 120), step(8, .ran, "Ran npm test -- checkout", 60), step(9, .committed, "Committed", 20)],
                            editedFiles: ["/Users/me/shop/checkout.ts"], commits: 1),
                HookSession(id: "s-b", kind: .codex, repoPath: "/Users/me/shop", state: .waitingApproval, startedAt: t.addingTimeInterval(-900),
                            lastEventAt: t, task: "Migrate orders table to the new schema", activity: "Waiting for approval"),
            ], pending: [
                ApprovalRequest(requestId: "r1", agentId: "s-b", agentType: .codex, repoPath: "/Users/me/shop", tool: "Bash",
                                command: "psql production -f migrate.sql"),
                ApprovalRequest(requestId: "r2", agentId: "s-a", agentType: .claude, repoPath: "/Users/me/shop", tool: "Bash",
                                command: "npm test -- checkout"),
            ])
        }
        approvalHub()
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents),
            size: notchSize(),
            to: url.appendingPathComponent("notch-agents-approval.png")
        )

        // Connect / Repair: Codex's CLI is here but its hook isn't connected.
        let connected = AgentHookInstaller.Status(installed: true, current: true, reachable: true, trusted: nil)
        AgentHookCenter.shared.seedForPreview([.claude: connected, .codex: AgentHookInstaller.Status(reachable: true)])
        AgentHub.shared.seedForPreview(sessions: [], pending: [])
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents),
            size: notchSize(),
            to: url.appendingPathComponent("notch-agents-connect.png")
        )
        // Nothing running and every hook connected: the empty state.
        let seededAgents = AgentMonitor.shared.sessions
        AgentMonitor.shared.seedForPreview([])
        AgentHookCenter.shared.seedForPreview([.claude: connected, .codex: connected])
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents),
            size: notchSize(),
            to: url.appendingPathComponent("notch-agents-empty.png")
        )
        AgentMonitor.shared.seedForPreview(seededAgents)
        render(
            IslandUsageView(
                cliProxy: .preview(snapshot: CLIProxySnapshot(
                    fetchedAt: t,
                    baseURL: "http://127.0.0.1:8317",
                    accounts: [
                        CLIProxyAccountLimit(id: "ag", authIndex: "1", rawName: "", displayName: CLIProxyPrivacy.maskedAccountDisplay("ops@antigravity.dev"), provider: "Antigravity", plan: "Pro", status: .active, windows: [
                            CLIProxyLimitWindow(id: "claude", label: "Claude", remainingFraction: 1.0, resetAt: t.addingTimeInterval(5 * 3600), remainingSeconds: 5 * 3600),
                            CLIProxyLimitWindow(id: "flash", label: "Gemini Flash", remainingFraction: 1.0, resetAt: t.addingTimeInterval(5 * 3600), remainingSeconds: 5 * 3600),
                        ], quotaError: nil),
                        CLIProxyAccountLimit(id: "claude", authIndex: "2", rawName: "", displayName: CLIProxyPrivacy.maskedAccountDisplay("ops@anthropic.local"), provider: "Claude", plan: nil, status: .active, windows: [
                            CLIProxyLimitWindow(id: "5h", label: "5h session", remainingFraction: 0.52, resetAt: t.addingTimeInterval(3 * 3600 + 1260), remainingSeconds: 12060),
                            CLIProxyLimitWindow(id: "7d", label: "7d weekly", remainingFraction: 0.84, resetAt: t.addingTimeInterval(4 * 86400), remainingSeconds: 4 * 86400),
                        ], quotaError: nil),
                        CLIProxyAccountLimit(id: "codex1", authIndex: "3", rawName: "", displayName: CLIProxyPrivacy.maskedAccountDisplay("personal@openai.local"), provider: "Codex", plan: "plus", status: .active, windows: [
                            CLIProxyLimitWindow(id: "p1", label: "5h session", remainingFraction: 1.0, resetAt: t.addingTimeInterval(18000), remainingSeconds: 18000),
                            CLIProxyLimitWindow(id: "p2", label: "7d limit", remainingFraction: 0.23, resetAt: t.addingTimeInterval(163052), remainingSeconds: 163052),
                        ], quotaError: nil),
                        CLIProxyAccountLimit(id: "codex2", authIndex: "4", rawName: "", displayName: CLIProxyPrivacy.maskedAccountDisplay("team@openai.local"), provider: "Codex", plan: "team", status: .active, windows: [
                            CLIProxyLimitWindow(id: "p3", label: "5h session", remainingFraction: 0.28, resetAt: t.addingTimeInterval(12061), remainingSeconds: 12061),
                            CLIProxyLimitWindow(id: "p4", label: "7d limit", remainingFraction: 0.19, resetAt: t.addingTimeInterval(166113), remainingSeconds: 166113),
                        ], quotaError: nil),
                        CLIProxyAccountLimit(id: "devin", authIndex: "5", rawName: "", displayName: "devin-main", provider: "Devin", plan: nil, status: .active, windows: [], quotaError: nil),
                    ],
                    proxyRequests: 42,
                    proxyTokens: 1_240_000
                )),
                previewReport: UsageReport(
                    window: .today,
                    generatedAt: t,
                    summary: AgentStatsSummary(agentMinutes: 48, handsOnMinutes: 6, stepIns: 4, commits: 3, sessions: 12),
                    tokens: TokenCounts(input: 45_000, cachedRead: 1_100_000, cacheWrite: 12_000, output: 83_000),
                    byAgent: [],
                    byModel: [],
                    byProject: [],
                    workspace: .empty,
                    hiddenFolderCount: 0,
                    presentation: .make(tokens: TokenCounts(input: 45_000, cachedRead: 1_100_000, cacheWrite: 12_000, output: 83_000), models: [], projects: [])
                )
            )
            .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
            .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32)
            .background(Color.black),
            size: CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32),
            to: url.appendingPathComponent("notch-usage-accounts.png")
        )

        render(
            IslandAgentsView(showsLaunch: true)
                .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32)
                .background(Color.black),
            size: CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32),
            to: url.appendingPathComponent("notch-agents-new.png")
        )

        // A session's sheet: hand-offs, checkpoints (one asking before Undo) and recent steps.
        var sheetSession = HookSession(id: "s-a", kind: .claude, repoPath: "/Users/me/shop", state: .running, startedAt: t.addingTimeInterval(-900),
                                       lastEventAt: t, task: "Fix double checkout submission", activity: "editing checkout.ts",
                                       steps: [step(1, .prompt, "You asked: Fix double checkout submission", 900), step(2, .read, "Read checkout.ts", 860),
                                               step(3, .askedToRun, "Asked to run npm run migrate", 700), step(4, .other, "Checkpoint saved \u{00B7} Before: npm run migrate", 690),
                                               step(5, .allowed, "You allowed it", 680), step(6, .ran, "Ran npm run migrate", 650),
                                               step(7, .askedToRun, "Asked to run rm -rf build", 200), step(8, .other, "Checkpoint saved \u{00B7} Before: rm -rf build", 190),
                                               step(9, .allowed, "You allowed it", 185)])
        sheetSession.checkpoints = [
            AgentCheckpoint(id: "k1", repo: "/Users/me/shop", commit: "a1", date: t.addingTimeInterval(-690), label: "Before: npm run migrate"),
            AgentCheckpoint(id: "k2", repo: "/Users/me/shop", commit: "a2", date: t.addingTimeInterval(-190), label: "Before: rm -rf build"),
        ]
        let sheetRow = AgentBoard.rows(sessions: AgentMonitor.shared.sessions, hook: [sheetSession.id: sheetSession], pending: [], now: t)
            .first { $0.id == "a" }!
        render(
            AgentSessionSheet(row: sheetRow, session: sheetSession, now: t,
                              links: [AgentSessionLink(id: "h1", direction: .to, tool: "Codex", task: "Write the migration tests", rowID: nil)],
                              canOpenTerminal: true, canJump: true, canStop: true, onClose: {}, onSteer: { _ in })
                .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32)
                .background(Color.black),
            size: CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32),
            to: url.appendingPathComponent("notch-agents-session.png")
        )
        render(
            AgentSessionSheet(row: sheetRow, session: sheetSession, now: t, canOpenTerminal: true, canJump: true, canStop: true,
                              confirming: "k2", onClose: {})
                .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32)
                .background(Color.black),
            size: CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32),
            to: url.appendingPathComponent("notch-agents-session-undo.png")
        )
        // The Agents page and the New agent sheet with the Mac in light mode:
        // the island stays black, so its controls must still draw for dark.
        app.appearance = NSAppearance(named: .aqua)
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents)
                .environment(\.colorScheme, .light),
            size: notchSize(),
            colorScheme: .light,
            to: url.appendingPathComponent("notch-agents-light.png")
        )
        render(
            IslandAgentsView(showsLaunch: true)
                .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32)
                .background(Color.black)
                .environment(\.colorScheme, .light),
            size: CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32),
            colorScheme: .light,
            to: url.appendingPathComponent("notch-agents-new-light.png")
        )
        app.appearance = NSAppearance(named: .darkAqua)
        render(
            AgentLaunchSheet(title: "Hand to\u{2026}", context: "From Codex \u{00B7} Migrate orders table to the new schema",
                             initialTask: AgentHandoffs.task(fromTool: "Codex", project: "shop", task: "Migrate orders table to the new schema",
                                                             steps: [step(1, .read, "Read db/schema.sql", 300), step(2, .edit, "Edited db/migrate.sql", 200)],
                                                             changedFiles: ["db/migrate.sql"]),
                             initialFolder: "/Users/me/shop", excluding: .codex, recentFolders: ["/Users/me/shop"], onCancel: {}, onStart: { _ in })
                .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32, alignment: .top)
                .background(Color.black),
            size: CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32),
            to: url.appendingPathComponent("notch-agents-handoff.png")
        )

        // Every state on one page (running, waiting, stuck, failed, done, idle),
        // so the words, dots and sections can be compared at a glance.
        let beforeStates = AgentMonitor.shared.sessions
        var waitingRow = AgentSession(id: "states-wait", tool: .t3, project: "droppy", task: "Tidy the Settings sidebar", activity: "Thinking",
                                      isWorking: true, startedAt: t.addingTimeInterval(-900), statusSince: t.addingTimeInterval(-90))
        waitingRow.waitingFor = "needs your approval"
        var failedRow = AgentSession(id: "states-failed", tool: .t3, project: "droppy", task: "Make the notes page nicer", activity: nil,
                                     isWorking: false, startedAt: t.addingTimeInterval(-1200), statusSince: t.addingTimeInterval(-180))
        failedRow.failed = true
        AgentMonitor.shared.seedForPreview([
            AgentSession(id: "states-run", tool: .claude, project: "shop", task: "Fix double checkout submission", activity: "Editing checkout.ts",
                         isWorking: true, startedAt: t.addingTimeInterval(-600), statusSince: t.addingTimeInterval(-41),
                         lastActivityAt: t.addingTimeInterval(-5)),
            waitingRow,
            AgentSession(id: "states-stuck", tool: .codex, project: "shop", task: "Migrate orders table to the new schema", activity: "Running tests",
                         isWorking: true, startedAt: t.addingTimeInterval(-3600), statusSince: t.addingTimeInterval(-1800),
                         lastActivityAt: t.addingTimeInterval(-12 * 60)),
            failedRow,
            AgentSession(id: "states-done", tool: .codex, project: "website", task: "Speed up the landing page images", activity: nil,
                         isWorking: false, startedAt: t.addingTimeInterval(-900), statusSince: t.addingTimeInterval(-120)),
            AgentSession(id: "states-idle", tool: .grok, project: "grokbot", task: "Nightly summary", activity: nil,
                         isWorking: false, startedAt: t.addingTimeInterval(-9000), statusSince: t.addingTimeInterval(-4000)),
        ])
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents),
            size: notchSize(),
            to: url.appendingPathComponent("notch-agents-states.png")
        )
        AgentMonitor.shared.seedForPreview(beforeStates)

        AgentHookCenter.shared.seedForPreview([
            .claude: connected,
            .codex: AgentHookInstaller.Status(installed: true, current: true, reachable: true, trusted: false),
        ], message: "Claude Code connected. Backup: ~/.claude/settings.json.bak-droppy-20261111-183850. New sessions use it; running ones need a restart.")
        render(
            AgentHookSettings().padding(24).frame(width: 760).background(Color(nsColor: .windowBackgroundColor)),
            size: CGSize(width: 760, height: 330), colorScheme: .dark,
            to: url.appendingPathComponent("settings-agent-hooks.png")
        )
        island.isExpanded = false
        // The Connect shot above cleared the approvals; this one needs them.
        approvalHub()
        renderPill(
            CGSize(
                width: geometry.compactFrame.width + store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: false, approvalPending: true),
                height: geometry.compactFrame.height
            ),
            "notch-compact-approval.png"
        )
        AgentHub.shared.seedForPreview(sessions: [], pending: [])
        LiveActivityCenter.shared.previewShowsEverywhere = true
        LiveActivityCenter.shared.post("agents", symbol: "checkmark.circle.fill", tint: "#34D399",
                                       title: "Codex done", detail: "shop", tool: AgentSession.Tool.codex.rawValue, duration: 30)
        renderPill(
            CGSize(
                width: geometry.compactFrame.width + store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: false, isLive: true),
                height: geometry.compactFrame.height
            ),
            "notch-compact-done.png"
        )
        LiveActivityCenter.shared.previewShowsEverywhere = false
        island.isExpanded = true
    }
}
