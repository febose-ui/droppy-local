import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderOpeningScenes(scene: Scene) {
        let url = scene.url

        let accountModel = SettingsModel()
        let xlargeType = ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_XLARGE_TYPE"] == "1"
        DroppyUI.updateTypeScale(xlargeType ? .accessibility3 : .large)
        render(
            LocalAccountPane()
                .environmentObject(accountModel)
                .background(SettingsMetrics.background)
                .preferredColorScheme(.dark),
            size: CGSize(width: 704, height: 900),
            to: url.appendingPathComponent("settings-local-account.png")
        )
        render(IntroView(openIsland: {}, openSettings: {}), size: CGSize(width: 500, height: xlargeType ? 660 : 460), to: url.appendingPathComponent("intro-welcome.png"))
        render(WhatsNewView(version: "1.0.0", close: {}).preferredColorScheme(.dark), size: CGSize(width: 380, height: 560), to: url.appendingPathComponent("whats-new.png"))

        // The route→pane mapper exists so review captures can draw any pane
        // offscreen; these scenes give the matrix the same coverage of the
        // high-traffic panes the island pages already had.
        let paneSize = CGSize(width: 704, height: 900)
        for (route, name) in [
            (SettingsRoute.general, "settings-general"),
            (SettingsRoute.store, "settings-droplet-store"),
            (SettingsRoute.clipboard, "settings-clipboard"),
            (SettingsRoute.shortcuts, "settings-shortcuts"),
            (SettingsRoute.shelf, "settings-shelf"),
            (SettingsRoute.basket, "settings-basket"),
            (SettingsRoute.usage, "settings-usage"),
            (SettingsRoute.lockScreen, "settings-lock-screen"),
            (SettingsRoute.liveActivities, "settings-live-activities"),
            (SettingsRoute.about, "settings-about"),
            (SettingsRoute.integrations, "settings-integrations"),
            (SettingsRoute.appearance, "settings-appearance"),
            (SettingsRoute.permissions, "settings-permissions"),
        ] {
            render(
                SettingsRootView.pane(route, model: accountModel, store: scene.store, version: "1.0.0", onReplayIntro: {})
                    .environmentObject(accountModel)
                    .background(SettingsMetrics.background)
                    .preferredColorScheme(.dark),
                size: paneSize,
                to: url.appendingPathComponent("\(name).png")
            )
        }
    }
}
