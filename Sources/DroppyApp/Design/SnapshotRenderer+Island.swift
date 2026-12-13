import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderIslandOverview(scene: Scene) {
        let store = scene.store
        let island = scene.island
        let screenModel = scene.screenModel
        let geometry = scene.geometry
        let url = scene.url
        func renderPill(_ size: CGSize, _ name: String) { scene.renderPill(size, name) }

        scene.renderPill(scene.compactSize, "notch-compact.png")

        // Fixed fixtures, so the render never shows what's really running.
        let agentsNow = SnapshotRenderer.fixtureNow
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

        scene.agentsNow = agentsNow
    }
}
