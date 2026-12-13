import AppKit
import CoreAudio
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

    /// Regression: every output/input device switch used to register a new
    /// CoreAudio listener without removing the old one, so listeners piled up
    /// in the audio server for the life of the process. `AudioDeviceWatch`
    /// removes the previous registration before watching a new device.
    func testSwitchingTheWatchedAudioDeviceRemovesTheOldListener() {
        var added: [AudioObjectID] = []
        var removed: [AudioObjectID] = []
        let watch = AudioDeviceWatch(
            add: { device, _, _, _ in added.append(device); return noErr },
            remove: { device, _, _, _ in removed.append(device); return noErr }
        )
        let property = AudioObjectPropertyAddress(mSelector: 1, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        for device: AudioObjectID in [10, 20, 30] {
            watch.watch(device, property) { _, _ in }
        }
        XCTAssertEqual(added, [10, 20, 30])
        XCTAssertEqual(removed, [10, 20], "each device switch must remove the previous listener")
        XCTAssertEqual(watch.device, 30)
        watch.unwatch()
        XCTAssertEqual(removed, [10, 20, 30])
        XCTAssertNil(watch.device)
    }

    /// A failed add registers nothing, so a later switch must not try to
    /// remove a listener that was never installed.
    func testAFailedAudioWatchAddLeavesNothingToRemove() {
        var removed: [AudioObjectID] = []
        var attempts = 0
        let watch = AudioDeviceWatch(
            add: { _, _, _, _ in attempts += 1; return OSStatus(-1) },
            remove: { device, _, _, _ in removed.append(device); return noErr }
        )
        let property = AudioObjectPropertyAddress(mSelector: 1, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        watch.watch(99, property) { _, _ in }
        XCTAssertEqual(attempts, 1)
        XCTAssertNil(watch.device)
        watch.watch(5, property) { _, _ in }
        XCTAssertTrue(removed.isEmpty, "nothing was ever registered, so nothing may be removed")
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

    /// Regression: the Live Activities switch used to gate only the visible
    /// post while the DisplayServices sample ran forever. The watcher itself
    /// now starts/stops with the setting, preferring push notifications over polling.
    func testBrightnessWatcherFollowsItsSettingsSwitch() {
        let defaults = TestDefaults.make().defaults
        defer { TestDefaults.removeAll() }
        let center = LiveActivityCenter()
        center.defaults = defaults
        center.brightnessAvailable = true

        center.updateBrightnessWatcher()
        XCTAssertTrue(center.brightnessWatcherIsActive, "brightness is a legacy default-on alert")

        defaults.set(false, forKey: LiveActivityKeys.full(LiveActivityKeys.brightness))
        center.updateBrightnessWatcher()
        XCTAssertFalse(center.brightnessWatcherIsActive, "turning the card off must stop the watcher")

        defaults.set(true, forKey: LiveActivityKeys.full(LiveActivityKeys.brightness))
        center.updateBrightnessWatcher()
        XCTAssertTrue(center.brightnessWatcherIsActive)

        defaults.set(false, forKey: LiveActivityKeys.full(LiveActivityKeys.brightness))
        center.updateBrightnessWatcher()
        XCTAssertFalse(center.brightnessWatcherIsActive)
    }

    func testBrightnessWatcherStaysOffWhenDisplayServicesIsUnavailable() {
        let defaults = TestDefaults.make().defaults
        defer { TestDefaults.removeAll() }
        let center = LiveActivityCenter()
        center.defaults = defaults
        center.brightnessAvailable = false
        center.updateBrightnessWatcher()
        XCTAssertFalse(center.brightnessWatcherIsActive)
    }

    /// Regression: Core Audio property reads are synchronous IPC. They are
    /// normally cheap, but a measured read on this Mac spiked to 73 ms; on the
    /// main actor that is several dropped frames at 60 Hz and even more at
    /// 120 Hz. Device-change and volume/mic callbacks therefore only schedule
    /// detached snapshots; view tooltips and output switching use the same
    /// off-main helpers.
    func testCoreAudioHardwareWorkStaysOffTheMainActor() throws {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var centerSource = ""
        var musicSource = ""
        var pickerSource = ""
        for _ in 0..<6 {
            let center = directory.appendingPathComponent("Sources/DroppyApp/Services/LiveActivityCenter.swift")
            let music = directory.appendingPathComponent("Sources/DroppyApp/Views/Shelf/ShelfMusicPage.swift")
            let picker = directory.appendingPathComponent("Sources/DroppyApp/Services/Media/OutputPickerSheet.swift")
            if FileManager.default.fileExists(atPath: center.path),
               FileManager.default.fileExists(atPath: music.path),
               FileManager.default.fileExists(atPath: picker.path) {
                let serviceDirectory = center.deletingLastPathComponent()
                let centerParts = try FileManager.default.contentsOfDirectory(atPath: serviceDirectory.path)
                    .filter { $0 == "LiveActivityCenter.swift" || ($0.hasPrefix("LiveActivityCenter+") && $0.hasSuffix(".swift")) }
                    .sorted()
                centerSource = try centerParts.map { try String(contentsOf: serviceDirectory.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
                let shelfDirectory = music.deletingLastPathComponent()
                let musicParts = try FileManager.default.contentsOfDirectory(atPath: shelfDirectory.path)
                    .filter { $0 == "ShelfMusicPage.swift" || ($0.hasPrefix("ShelfMusicPage+") && $0.hasSuffix(".swift")) }
                    .sorted()
                musicSource = try musicParts.map { try String(contentsOf: shelfDirectory.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
                pickerSource = try String(contentsOf: picker, encoding: .utf8)
                break
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTAssertFalse(centerSource.isEmpty, "LiveActivityCenter source not found")
        XCTAssertFalse(musicSource.isEmpty, "ShelfMusicPage source not found")
        XCTAssertFalse(pickerSource.isEmpty, "OutputPickerSheet source not found")

        func body(of signature: String, in source: String, file: StaticString = #filePath, line: UInt = #line) -> String? {
            guard let start = source.range(of: signature) else { return nil }
            var depth = 0
            var started = false
            var end = start.upperBound
            while end < source.endIndex {
                let ch = source[end]
                if ch == "{" { depth += 1; started = true }
                if ch == "}" {
                    depth -= 1
                    if started && depth == 0 {
                        return String(source[start.lowerBound...end])
                    }
                }
                end = source.index(after: end)
            }
            return nil
        }

        for signature in ["func refreshAudio(announceOutput: Bool)",
                          "func volumeChanged(on device: AudioObjectID)",
                          "func micChanged(on device: AudioObjectID)"] {
            let body = try XCTUnwrap(body(of: signature, in: centerSource), "missing \(signature)")
            XCTAssertTrue(body.contains("StructuredOffMain.immediate"), "\(signature) must move Core Audio IPC through the owned structured off-main hop")
            XCTAssertFalse(body.contains("AudioObjectGetPropertyData"), "\(signature) must not read hardware synchronously on the main actor")
        }
        XCTAssertFalse(musicSource.contains("AudioOutput.currentDeviceName()"),
                       "view bodies must not perform a synchronous Core Audio read for a tooltip")
        XCTAssertTrue(musicSource.contains("AudioOutput.cachedSnapshotOffMain()"), "the Music page reads the output off the main actor")
        XCTAssertTrue(pickerSource.contains("AudioOutput.setDefaultOffMain"))
        XCTAssertFalse(pickerSource.contains("AudioOutput.setDefault(id)"),
                       "switching outputs is a synchronous Core Audio write and must be detached")
    }
}
