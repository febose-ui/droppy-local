import AppKit
import SwiftUI

extension SnapshotRenderer {
    /// Pulse's launcher is opened by a hotkey, so it never appeared in the
    /// snapshot matrix. It renders from fixed candidates and its own
    /// preferences domain: no Spotlight query, no real clipboard, no desktop.
    static func renderLauncherScene(scene: Scene) {
        let domain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotLauncher").path ?? "DroppyApp.SnapshotLauncher"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }

        let center = LauncherCenter(defaults: defaults, appRecordsLoader: { [] })
        center.clipItems = { [] }
        center.windowEntries = { [] }
        let candidates: [LauncherCandidate] = [
            LauncherCandidate(
                id: "droppy", title: "Droppy Local", subtitle: "Application",
                keywords: "island notch clipboard", symbol: "app.fill",
                group: .apps, kind: .app, payload: .app(path: "/Applications/Droppy Local.app")
            ),
            LauncherCandidate(
                id: "dropbox", title: "Dropbox", subtitle: "Application",
                keywords: "files sync", symbol: "app.fill",
                group: .apps, kind: .app, payload: .app(path: "/Applications/Dropbox.app")
            ),
            LauncherCandidate(
                id: "recipes", title: "Drop Recipes", subtitle: "Converter",
                keywords: "transform images batch resize", symbol: "wand.and.stars",
                group: .settings, kind: .settingsPane,
                payload: .settingsPane(route: SettingsRoute.converter.rawValue)
            ),
            LauncherCandidate(
                id: "clipboard", title: "Clipboard", subtitle: "Settings",
                keywords: "history clips copies", symbol: "clipboard",
                group: .settings, kind: .settingsPane,
                payload: .settingsPane(route: SettingsRoute.clipboard.rawValue)
            ),
            LauncherCandidate(
                id: "history", title: "recent-batches.v1.json",
                subtitle: "~/Library/Application Support/Droppy Local/DropRecipes",
                symbol: "doc", group: .files, kind: .file,
                payload: .file(path: "/Users/example/Library/Application Support/Droppy Local/DropRecipes/recent-batches.v1.json")
            ),
            LauncherCandidate(
                id: "note", title: "Drop the release notes by Friday",
                subtitle: "Clips · 2 min. ago", symbol: "clipboard",
                group: .clips, kind: .clip, payload: .clip(id: "fixture-clip")
            ),
        ]
        center.seedForPreview(
            sections: LauncherSources.grouped(LauncherRanking.ranked(candidates, query: "drop")),
            query: "drop"
        )
        render(
            LauncherView(center: center, onClose: {}),
            size: CGSize(width: 640, height: 460),
            to: scene.url.appendingPathComponent("launcher.png")
        )
    }
}
