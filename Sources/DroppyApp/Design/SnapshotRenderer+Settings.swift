import AppKit
import SwiftUI

extension SnapshotRenderer {
    /// Every Settings destination rendered by the display-variant matrix.
    /// Keeping the table beside the renderer lets tests fail when a new pane
    /// is added without visual coverage.
    static let settingsMatrixScenes: [(route: SettingsRoute, name: String)] = [
        (.general, "settings-general"),
        (.account, "settings-local-account"),
        (.usage, "settings-usage"),
        (.store, "settings-droplet-store"),
        (.shelf, "settings-shelf"),
        (.basket, "settings-basket"),
        (.clipboard, "settings-clipboard"),
        (.lockScreen, "settings-lock-screen"),
        (.shortcuts, "settings-shortcuts"),
        (.liveActivities, "settings-live-activities"),
        (.about, "settings-about"),
        (.audioControl, "settings-audio-control"),
        (.converter, "settings-converter"),
        (.dropletsParity, "settings-droplets-parity"),
        (.integrations, "settings-integrations"),
        (.appearance, "settings-appearance"),
        (.permissions, "settings-permissions"),
    ]

    static func renderOpeningScenes(scene: Scene) {
        let url = scene.url

        let accountModel = SettingsModel()
        let xlargeType = ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_XLARGE_TYPE"] == "1"
        DroppyUI.updateTypeScale(xlargeType ? .accessibility3 : .large)
        render(IntroView(openIsland: {}, openSettings: {}), size: CGSize(width: 500, height: xlargeType ? 660 : 460), to: url.appendingPathComponent("intro-welcome.png"))
        render(WhatsNewView(version: "1.0.0", close: {}).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 380, height: 560), to: url.appendingPathComponent("whats-new.png"))

        // The route→pane mapper exists so review captures can draw any pane
        // offscreen; these scenes give the matrix the same coverage of the
        // high-traffic panes the island pages already had.
        let paneSize = CGSize(width: 704, height: 900)
        for (route, name) in settingsMatrixScenes {
            // SettingsWindow uses darkAqua even on a light desktop.
            render(
                SettingsRootView.pane(route, model: accountModel, store: scene.store, version: "1.0.0", onReplayIntro: {})
                    .environmentObject(accountModel)
                    .background(SettingsMetrics.background)
                    .environment(\.colorScheme, .dark),
                size: paneSize, colorScheme: .dark,
                to: url.appendingPathComponent("\(name).png")
            )
        }
    }
}
