import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class LiveActivitiesTests: XCTestCase {
    private func activity(_ title: String,
                          kind: ActivityKind = .generic,
                          symbol: String = "bell.fill") -> LiveActivityCenter.Activity {
        LiveActivityCenter.Activity(symbol: symbol, tint: "#FFFFFF", title: title, kind: kind)
    }

    func testSizeFormattingUsesBinaryUnitsWithoutLocaleNoise() {
        XCTAssertEqual(DownloadSizeFormatter.string(bytes: 0), "0 B")
        XCTAssertEqual(DownloadSizeFormatter.string(bytes: 512), "512 B")
        XCTAssertEqual(DownloadSizeFormatter.string(bytes: 1024), "1 KB")
        XCTAssertEqual(DownloadSizeFormatter.string(bytes: 1536), "1.5 KB")
        XCTAssertEqual(DownloadSizeFormatter.string(bytes: 1024 * 1024), "1 MB")
        XCTAssertEqual(DownloadSizeFormatter.string(bytes: 5 * 1024 * 1024), "5 MB")
        XCTAssertEqual(DownloadSizeFormatter.string(bytes: 1024 * 1024 * 1024), "1 GB")
    }

    func testDownloadNameFilteringIgnoresPartsAndTildes() {
        XCTAssertTrue(DownloadFilter.isSettled("notes.pdf"))
        XCTAssertFalse(DownloadFilter.isSettled("notes.pdf.download"))
        XCTAssertFalse(DownloadFilter.isSettled("notes.pdf.crdownload"))
        XCTAssertFalse(DownloadFilter.isSettled("notes.pdf.part"))
        XCTAssertFalse(DownloadFilter.isSettled(".notes.pdf"))
        XCTAssertFalse(DownloadFilter.isSettled("notes.pdf~"))
        XCTAssertEqual(
            DownloadFilter.newSettledNames(before: ["old.txt"], after: ["old.txt", "b.pdf", "a.pdf", "x.crdownload"]),
            ["a.pdf", "b.pdf"]
        )
    }

    func testBluetoothBatteryParsingUsesOnlyPublicPropertyNames() {
        let properties: [String: Any] = ["DeviceName": "AirPods Pro", "BatteryPercent": NSNumber(value: 78)]
        XCTAssertEqual(BluetoothBatteryParser.level(from: properties), 78)
        XCTAssertEqual(BluetoothBatteryParser.name(from: properties), "AirPods Pro")
        XCTAssertEqual(BluetoothBatteryParser.device(from: properties),
                       BluetoothBattery.Device(name: "AirPods Pro", level: 78))
        XCTAssertEqual(BluetoothBatteryParser.level(from: ["BatteryLevel": NSNumber(value: 21)]), 21)
        XCTAssertNil(BluetoothBatteryParser.level(from: ["BatteryPercent": NSNumber(value: 140)]))
        XCTAssertNil(BluetoothBatteryParser.device(from: ["BatteryPercent": NSNumber(value: 40)]))
    }

    func testPriorityPutsDownloadsRecordingAndApprovalsFirst() {
        let ordinary = activity("ordinary")
        let download = activity("download", kind: .download)
        let approval = activity("approval", symbol: "hand.raised.fill")
        let recording = activity("recording", kind: .screenRecording)
        let ordered = LiveActivityPriority.ordered([ordinary, download, approval, recording])
        XCTAssertEqual(ordered.map(\.title), ["download", "approval", "recording", "ordinary"])
    }

    func testQueueCapsAtFourAndKeepsHighestPriorityInPrimarySeat() {
        var queue: [LiveActivityCenter.Activity] = []
        for index in 0..<6 { queue = LiveActivityQueue.inserting(activity("\(index)"), into: queue, capacity: 4) }
        XCTAssertEqual(queue.count, 4)

        let landed = activity("landed", kind: .download)
        queue = LiveActivityQueue.inserting(landed, into: queue, capacity: 4)
        XCTAssertEqual(queue.count, 4)
        XCTAssertEqual(queue.first?.title, "landed")
        XCTAssertFalse(queue.contains { $0.title == "3" })
    }

    func testDeniedPermissionCopyIsHonestAndOffersSettings() {
        XCTAssertEqual(WifiNameCopy.detail(for: .denied(missingUsageKey: false)), "Location access needed")
        XCTAssertEqual(WifiNameCopy.detail(for: .denied(missingUsageKey: true)), "Location access needed")
        XCTAssertTrue(WifiNameCopy.needsSettingsAction(.denied(missingUsageKey: true)))
        XCTAssertEqual(WifiNameCopy.detail(for: .name("Studio")), "Connected · Studio")
        XCTAssertNil(WifiNameCopy.detail(for: .unavailable))
        XCTAssertFalse(WifiNameCopy.needsSettingsAction(.name("Studio")))
    }

    func testDisabledKeyPostsNothing() {
        let defaults = TestDefaults.make().defaults
        defer { TestDefaults.removeAll() }
        defaults.set("Show all", forKey: "settings.live.fullscreen")
        defaults.set(false, forKey: LiveActivityKeys.full(LiveActivityKeys.downloads))
        let center = LiveActivityCenter()
        center.defaults = defaults
        center.post(LiveActivityKeys.downloads, symbol: "arrow.down.circle.fill", tint: "#34D399", title: "report.pdf")
        XCTAssertNil(center.current)
        XCTAssertTrue(center.queue.isEmpty)
    }

    func testNewKeysAreOffByDefaultAndLegacyAlertsStillPost() {
        let defaults = TestDefaults.make().defaults
        defer { TestDefaults.removeAll() }
        defaults.set("Show all", forKey: "settings.live.fullscreen")
        let center = LiveActivityCenter()
        center.defaults = defaults
        center.post(LiveActivityKeys.screenRecording, symbol: "rectangle.on.rectangle.angled", tint: "#FF453A", title: "Recording")
        XCTAssertNil(center.current, "a new reader must not post until the owner turns it on")
        center.post("volume", symbol: "speaker.wave.2.fill", tint: "#FFFFFF", title: "Volume", level: 0.4)
        XCTAssertEqual(center.current?.title, "Volume")
        XCTAssertEqual(center.queue.count, 1)
    }

    func testKeyboardBrightnessReportsUnsupportedInsteadOfDeadSwitch() {
        XCTAssertFalse(KeyboardBrightnessReader.supported)
        XCTAssertNil(KeyboardBrightnessReader.level())
        XCTAssertEqual(KeyboardBrightnessReader.unsupportedText,
                       "Coming later — macOS does not expose keyboard backlight brightness publicly")
    }

    func testScreenRecordingDetectionIsHintNotProofAndStopIsGated() {
        let windows: [[String: Any]] = [
            [kCGWindowOwnerName as String: "QuickTime Player", kCGWindowIsOnscreen as String: true],
            [kCGWindowOwnerName as String: "Finder", kCGWindowIsOnscreen as String: true],
            [kCGWindowOwnerName as String: "OBS", kCGWindowIsOnscreen as String: false],
        ]
        let recorders = ScreenRecordingDetector.detect(
            from: windows,
            knownBundleIDs: ["com.apple.QuickTimePlayerX", "com.obsproject.obs-studio"]
        ) { name in
            name == "QuickTime Player" ? "com.apple.QuickTimePlayerX"
                : name == "OBS" ? "com.obsproject.obs-studio" : nil
        }
        XCTAssertEqual(recorders.map(\.owner), ["QuickTime Player"])
        XCTAssertFalse(ScreenRecordingDetector.canStop(recorders[0], ownBundleID: "com.apple.QuickTimePlayerX"))
        XCTAssertTrue(ScreenRecordingDetector.detail(for: recorders).contains("can't stop"))

        let own = ScreenRecordingDetector.Recorder(owner: "Droppy", bundleID: "local.febose.droppy")
        ScreenRecordingReader.ownsPubliclyStoppableStream = true
        defer { ScreenRecordingReader.ownsPubliclyStoppableStream = false }
        XCTAssertTrue(ScreenRecordingDetector.canStop(own, ownBundleID: "local.febose.droppy"))
        XCTAssertEqual(ScreenRecordingDetector.detail(for: [own], ownBundleID: "local.febose.droppy"),
                       "Droppy can stop this recording")
    }

    /// Regression: the closed pill's live-activity action buttons used
    /// hard-coded English titles ("Eject"/"Settings"/"Stop") even though all
    /// three keys have pt-PT values and the rest of the pill localizes. They
    /// now resolve through `L10n`.
    func testLiveActivityActionLabelsFollowTheActiveLanguage() {
        let actions: [ActivityAction] = [
            .eject(URL(fileURLWithPath: "/tmp/droppy-volume")),
            .openSettings,
            .stopScreenRecording,
        ]
        let keys = ["Eject", "Settings", "Stop"]
        for (action, key) in zip(actions, keys) {
            XCTAssertEqual(action.localizedLabel, key, "English falls back to the key")
        }
        L10n.applyOverride("pt-PT")
        defer { L10n.applyOverride(nil) }
        for (action, key) in zip(actions, keys) {
            XCTAssertEqual(action.localizedLabel, L10n.s(key), "\(key) must follow the active language")
            XCTAssertNotEqual(action.localizedLabel, key, "\(key) must not stay English under pt-PT")
        }
    }
}
