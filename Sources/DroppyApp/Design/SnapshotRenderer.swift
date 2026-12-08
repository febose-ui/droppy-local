import AppKit
import CoreImage
import SwiftUI

/// Renders the app's surfaces to PNGs without showing a window.
/// Used for design review: `DROPPY_SNAPSHOT_DIR=/tmp/shots swift run`.
@MainActor
enum SnapshotRenderer {
    static func runIfRequested() -> Bool {
        guard let dir = ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_DIR"] else { return false }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)

        let previewDomain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotPreview").path ?? "DroppyApp.SnapshotPreview"
        let previewDefaults = UserDefaults(suiteName: previewDomain)!
        previewDefaults.removePersistentDomain(forName: previewDomain)
        defer { previewDefaults.removePersistentDomain(forName: previewDomain) }
        let store = DroppyStore(defaults: previewDefaults)
        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_SCHEDULE_ONLY"] == "1" {
            renderTodayScheduleFixtures(store: store, to: url)
            return true
        }
        let accountModel = SettingsModel()
        render(LocalAccountPane().environmentObject(accountModel).preferredColorScheme(.dark), size: CGSize(width: 704, height: 900), to: url.appendingPathComponent("settings-local-account.png"))
        render(IntroView(openIsland: {}, openSettings: {}), size: CGSize(width: 500, height: 460), to: url.appendingPathComponent("intro-welcome.png"))
        // Due dates relative to now, so the chips read Overdue / Today / Tomorrow on any day.
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let laterToday = min(cal.date(byAdding: .hour, value: 2, to: Date())!, cal.date(bySettingHour: 23, minute: 0, second: 0, of: Date())!)
        store.notes = [
            IslandNote(text: "Bring notes for tomorrow’s class", isImportant: true, sortIndex: 0),
            IslandNote(text: "Review the geography case study", dueAt: cal.date(byAdding: .day, value: -1, to: startOfToday), dueHasTime: false, sortIndex: 1),
            IslandNote(text: "Email Mr Patel about the mock exam date and whether the practice papers are on Canvas",
                       dueAt: cal.date(bySetting: .minute, value: 0, of: laterToday), sortIndex: 2),
            IslandNote(text: "Book the dentist", dueAt: cal.date(byAdding: .day, value: 1, to: startOfToday), dueHasTime: false, sortIndex: 3),
            IslandNote(text: "Pack school bag", isCompleted: true, completedAt: Date().addingTimeInterval(-2 * 3600), sortIndex: 4)
        ]


