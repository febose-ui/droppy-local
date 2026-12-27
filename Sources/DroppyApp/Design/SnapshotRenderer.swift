import AppKit
import SwiftUI

/// Renders the app's surfaces to PNGs without showing a window.
/// Used for design review: `DROPPY_SNAPSHOT_DIR=/tmp/shots swift run`.
@MainActor
enum SnapshotRenderer {
    /// Monday 7 December 2026, 10:20 UTC. Snapshot fixtures derive every
    /// relative date from this one instant; the renderer also injects it as
    /// `snapshotNow`, so two clean matrix passes cannot disagree about clocks.
    static let fixtureNow = Date(timeIntervalSince1970: 1_796_643_600)

    static func runIfRequested() -> Bool {
        guard let dir = ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_DIR"] else { return false }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: snapshotColorScheme() == .dark ? .darkAqua : .aqua)

        let previewDomain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotPreview").path ?? "DroppyApp.SnapshotPreview"
        let previewDefaults = UserDefaults(suiteName: previewDomain)!
        previewDefaults.removePersistentDomain(forName: previewDomain)
        defer { previewDefaults.removePersistentDomain(forName: previewDomain) }
        let store = DroppyStore(defaults: previewDefaults)
        SystemStatsService.shared.seedForPreview()
        BrightnessState.shared.seedForPreview(level: 0.82)
        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_SCHEDULE_ONLY"] == "1" {
            renderTodayScheduleFixtures(store: store, to: url)
            return true
        }

        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_USAGE_ONLY"] == "1" {
            renderUsageStates(to: url)
            return true
        }
        seedNoteFixtures(in: store)
        let scene = Scene(url: url, store: store)
        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_CLIPS_ONLY"] == "1" {
            scene.island.isExpanded = true
            renderClipAndFileScenes(scene: scene)
            return true
        }
        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_AGENTS_ONLY"] == "1" {
            scene.island.isExpanded = true
            renderAgentScenes(scene: scene)
            return true
        }
        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_SETTINGS_ONLY"] == "1" {
            renderOpeningScenes(scene: scene)
            return true
        }
        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_PLAYERS_ONLY"] == "1" {
            renderPlayerScenes(scene: scene)
            return true
        }
        if ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_NOTES_ONLY"] == "1" {
            scene.island.isExpanded = true
            renderNotesScenes(scene: scene)
            return true
        }
        renderOpeningScenes(scene: scene)

        // Agents and laps are fixtures from the first render on, so no PNG
        // ever shows a real session, prompt or lap.
        AgentMonitor.shared.seedForPreview([])
        AgentHub.shared.seedForPreview(sessions: [], pending: [])

        renderIslandOverview(scene: scene)
        renderAgentScenes(scene: scene)
        renderClipAndFileScenes(scene: scene)
        renderUtilityScenes(scene: scene)
        renderLauncherScene(scene: scene)
        renderBasketScene(scene: scene)
        renderSheetScenes(scene: scene)
        renderCalendarScenes(scene: scene)
        renderTodayScheduleFixtures(store: store, to: url)
        renderNotesScenes(scene: scene)
        renderHomeworkRevisionScene(scene: scene)
        renderPlayerScenes(scene: scene)
        renderTransformScenes(scene: scene)
        renderUsageStates(to: url)
        return true
    }

    /// Due dates relative to now, so the chips read Overdue / Today / Tomorrow on any day.
    private static func seedNoteFixtures(in store: DroppyStore) {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: fixtureNow)
        let laterToday = min(cal.date(byAdding: .hour, value: 2, to: fixtureNow)!, cal.date(bySettingHour: 23, minute: 0, second: 0, of: fixtureNow)!)
        store.notes = [
            IslandNote(text: "Bring notes for tomorrow’s class", isImportant: true, sortIndex: 0),
            IslandNote(text: "Review the geography case study", dueAt: cal.date(byAdding: .day, value: -1, to: startOfToday), dueHasTime: false, sortIndex: 1),
            IslandNote(text: "Email Mr Patel about the mock exam date and whether the practice papers are on Canvas",
                       dueAt: cal.date(bySetting: .minute, value: 0, of: laterToday), sortIndex: 2),
            IslandNote(text: "Book the dentist", dueAt: cal.date(byAdding: .day, value: 1, to: startOfToday), dueHasTime: false, sortIndex: 3),
            IslandNote(text: "Pack school bag", isCompleted: true, completedAt: fixtureNow.addingTimeInterval(-2 * 3600), sortIndex: 4)
        ]
    }
}
