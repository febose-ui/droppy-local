import AppKit
import Combine
import CoreAudio
import Network

/// Short-lived messages shown on the closed notch. Everything here comes from
/// public system APIs, so nothing needs a permission the app doesn't have.
@MainActor
final class LiveActivityCenter: ObservableObject {
    static let shared = LiveActivityCenter()

    struct Activity: Identifiable, Equatable {
        let id = UUID()
        let symbol: String
        let tint: String
        let title: String
        var detail: String?
        var level: Double?
        var ejectVolume: URL?
        /// An agent's app ("Claude Code"): the pill shows its icon, not `symbol`.
        var tool: String?
        /// Drives the primary seat of the compact rail.
        var kind: ActivityKind = .generic
        /// Only actions with a real public mechanism are ever set.
        var action: ActivityAction?
    }

    /// The primary seat. Kept as `current` so every existing sink and the
    /// single-activity fallback continue to work unchanged.
    @Published var current: Activity?
    /// Ordered by priority; at most `Self.railCapacity` cards. `current` is
    /// always its first element.
    @Published var queue: [Activity] = []

    /// Tests inject a throwaway domain here; production uses `UserDefaults.droppy`.
    var defaults: UserDefaults = .droppy

    static let railCapacity = 4

    var hideWorkItems: [UUID: DispatchWorkItem] = [:]
    var pathMonitor: NWPathMonitor?
    var lastPath: PathSummary?
    var capsTicker: BackgroundTicker?
    var capsMonitors: [Any] = []
    var defaultsObserver: NSObjectProtocol?
    var driveMountObserver: NSObjectProtocol?
    var capsLock = false
    var outputDevice = AudioObjectID(kAudioObjectUnknown)
    var inputDevice = AudioObjectID(kAudioObjectUnknown)
    let outputWatch = AudioDeviceWatch()
    let inputWatch = AudioDeviceWatch()
    var lastVolume: Float?
    var micRunning = false
    var audioSnapshotGeneration: UInt64 = 0
    var audioAnnouncementPending = false
    var volumeReadGeneration: UInt64 = 0
    var micReadGeneration: UInt64 = 0
    var isStarted = false

    /// Which island shows the short overlays, from "Show compact HUDs on".
    /// Snapshots show the activity on their offscreen display without
    /// touching the "Show on" preference.
    var previewShowsEverywhere = false


    // New opt-in readers. Each one is started only while its key is on and is
    // torn down in `update*` when the key is switched off.
    var downloadObserver: DownloadObserver?
    var bluetoothTicker: BackgroundTicker?
    var lastBluetoothLevels: [String: Int] = [:]
    var recordingTicker: BackgroundTicker?
    var lastRecorders: Set<String> = []
    var wifiTicker: BackgroundTicker?
    var lastWifiName: String?
    var lastDeniedPost: Date?
    var wifiKeyWasOn = false

    struct PathSummary: Equatable {
        var online: Bool
        var wifi: Bool
        var vpn: Bool
    }

    func start() {
        guard !AppRuntime.isIsolated, !isStarted else { return }
        isStarted = true
        // Remember the launch value so a key already on never triggers a
        // permission prompt; only a user switching it on later does.
        wifiKeyWasOn = LiveActivitySettings.enabled(LiveActivityKeys.wifiName, defaults: defaults)
        var began = ProcessInfo.processInfo.systemUptime
        func phase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("live-activity-start-phase", fields: ["phase": name, "milliseconds": String((now - began) * 1000)])
            began = now
        }
        watchNetwork()
        phase("network")
        watchCapsLock()
        phase("caps-lock")
        watchDrives()
        phase("drives")
        watchAudio()
        phase("audio")
        updateBrightnessWatcher()
        phase("brightness")
        updateDownloadWatcher()
        phase("downloads")
        updateBluetoothWatcher()
        phase("bluetooth")
        updateRecordingWatcher()
        phase("recording")
        updateWifiWatcher()
        phase("wifi")
    }

    // MARK: Brightness

    var brightnessTicker: Timer?
    var brightnessEventsRegistered = false
    var lastBrightness: Float?
    /// Tests can force the availability side; production derives it without a brightness XPC.
    var brightnessAvailable = BrightnessReader.available
    var brightnessWatcherIsActive: Bool { brightnessEventsRegistered || brightnessTicker != nil }

    /// The built-in display's brightness. macOS has no public change
    /// notification, but the same DisplayServices framework already used for
    /// reading exposes a private registration callback. Prefer that push API;
    /// the old timer remains only as a fallback for systems where registration
    /// is unavailable. The watcher itself still starts/stops with the Live
    /// Activities switch.
    func updateBrightnessWatcher() {
        let wanted = brightnessAvailable && LiveActivitySettings.enabled(LiveActivityKeys.brightness, defaults: defaults)
        let active = brightnessEventsRegistered || brightnessTicker != nil
        if wanted, !active {
            lastBrightness = nil
            if BrightnessReader.registerForBrightnessChanges() {
                brightnessEventsRegistered = true
            } else {
                let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                    onMain { self?.brightnessTick() }
                }
                timer.tolerance = 0.25
                RunLoop.main.add(timer, forMode: .common)
                RuntimeTimerRegistry.shared.track(timer, label: "timer.live.brightness")
                brightnessTicker = timer
            }
        } else if !wanted, active {
            if brightnessEventsRegistered {
                BrightnessReader.unregisterForBrightnessChanges()
                brightnessEventsRegistered = false
            }
            brightnessTicker?.invalidate()
            brightnessTicker = nil
            lastBrightness = nil
        }
    }

    func brightnessTick() {
        guard let level = BrightnessReader.level() else { return }
        brightnessDidChange(level)
    }

    func brightnessDidChange(_ level: Float) {
        BrightnessState.shared.noteLevel(level)
        defer { lastBrightness = level }
        guard let last = lastBrightness, abs(level - last) >= 0.01 else { return }
        post("brightness", symbol: level < 0.05 ? "sun.min.fill" : "sun.max.fill", tint: "#FFD60A", title: L10n.s("Brightness"), level: Double(level), duration: 1.4)
    }

    /// Always shown: the app reporting on something the user just asked for.


}