        let island = IslandState()
        let screenModel = IslandScreenModel(screen: NotchDetector.currentScreen())
        let geometry = NotchDetector.geometry()
        let compactSize = CGSize(
            width: geometry.compactFrame.width + store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: false),
            height: geometry.compactFrame.height
        )
        // Agents and laps are fixtures from the first render on, so no PNG
        // ever shows a real session, prompt or lap.
        AgentMonitor.shared.seedForPreview([])
        AgentHub.shared.seedForPreview(sessions: [], pending: [])
        // The pill's window is as wide as the real one; the pill hugs its
        // content inside it, as it does once the panel follows its measurement.
        func renderPill(_ size: CGSize, _ name: String) {
            island.compactSize = size
            render(NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }), size: size, to: url.appendingPathComponent(name))
        }
        renderPill(compactSize, "notch-compact.png")

        // Fixed fixtures, so the render never shows what's really running.
        let agentsNow = Date()
        AgentMonitor.shared.seedForPreview([
            AgentSession(id: "a", tool: .t3, project: "droppy", task: "Make the notes page nicer",
                         activity: "Editing NotesView.swift", isWorking: true,
                         startedAt: agentsNow.addingTimeInterval(-6120), statusSince: agentsNow.addingTimeInterval(-252), via: .claude),
            AgentSession(id: "b", tool: .codex, project: "Eaon-Trading", task: "Write a test suite for the calendar bridge",
                         activity: "Running a command", isWorking: true,
                         startedAt: agentsNow.addingTimeInterval(-1500), statusSince: agentsNow.addingTimeInterval(-48)),
            AgentSession(id: "d", tool: .opencode, project: "website", task: "Speed up the landing page images",
                         activity: "Editing hero.tsx", isWorking: true,
                         startedAt: agentsNow.addingTimeInterval(-900), statusSince: agentsNow.addingTimeInterval(-95)),
            AgentSession(id: "e", tool: .antigravity, project: "notes-app", task: "Add dark mode to settings",
                         activity: nil, isWorking: false,
                         startedAt: agentsNow.addingTimeInterval(-3600), statusSince: agentsNow.addingTimeInterval(-300)),
            AgentSession(id: "c", tool: .claude, project: "GrokBot", task: "Bring the local build up to parity",
                         activity: nil, isWorking: false,
                         startedAt: agentsNow.addingTimeInterval(-7400), statusSince: agentsNow.addingTimeInterval(-540)),
        ])
        let taskFixtures = [
            ("preview-1", "Review the checkout changes", "storefront", true),
            ("preview-2", "Polish the welcome screen", "studio", true),
            ("preview-3", "Check the schedule export", "planner", false),
        ].enumerated().map { index, item in
            let date = agentsNow.addingTimeInterval(-Double(index + 1) * 90)
            let session = AgentSession(id: item.0, tool: .antigravity, project: item.2, task: item.1,
                                       activity: nil, isWorking: item.3, startedAt: date, statusSince: date)
            return AntigravityTask(session: session, updated: date, stepCount: 6 - index)
        }
        let taskUpdates = [
            AntigravityUpdate(id: 3, text: "The checkout changes are in place. I’m checking the order summary and empty-cart states."),
            AntigravityUpdate(id: 6, text: "The focused tests passed. I’m reviewing the diff for layout regressions."),
        ]
        for pane in AntigravityTasksView.Pane.allCases {
            render(AntigravityTasksView(initialPane: pane, preview: (taskFixtures, taskUpdates), onBack: {}).padding(14)
                .background(Color.black), size: CGSize(width: ShelfMetrics.schoolWidth, height: 394),
                to: url.appendingPathComponent("notch-antigravity-\(pane.rawValue).png"))
        }
        let t = agentsNow
        island.isExpanded = true
        // Clips renders from fixtures further down, so the live copy history never reaches a PNG.

        // Files and Clips render from fixed entries further down, so neither
        // page ever reads the owner's real copy history for a PNG.
        for tab in NotchHUDView.Tab.allCases where tab != .clipboard && tab != .files {
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: tab),
                size: notchSize(),
                to: url.appendingPathComponent("notch-\(tab.rawValue).png")
            )
        }

        island.destination = .shelf(.nowPlaying)
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .shelf),
            size: notchSize(),
            to: url.appendingPathComponent("notch-shelf-music.png")
        )
        // Playing Next, from a fixed queue so no real player is asked.
        NowPlayingService.shared.seedQueueForPreview([
            QueuedTrack(id: 2, name: "Low Tide", artist: "Harbor Lights"),
            QueuedTrack(id: 3, name: "Violet Hour", artist: "Nova Coast"),
            QueuedTrack(id: 4, name: "Paper Planes", artist: "The Quiet Hours"),
            QueuedTrack(id: 5, name: "Dunes", artist: "Golden Field"),
        ])
        HomeQueueState.shared.rows = 4
        HomeQueueState.shared.isOpen = true
        island.destination = .shelf(.nowPlaying)
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .shelf),
            size: notchSize(),
            to: url.appendingPathComponent("notch-shelf-queue.png")
        )
        HomeQueueState.shared.isOpen = false
        NowPlayingService.shared.seedQueueForPreview([])
        island.destination = nil

        // The closed pill with agents working: count and the latest task.
        island.isExpanded = false
        renderPill(
            CGSize(
                width: geometry.compactFrame.width + store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: false, agentsWorking: true),
                height: geometry.compactFrame.height
            ),
            "notch-compact-agents.png"
        )
        island.isExpanded = true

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
            ], overlaps: [AgentOverlap(file: "/Users/me/shop/src/checkout.ts", agents: ["s-a", "s-b"], date: t, latest: "s-b")])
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
                        CLIProxyAccountLimit(id: "ag", authIndex: "1", rawName: "", displayName: "ops@antigravity.dev", provider: "Antigravity", plan: "Pro", status: .active, windows: [
                            CLIProxyLimitWindow(id: "claude", label: "Claude", remainingFraction: 1.0, resetAt: t.addingTimeInterval(5 * 3600), remainingSeconds: 5 * 3600),
                            CLIProxyLimitWindow(id: "flash", label: "Gemini Flash", remainingFraction: 1.0, resetAt: t.addingTimeInterval(5 * 3600), remainingSeconds: 5 * 3600),
                        ], quotaError: nil),
                        CLIProxyAccountLimit(id: "claude", authIndex: "2", rawName: "", displayName: "ops@anthropic.local", provider: "Claude", plan: nil, status: .active, windows: [
                            CLIProxyLimitWindow(id: "5h", label: "5h session", remainingFraction: 0.52, resetAt: t.addingTimeInterval(3 * 3600 + 1260), remainingSeconds: 12060),
                            CLIProxyLimitWindow(id: "7d", label: "7d weekly", remainingFraction: 0.84, resetAt: t.addingTimeInterval(4 * 86400), remainingSeconds: 4 * 86400),
                        ], quotaError: nil),
                        CLIProxyAccountLimit(id: "codex1", authIndex: "3", rawName: "", displayName: "personal@openai.local", provider: "Codex", plan: "plus", status: .active, windows: [
                            CLIProxyLimitWindow(id: "p1", label: "5h session", remainingFraction: 1.0, resetAt: t.addingTimeInterval(18000), remainingSeconds: 18000),
                            CLIProxyLimitWindow(id: "p2", label: "7d limit", remainingFraction: 0.23, resetAt: t.addingTimeInterval(163052), remainingSeconds: 163052),
                        ], quotaError: nil),
                        CLIProxyAccountLimit(id: "codex2", authIndex: "4", rawName: "", displayName: "team@openai.local", provider: "Codex", plan: "team", status: .active, windows: [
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
                    hiddenFolderCount: 0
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
            to: url.appendingPathComponent("notch-agents-light.png")
        )
        render(
            IslandAgentsView(showsLaunch: true)
                .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                .frame(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32)
                .background(Color.black)
                .environment(\.colorScheme, .light),
            size: CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32),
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
            size: CGSize(width: 760, height: 330),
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

        // Clips render from fixed entries in their own preferences domain, so the PNGs never show real copies.
        let clipsDomain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotClips").path ?? "DroppyApp.SnapshotClips"
        let clipsDefaults = UserDefaults(suiteName: clipsDomain)!
        clipsDefaults.removePersistentDomain(forName: clipsDomain)
        defer { clipsDefaults.removePersistentDomain(forName: clipsDomain) }
        let clipsPageSize = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        render(
            IslandClipboardView(clipboard: ClipboardService(startMonitoring: false, defaults: clipsDefaults), island: IslandState())
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: clipsPageSize,
            to: url.appendingPathComponent("clips-empty.png")
        )
        let clips = ClipboardService(startMonitoring: false, defaults: clipsDefaults)
        addClipFixtures(to: clips)
        render(
            IslandClipboardView(clipboard: clips, island: IslandState())
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: clipsPageSize,
            to: url.appendingPathComponent("clips-page.png")
        )

        // Today's Files in the real island shell, still at the compact panel
        // width. Its history is a separate fixture service: empty and populated
        // renders are deterministic and never touch the owner's copies.
        let filesDomain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotFiles").path ?? "DroppyApp.SnapshotFiles"
        let filesDefaults = UserDefaults(suiteName: filesDomain)!
        filesDefaults.removePersistentDomain(forName: filesDomain)
        defer { filesDefaults.removePersistentDomain(forName: filesDomain) }
        let emptyFiles = ClipboardService(startMonitoring: false, defaults: filesDefaults)
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: emptyFiles),
            size: notchSize(),
            to: url.appendingPathComponent("notch-files.png")
        )
        let populatedFiles = ClipboardService(startMonitoring: false, defaults: filesDefaults)
        let filesFixtureFolder = addFilesFixtures(to: populatedFiles)
        defer { try? FileManager.default.removeItem(at: filesFixtureFolder) }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: populatedFiles),
            size: notchSize(),
            to: url.appendingPathComponent("notch-files-populated.png")
        )
        IslandFilesView.previewSelectedID = IslandFilesView.todaysFiles(from: populatedFiles.items).first?.id
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: populatedFiles),
            size: notchSize(),
            to: url.appendingPathComponent("notch-files-selected.png")
        )
        IslandFilesView.previewSelectedID = nil
        if AppRuntime.isIsolated {
            let language = UserDefaults.droppy.string(forKey: SettingsKey.language)
            L10n.applyOverride("pt-PT")
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: emptyFiles),
                size: notchSize(),
                to: url.appendingPathComponent("notch-files-empty-pt.png")
            )
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: populatedFiles),
                size: notchSize(),
                to: url.appendingPathComponent("notch-files-populated-pt.png")
            )
            L10n.applyOverride(language)
        }

        render(
            ScreenshotHUDView()
                .frame(width: 440)
                .padding(10),
            size: CGSize(width: 460, height: 75),
            to: url.appendingPathComponent("notch-screenshot-hud.png")
        )

        render(
            DroppyRulerSlider(value: .constant(50), range: 0...100, tintColor: Color(hex: 0x34D399))
                .frame(width: 420)
                .padding(10),
            size: CGSize(width: 440, height: 60),
            to: url.appendingPathComponent("notch-volume-ruler.png")
        )

        render(
            DroppyRulerSlider(value: .constant(0), range: 0...100, tintColor: Color(hex: 0x34D399), isMutedStyle: true)
                .frame(width: 420)
                .padding(10),
            size: CGSize(width: 440, height: 60),
            to: url.appendingPathComponent("notch-volume-ruler-muted.png")
        )

        render(
            MenuBarPopupView(store: store, displays: DisplaySummary(), onShowNotch: {}, onQuit: {}),
            size: CGSize(width: 360, height: 600),
            to: url.appendingPathComponent("menu.png")
        )

        render(
            IslandBackground(finish: .dynamic, cornerRadius: DroppyUI.rPanel, tint: .blue, artwork: DropletArtwork.appIcon)
                .frame(width: 460, height: 140),
            size: CGSize(width: 460, height: 140),
            to: url.appendingPathComponent("island-tinted.png")
        )

        // Accessibility states (Reduce Transparency, Increased Contrast, Reduce Motion)
        // plus Command Center, Launcher, and Basket offscreen snapshots for UI system QA.
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents)
                .environment(\.droppyReduceTransparencyOverride, true),
            size: notchSize(),
            to: url.appendingPathComponent("notch-agents-reduce-transparency.png")
        )
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents)
                .environment(\.droppyContrastOverride, .increased),
            size: notchSize(),
            to: url.appendingPathComponent("notch-agents-increase-contrast.png")
        )
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .agents)
                .environment(\.droppyReduceMotionOverride, true),
            size: notchSize(),
            to: url.appendingPathComponent("notch-agents-reduce-motion.png")
        )
        render(
            CommandCenterBoard(store: store)
                .frame(width: 332, height: 220)
                .padding(DroppyUI.Space.m)
                .background(DroppySurfaceBackdrop(mode: .charcoal, cornerRadius: DroppyUI.rWindow, showsBorder: true)),
            size: CGSize(width: 352, height: 240),
            to: url.appendingPathComponent("command-center.png")
        )
        let previewLauncher = LauncherCenter.shared
        render(
            LauncherView(center: previewLauncher),
            size: CGSize(width: 640, height: 460),
            to: url.appendingPathComponent("launcher.png")
        )
        let basketTray = ShelfTrayStore(defaults: previewDefaults)
        basketTray.add(["/etc/hosts", "/System/Applications/Notes.app"].map(URL.init(fileURLWithPath:)))
        let basketModel = BasketModel(store: basketTray)
        render(
            BasketView(model: basketModel)
                .frame(width: BasketPanel.fullSize.width, height: BasketPanel.fullSize.height),
            size: BasketPanel.fullSize,
            to: url.appendingPathComponent("basket-files.png")
        )

        let previewCalendar = CalendarService()
        let today = Date()
        let samples: [(String, Int, Int, String, String)] = [
            ("Computer Science", 8, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF"),
            ("Global Perspectives", 10, 0, "Z2.08 · Miss Lourenço", "#FF9F0A"),
            ("Lunch", 13, 0, "", "#FF2D92"),
            ("Geography", 14, 0, "Z2.04 · Miss D'agostino", "#32D74B"),
            ("Free Period", 15, 0, "", "#8B5CF6"),
        ]
        var sample: [CalendarEntry] = []
        for (index, item) in samples.enumerated() {
            guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: today) else { continue }
            let minutes = item.0 == "Computer Science" || item.0 == "Geography" ? 90 : 60
            sample.append(CalendarEntry(
                id: "sample-\(index)", title: item.0, start: start, end: start.addingTimeInterval(Double(minutes) * 60),
                isAllDay: false, calendarName: "School", colorHex: item.4,
                location: item.3.isEmpty ? nil : item.3,
                link: item.0 == "Geography" ? URL(string: "https://teams.microsoft.com/l/meetup-join/1") : nil
            ))
        }
        // The rest of the week too, so the week grid and the day list both have content.
        let lessons: [(String, Int, Int, String, String)] = [
            ("Maths", 9, 0, "Z2.10 · Mr Amado", "#8B5CF6"),
            ("Physics", 10, 15, "Lab 3", "#FF453A"),
            ("Break", 11, 30, "", "#5E5CE6"),
            ("English Literature", 12, 0, "Z1.02", "#FFD60A"),
            ("Chemistry", 13, 30, "Lab 1", "#64D2FF"),
            ("Geography", 14, 45, "Z2.04 · Miss D'agostino", "#32D74B"),
            ("Computer Science", 15, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF"),
        ]
        for offset in 1...6 {
            guard let dayStart = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: today)) else { continue }
            // Some days are full enough to hit the grid's "+N more", others are light.
            for (index, item) in lessons.prefix(offset % 3 == 0 ? 3 : lessons.count).enumerated() {
                guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: dayStart) else { continue }
                sample.append(CalendarEntry(
                    id: "week-\(offset)-\(index)", title: item.0, start: start, end: start.addingTimeInterval(3600),
                    isAllDay: false, calendarName: "School", colorHex: item.4,
                    location: item.3.isEmpty ? nil : item.3
                ))
            }
        }
        previewCalendar.seedForPreview(sample)
        render(
            IslandTodayView(store: store, calendar: previewCalendar, open: { _ in })
                .padding(14)
                .background(IslandBackground(finish: .dynamic, cornerRadius: 24)),
            size: CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28),
            to: url.appendingPathComponent("calendar-day.png")
        )
        // A day with something in every category.
        let categoriesCalendar = CalendarService()
        let categorised: [(String, Int, Int, String?, String, String)] = [
            ("Computer Science", 8, 30, "Z2.09", "#0A84FF", "sch-computer-science"),
            ("Maths Cycle Test", 10, 0, "Hall", "#FF453A", "exams"),
            ("Break", 11, 0, nil, "#5E5CE6", "sch-break"),
            ("Geography", 11, 30, "Z2.04", "#32D74B", "sch-geography"),
            ("Lunch", 13, 0, nil, "#FF2D92", "sch-lunch"),
            ("Rivers essay draft [Grade 11 A Level Geography]", 17, 0, nil, "#FF9F0A", "canvas-homework"),
            ("Problem Set 3 [Grade 11 A Level Computer Science]", 23, 0, nil, "#FF9F0A", "canvas-homework"),
        ]
        categoriesCalendar.seedForPreview(categorised.enumerated().compactMap { index, item in
            guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: today) else { return nil }
            return CalendarEntry(
                id: "category-\(index)", title: item.0, start: start, end: start.addingTimeInterval(3600),
                isAllDay: false, calendarName: "School", colorHex: item.4, location: item.3, category: item.5
            )
        })
        render(
            IslandTodayView(store: store, calendar: categoriesCalendar, open: { _ in })
                .padding(14)
                .background(IslandBackground(finish: .dynamic, cornerRadius: 24)),
            size: CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28),
            to: url.appendingPathComponent("today-categories.png")
        )
        // Browsing another day: the header reads "Schedule" and offers a way back to today.
        if let wednesday = Calendar.current.date(byAdding: .day, value: 2, to: today) {
            render(
                IslandTodayView(store: store, calendar: previewCalendar, open: { _ in }, initialDay: wednesday)
                    .padding(14)
                    .background(IslandBackground(finish: .dynamic, cornerRadius: DroppyUI.rPanel)),
                size: CGSize(width: 460, height: IslandPageMetrics.totalHeight + 28),
                to: url.appendingPathComponent("schedule-day.png")
            )
        }

        // School views: a ticked-off homework item, and Today after school with
        // the next day's timetable (seeded, so it renders at any time of day).
        if let first = CalendarService.shared.homework.first {
            store.toggleDone(first)
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .homework),
                size: notchSize(),
                to: url.appendingPathComponent("notch-homework-done.png")
            )
            store.toggleDone(first)
        }
        let eveningCalendar = CalendarService()
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: today)) {
            let lessons: [(String, Int, Int, String, String, String)] = [
                ("Tutor Time", 8, 0, "Z2.08 · Mr Banad", "#3B5BDB", "sch-tutor-time"),
                ("Computer Science", 8, 30, "Z2.09 · Miss Gjorgjev", "#0A84FF", "sch-computer-science"),
                ("Break", 11, 0, "", "#5E5CE6", "sch-break"),
                ("Maths", 11, 30, "Z2.10 · Mr Amado", "#8B5CF6", "sch-maths"),
                ("Geography", 14, 0, "Z2.04 · Miss D'agostino", "#32D74B", "sch-geography"),
            ]
            eveningCalendar.seedForPreview(lessons.enumerated().compactMap { index, item in
                guard let start = Calendar.current.date(bySettingHour: item.1, minute: item.2, second: 0, of: tomorrow) else { return nil }
                return CalendarEntry(
                    id: "evening-\(index)", title: item.0, start: start, end: start.addingTimeInterval(3600),
                    isAllDay: false, calendarName: "School", colorHex: item.4,
                    location: item.3.isEmpty ? nil : item.3, category: item.5
                )
            })
        }
        render(
            IslandTodayView(store: store, calendar: eveningCalendar, open: { _ in })
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: CGSize(width: 460, height: 420),
            to: url.appendingPathComponent("today-after-school.png")
        )

        // After the last lesson of a school day: "Done for today" and what
        // tomorrow starts with, one tap away (today's lessons are placed just
        // behind the clock so they have ended at any time of day).
        let doneCalendar = CalendarService()
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: today)) {
            let dayStart = Calendar.current.startOfDay(for: today)
            let earlier = max(dayStart.addingTimeInterval(60), today.addingTimeInterval(-2 * 3600))
            let later = max(dayStart.addingTimeInterval(120), today.addingTimeInterval(-1 * 3600))
            var slots: [(String, Date, TimeInterval, String, String, String)] = [
                ("Maths", earlier, 1800, "Z2.10", "#8B5CF6", "sch-maths"),
                ("Geography", later, 1500, "Z2.04", "#32D74B", "sch-geography"),
            ]
            if let first = Calendar.current.date(bySettingHour: 8, minute: 30, second: 0, of: tomorrow) {
                slots.append(("Computer Science", first, 3600, "Z2.09", "#0A84FF", "sch-computer-science"))
            }
            doneCalendar.seedForPreview(slots.enumerated().map { index, slot in
                CalendarEntry(
                    id: "done-\(index)", title: slot.0, start: slot.1, end: slot.1.addingTimeInterval(slot.2),
                    isAllDay: false, calendarName: "School", colorHex: slot.4, location: slot.3, category: slot.5
                )
            })
        }
        render(
            IslandTodayView(store: store, calendar: doneCalendar, open: { _ in })
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: CGSize(width: 460, height: 420),
            to: url.appendingPathComponent("today-done-for-today.png")
        )

        if let review = store.notes.first(where: { $0.text.hasPrefix("Review") }) {
            store.deleteNote(id: review.id)
            IslandNotesView.previewShowsUndo = true
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
                size: notchSize(),
                to: url.appendingPathComponent("notch-notes-undo.png")
            )
            IslandNotesView.previewShowsUndo = false
            store.undoNoteRemoval()
        }

        let trip = store.addNote(text: "Plan the Lisbon trip", dueAt: Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: Date())),
                                 dueHasTime: false, body: "Flights are cheapest on Tuesdays.\nAsk Sam about the flat.")
        store.updateNote(id: trip.id) {
            $0.checklist = [ChecklistItem(text: "Book flights", done: true), ChecklistItem(text: "Renew passport", done: true),
                            ChecklistItem(text: "Find a flat"), ChecklistItem(text: "Travel insurance"), ChecklistItem(text: "Pack")]
            let itinerary = FileManager.default.temporaryDirectory.appendingPathComponent("itinerary.pdf")
            try? Data("snapshot".utf8).write(to: itinerary)
            $0.attachments = [.link(URL(string: "https://www.tap.pt/lisbon")!), .file(itinerary)]
        }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-checklist.png")
        )
        // A static render can't scroll to the open card, so this one shows a short list.
        let fullList = store.notes
        store.notes = fullList.filter { $0.id == trip.id || $0.text.hasPrefix("Bring") }
        IslandNotesView.previewExpanded = trip.id
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-expanded.png")
        )
        IslandNotesView.previewExpanded = nil
        store.notes = fullList.filter { $0.id != trip.id }

        // Notes handed to agents: one Codex run still working, one Claude run finished.
        let seededSessions = AgentMonitor.shared.sessions
        let shop = FileManager.default.temporaryDirectory.appendingPathComponent("shop")
        try? FileManager.default.createDirectory(at: shop, withIntermediateDirectories: true)
        let handoffList = store.notes
        let launched = Date().addingTimeInterval(-240)
        AgentMonitor.shared.seedForPreview([
            AgentSession(id: "codex-h", tool: .codex, project: "shop", task: "Fix the flaky checkout test", activity: "Running swift test",
                         isWorking: true, startedAt: launched.addingTimeInterval(3), statusSince: launched.addingTimeInterval(3), repoPath: shop.path),
            AgentSession(id: "claude-h", tool: .claude, project: "shop", task: "Write the release notes", activity: nil,
                         isWorking: false, startedAt: launched.addingTimeInterval(2), statusSince: Date().addingTimeInterval(-30),
                         nativeSessionID: "preview-session", repoPath: shop.path),
        ])
        var flaky = IslandNote(text: "Fix the flaky checkout test", body: "Fails about 1 in 5 runs on CI.", sortIndex: 0)
        flaky.handoff = NoteHandoff(tool: "Codex", folder: shop.path, launchedAt: launched)
        var release = IslandNote(text: "Write the release notes for 1.1", sortIndex: 1)
        release.handoff = NoteHandoff(tool: "Claude Code", folder: shop.path, launchedAt: launched, sessionID: "preview-session")
        store.notes = [flaky, release] + handoffList.filter { $0.text.hasPrefix("Bring") }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-handoff.png")
        )
        IslandNotesView.previewHandoff = flaky.id
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-handoff-chooser.png")
        )
        IslandNotesView.previewHandoff = nil
        store.notes = handoffList
        AgentMonitor.shared.seedForPreview(seededSessions)

        // Enough notes for the search row, with #tags as chips; then filtered by one.
        let searchList = store.notes
        store.notes = [
            "Book the band for the party #party", "Order the cake #party", "Renew the car insurance #admin",
            "Send invoice to Northwind #work #admin", "Draft the Q4 plan #work", "Call the plumber", "Return the library books",
            "Pick up dry cleaning", "Water the plants",
        ].enumerated().map { IslandNote(text: $0.element, sortIndex: Double($0.offset)) }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-search.png")
        )
        IslandNotesView.previewTag = "admin"
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-tag.png")
        )
        IslandNotesView.previewTag = nil
        store.notes = searchList

        // The Done section with finish times: one pending note above three finished ones.
        let doneList = store.notes
        func finished(_ text: String, _ ago: TimeInterval) -> IslandNote {
            var note = IslandNote(text: text, isCompleted: true)
            note.completedAt = Date().addingTimeInterval(-ago)
            return note
        }
        store.notes = doneList.filter { $0.text.hasPrefix("Bring") } + [
            finished("Pack school bag", 2 * 3600), finished("Hand in the chemistry write-up", 25 * 60),
            finished("Print the bus timetable", 2 * 86_400),
        ]
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-done.png")
        )
        store.notes = doneList

        IslandNotesView.previewDraft = "call mum tomorrow 5pm"
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-compose.png")
        )
        IslandNotesView.previewDraft = nil

        store.notes = []
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-empty.png")
        )

        // Revision for the next test, with StudyEnhanced deck progress seeded so
        // the card renders the same on any machine. Seven filler assignments
        // push past the six-row homework budget, so the "+1 more" expander and
        // its expanded list render the same everywhere too.
        if Calendar.current.date(byAdding: .day, value: 3, to: today) != nil {
            // Fixed hours so the render doesn't drift with the wall clock.
            func seededDate(daysFromToday: Int, hour: Int) -> Date? {
                guard let day = Calendar.current.date(byAdding: .day, value: daysFromToday, to: today) else { return nil }
                return Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)
            }
            var homework: [CalendarEntry] = []
            if let testDate = seededDate(daysFromToday: 3, hour: 11) {
                homework.append(CalendarEntry(
                    id: "revision-test",
                    title: "Maths Cycle Test | Term 1 [Grade 11 A Level Mathematics (Year 1)]",
                    start: testDate, end: testDate.addingTimeInterval(3600),
                    isAllDay: false, calendarName: "School", colorHex: "#8B5CF6",
                    location: nil, category: "canvas-homework"
                ))
            }
            let fillers: [(String, String, Int, String, String)] = [
                ("Problem Set 3", "Computer Science", 2, "#0A84FF", "Grade 11 A Level Computer Science"),
                ("Rivers essay draft", "Geography", 3, "#32D74B", "Grade 11 A Level Geography"),
                ("Research log update", "Global Perspectives", 4, "#FF9F0A", "Grade 11 Global Perspectives"),
                ("Trig identities drill", "Mathematics", 5, "#8B5CF6", "Grade 11 A Level Mathematics (Year 1)"),
                ("Past paper 42", "Computer Science", 6, "#0A84FF", "Grade 11 A Level Computer Science"),
                ("Case study notes", "Geography", 7, "#32D74B", "Grade 11 A Level Geography"),
                ("Essay plan", "Global Perspectives", 8, "#FF9F0A", "Grade 11 Global Perspectives"),
            ]
            for (index, filler) in fillers.enumerated() {
                if let day = seededDate(daysFromToday: filler.2, hour: 17) {
                    homework.append(CalendarEntry(
                        id: "revision-filler-\(index)",
                        title: "\(filler.0) | \(filler.1) [\(filler.4)]",
                        start: day, end: day.addingTimeInterval(3600),
                        isAllDay: false, calendarName: "School", colorHex: filler.3,
                        location: nil, category: "canvas-homework"
                    ))
                }
            }
            CalendarService.shared.seedForPreview(homework)
        }
        RevisionService.shared.seedForPreview([
            RevisionTopic(id: "A Level|9709|P1-01-quadratics", stage: "A Level", subjectCode: "9709", title: "Quadratics", cardsDone: 0),
            RevisionTopic(id: "A Level|9709|01-differentiation", stage: "A Level", subjectCode: "9709", title: "Differentiation", cardsDone: 24),
        ])
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .homework),
            size: notchSize(),
            to: url.appendingPathComponent("notch-homework-revision.png")
        )

        let model = FloatingPlayerModel()
        render(FloatingPlayerView(model: model), size: PlayerSize.player.contentSize, to: url.appendingPathComponent("player.png"))
        model.size = .mini
        render(FloatingPlayerView(model: model), size: PlayerSize.mini.contentSize, to: url.appendingPathComponent("player-mini.png"))
        model.size = .expanded
        render(FloatingPlayerView(model: model), size: PlayerSize.expanded.contentSize, to: url.appendingPathComponent("player-expanded.png"))

        return true
    }

    private static func renderTodayScheduleFixtures(store: DroppyStore, to url: URL) {
        let calendar = Calendar.current
        guard let fixedNow = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 20)) else { return }
        let firstDay = calendar.startOfDay(for: fixedNow)

        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let dayStart = calendar.date(byAdding: .day, value: day, to: firstDay) ?? firstDay
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart) ?? dayStart
        }

        func lesson(_ id: String, _ title: String, day: Int = 0, start: (Int, Int), end: (Int, Int),
                    category: String, color: String, location: String? = nil) -> CalendarEntry {
            CalendarEntry(
                id: id, title: title,
                start: date(day, start.0, start.1), end: date(day, end.0, end.1),
                isAllDay: false, calendarName: "Synthetic School", colorHex: color,
                location: location, category: category
            )
        }

        func homework(_ id: String, _ title: String, subject: String, day: Int, _ hour: Int, _ minute: Int = 0) -> CalendarEntry {
            let due = date(day, hour, minute)
            return CalendarEntry(
                id: id, title: "\(title) [Grade 11 A Level \(subject)]",
                start: due, end: due,
                isAllDay: false, calendarName: "Synthetic School", colorHex: "#FF9F0A",
                location: nil, category: "canvas-homework"
            )
        }

        let longLessons = [
            lesson("fixture-physics", "Physics — Practical Investigation of Electric Potential, Capacitance and Circuits",
                   start: (8, 30), end: (9, 30), category: "sch-physics", color: "#FF453A", location: "Lab 3"),
            lesson("fixture-current", "A Level Mathematics — Pure Mathematics: Advanced Trigonometry, Functions and Modelling",
                   start: (9, 40), end: (10, 35), category: "sch-maths", color: "#8B5CF6", location: "Z2.10"),
            lesson("fixture-next", "A Level Computer Science — Data Structures, Algorithms and Advanced Programming Project",
                   start: (10, 45), end: (11, 35), category: "sch-computer-science", color: "#0A84FF", location: "Z2.09"),
            lesson("fixture-lunch", "Lunch", start: (12, 30), end: (13, 15), category: "sch-lunch", color: "#FF2D92"),
            lesson("fixture-geography", "Geography — Globalisation, Regeneration and Changing Places Fieldwork",
                   start: (14, 45), end: (15, 45), category: "sch-geography", color: "#32D74B", location: "Z2.04"),
        ]

        let mixedHomework = [
            homework("fixture-overdue-1", "Rivers essay final draft", subject: "Geography", day: 0, 8, 15),
            homework("fixture-overdue-2", "Trigonometry corrections", subject: "Mathematics (Year 1)", day: 0, 9, 50),
            homework("fixture-soon-1", "Programming project milestone", subject: "Computer Science", day: 0, 16, 30),
            homework("fixture-soon-2", "Case study comparison", subject: "Geography", day: 1, 9, 0),
            homework("fixture-soon-3", "Past paper timed section", subject: "Mathematics (Year 1)", day: 1, 17, 0),
        ]

        let dueSoonOnly = longLessons + [
            homework("fixture-one-soon", "Programming project milestone", subject: "Computer Science", day: 0, 16, 30)
        ]

        let emptyDayLookahead = [
            lesson("fixture-wed-maths", "Mathematics — Vectors and Proof", day: 2,
                   start: (8, 45), end: (9, 45), category: "sch-maths", color: "#8B5CF6", location: "Z2.10"),
            lesson("fixture-wed-physics", "Physics — Required Practical Analysis", day: 2,
                   start: (10, 0), end: (11, 0), category: "sch-physics", color: "#FF453A", location: "Lab 3"),
            lesson("fixture-wed-geography", "Geography — Changing Places", day: 2,
                   start: (11, 45), end: (12, 45), category: "sch-geography", color: "#32D74B", location: "Z2.04"),
        ]

        let topInset: CGFloat = 32
        let size = CGSize(width: ShelfMetrics.schoolWidth, height: ShelfMetrics.pageHeight(topInset: topInset))
        func renderSchedule(_ name: String, entries: [CalendarEntry], day: Date) {
            let service = CalendarService()
            service.seedForPreview(entries)
            render(
                IslandTodayView(store: store, calendar: service, open: { _ in }, initialDay: day, previewNow: fixedNow)
                    .padding(.top, topInset + 8)
                    .padding(.horizontal, ShelfMetrics.schoolInset)
                    .padding(.bottom, 22)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .background(IslandBackground(finish: .dynamic, cornerRadius: DroppyUI.rPanel)),
                size: size,
                to: url.appendingPathComponent(name)
            )
        }

        renderSchedule("schedule-today-mixed.png", entries: longLessons + mixedHomework, day: fixedNow)
        renderSchedule("schedule-today-due-soon.png", entries: dueSoonOnly, day: fixedNow)
        renderSchedule("schedule-empty-day.png", entries: emptyDayLookahead, day: date(1, 12))
    }

    private static func notchSize() -> CGSize {
        let geometry = NotchDetector.geometry()
        return CGSize(width: min(460, geometry.expandedFrame.width), height: geometry.expandedFrame.height)
    }

    /// A link, a real file, a file that is gone (Missing), code, a pinned line and a fresh copy.
    private static func addClipFixtures(to clipboard: ClipboardService) {
        // Oldest first: each one added lands in front of the last.
        let now = Date()
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        clipboard.addItem(ClipboardItem(type: .images, text: "/Users/example/Desktop/Screenshot 09.41.png", detail: "Copied file", date: ago(190)))
        clipboard.addItem(ClipboardItem(type: .files, text: "/etc/hosts", detail: "Added file", date: ago(64)))
        clipboard.addItem(ClipboardItem(type: .code, text: "git checkout -b feature/clips-files", detail: "Copied text", date: ago(21)))
        clipboard.addItem(ClipboardItem(type: .all, text: "Bring the calculator for Thursday’s maths test", detail: "Copied text", date: ago(14)))
        clipboard.addItem(ClipboardItem(type: .all, text: "#6E7BF2", detail: "Copied text", date: ago(9)))
        clipboard.addItem(ClipboardItem(type: .all, text: "https://getdroppy.app/island", detail: "Copied text", date: ago(6)))
        clipboard.addItem(ClipboardItem(
            type: .all, text: "Physics Chapter 4: electric potential and capacitance",
            detail: "Copied text", date: ago(2), isPinned: true
        ))
    }

    /// Synthetic today's-files rows: several types, one very long pt-PT name,
    /// plus yesterday/non-file entries that the page must leave out. The files
    /// themselves are disposable zero-byte fixtures, never user data.
    @discardableResult
    private static func addFilesFixtures(to clipboard: ClipboardService) -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyFilesSnapshot-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        let startOfToday = Calendar.current.startOfDay(for: now)
        // Never slip into yesterday near midnight: the populated render must be
        // populated at whatever hour the snapshot is taken.
        func ago(_ minutes: Double) -> Date { max(now.addingTimeInterval(-minutes * 60), startOfToday) }
        func fixture(_ name: String) -> String {
            let file = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: Data())
            }
            return file.path
        }
        let rows: [(String, Date)] = [
            ("orçamento-dezembro.xlsx", ago(190)),
            ("Apontamentos de Matemática 9709 — diferenciação implícita e taxas de variação.pdf", ago(74)),
            ("Relatório final de Geografia — erosão costeira, gestão do litoral e proteção das praias.pdf", ago(38)),
            ("roteiro-estudo.txt", ago(12)),
        ]
        for (name, date) in rows {
            clipboard.addItem(ClipboardItem(type: .files, text: fixture(name), detail: "Added file", date: date))
        }
        clipboard.addItem(ClipboardItem(type: .files, text: fixture("ontem.pdf"), detail: "Added file", date: startOfToday.addingTimeInterval(-1)))
        clipboard.addItem(ClipboardItem(type: .all, text: "Isto é texto, não um ficheiro", detail: "Copied text", date: ago(4)))
        return folder
    }

    /// `DROPPY_SNAPSHOT_WALLPAPER=<image>` lays a desktop under every render so
    /// the glass finishes can be judged (`GlassSnapshot`).
    private static let wallpaper: NSImage? = ProcessInfo.processInfo
        .environment["DROPPY_SNAPSHOT_WALLPAPER"].flatMap(NSImage.init(contentsOfFile:))

    /// The slice of the wallpaper under the notch: top centre, at the scale
    /// it has on a 1512-point-wide desktop.
    private static func notchSlice(of image: NSImage, size: CGSize) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = CGFloat(cg.width) / 1512
        let width = min(CGFloat(cg.width), size.width * scale)
        let height = min(CGFloat(cg.height), size.height * scale)
        let rect = CGRect(x: (CGFloat(cg.width) - width) / 2, y: 0, width: width, height: height).integral
        guard let slice = cg.cropping(to: rect) else { return nil }
        return NSImage(cgImage: slice, size: size)
    }

    /// Blurred and a little saturated, as glass bends the light behind it.
    /// Done in Core Image because the capture below (`cacheDisplay`) skips
    /// Core Animation filters, so a SwiftUI `.blur` would never show.
    private static func frosted(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(cg.width) / image.size.width * 14)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.4])
            .cropped(to: input.extent)
        guard let result = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: result, size: image.size)
    }

    private static func render<V: View>(_ view: V, size: CGSize, to url: URL) {
        let wallpaper = wallpaper.flatMap { notchSlice(of: $0, size: size) }
        GlassSnapshot.wallpaper = wallpaper.flatMap(frosted)
        GlassSnapshot.canvas = size
        let backdrop = wallpaper.map { image in
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: size.width, height: size.height, alignment: .top).clipped()
        }
        let hosting = NSHostingView(rootView: ZStack(alignment: .topLeading) {
            backdrop
            view
        }.environment(\.colorScheme, .dark))
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.setFrame(NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: size), display: true)
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        // Let SwiftUI settle (scroll layout, onAppear animations) before capture.
        for _ in 0..<6 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            print("snapshot failed: \(url.lastPathComponent)")
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
        window.orderOut(nil)
        print("wrote \(url.lastPathComponent)")
    }
}
