import AppKit
import CoreAudio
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

        // The island output picker has distinct hardware-read states. Render
        // them with fixture devices so the matrix never depends on the host's
        // sound hardware.
        let outputs = [
            AudioOutput.Device(id: 101, name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn),
            AudioOutput.Device(id: 102, name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth),
            AudioOutput.Device(id: 103, name: "Studio Display", transport: kAudioDeviceTransportTypeDisplayPort),
        ]
        // In the product this overlay sits over the black island. Give the
        // standalone render the same backdrop: its glass surface is translucent
        // by design and is illegible on the harness's empty white canvas.
        func pickerScene(_ content: OutputPickerContent, height: CGFloat) -> some View {
            ZStack {
                Color.black
                content
            }
            .frame(width: 360, height: height)
        }
        render(pickerScene(OutputPickerContent(devices: [], currentID: nil, loadFailed: false, onClose: {}), height: 220),
               size: CGSize(width: 360, height: 220), to: url.appendingPathComponent("output-picker-loading.png"))
        render(pickerScene(OutputPickerContent(devices: [], currentID: nil, loadFailed: true, onClose: {}), height: 220),
               size: CGSize(width: 360, height: 220), to: url.appendingPathComponent("output-picker-empty.png"))
        render(pickerScene(OutputPickerContent(devices: outputs, currentID: 101, loadFailed: false, onClose: {}), height: 280),
               size: CGSize(width: 360, height: 280), to: url.appendingPathComponent("output-picker-populated.png"))
    }
}
