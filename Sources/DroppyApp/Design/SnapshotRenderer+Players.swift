import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderPlayerScenes(scene: Scene) {
        let url = scene.url

        let model = FloatingPlayerModel()
        render(FloatingPlayerView(model: model), size: PlayerSize.player.contentSize, to: url.appendingPathComponent("player.png"))
        model.size = .mini
        render(FloatingPlayerView(model: model), size: PlayerSize.mini.contentSize, to: url.appendingPathComponent("player-mini.png"))
        model.size = .expanded
        render(FloatingPlayerView(model: model), size: PlayerSize.expanded.contentSize, to: url.appendingPathComponent("player-expanded.png"))
    }
}
