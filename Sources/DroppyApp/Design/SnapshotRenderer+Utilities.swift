import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderUtilityScenes(scene: Scene) {
        let store = scene.store
        let url = scene.url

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

        let xlargeType = ProcessInfo.processInfo.environment["DROPPY_SNAPSHOT_XLARGE_TYPE"] == "1"
        DroppyUI.updateTypeScale(xlargeType ? .accessibility3 : .large)
        // Wide battery + memory values are deliberate: the stats strip must
        // remain readable on a large-memory Mac rather than depending on the
        // host that happens to render the matrix.
        let statsFixture = SystemStatsService(
            batteryReader: { BatterySnapshot(hasBattery: true, level: 82, isCharging: true, isPluggedIn: true, timeRemainingMinutes: 34) },
            cpuReader: { 0.12 },
            memoryReader: { MemorySnapshot(usedBytes: 23_690_000_000, totalBytes: 68_719_476_736) },
            startPolling: false
        )
        for (page, name) in [(CommandCenterPage.playback, "menu"),
                             (.system, "menu-system"),
                             (.tools, "menu-tools")] {
            render(
                MenuBarPopupView(store: store, displays: DisplaySummary(), stats: statsFixture,
                                 commandCenterPage: page, onShowNotch: {}, onQuit: {}),
                size: CGSize(width: 360, height: xlargeType ? 740 : 600),
                to: url.appendingPathComponent("\(name).png")
            )
        }
        // The list and focus layouts are user choices; render the System page
        // in both so a different tile shape cannot hide a clipping bug.
        for (layout, name) in [(CommandCenterLayout.list, "menu-system-list"),
                               (.focus, "menu-system-focus")] {
            let domain = AppRuntime.review?.root
                .appendingPathComponent("DroppyApp.SnapshotCommandCenter-\(layout.rawValue)").path
                ?? "DroppyApp.SnapshotCommandCenter-\(layout.rawValue)"
            let defaults = UserDefaults(suiteName: domain)!
            defaults.removePersistentDomain(forName: domain)
            defer { defaults.removePersistentDomain(forName: domain) }
            let model = CommandCenterModel(defaults: defaults)
            model.setLayout(layout)
            render(
                MenuBarPopupView(store: store, displays: DisplaySummary(), stats: statsFixture, commandCenterModel: model,
                                 commandCenterPage: .system, onShowNotch: {}, onQuit: {}),
                size: CGSize(width: 360, height: xlargeType ? 740 : 600),
                to: url.appendingPathComponent("\(name).png")
            )
        }

        render(
            IslandBackground(finish: .dynamic, cornerRadius: 24, tint: .blue, artwork: DropletArtwork.appIcon)
                .frame(width: 460, height: 140),
            size: CGSize(width: 460, height: 140),
            to: url.appendingPathComponent("island-tinted.png")
        )
    }
}
