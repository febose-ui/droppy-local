import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderOpeningScenes(scene: Scene) {
        let url = scene.url

        let accountModel = SettingsModel()
        render(LocalAccountPane().environmentObject(accountModel).preferredColorScheme(.dark), size: CGSize(width: 704, height: 900), to: url.appendingPathComponent("settings-local-account.png"))
        render(IntroView(openIsland: {}, openSettings: {}), size: CGSize(width: 500, height: 460), to: url.appendingPathComponent("intro-welcome.png"))
    }
}
