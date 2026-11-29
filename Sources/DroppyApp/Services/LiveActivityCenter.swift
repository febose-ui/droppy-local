import AppKit
import Combine
import CoreAudio
import Network

/// One consistent read of the audio hardware the Live Activities watcher
/// cares about. Core Audio property access is synchronous IPC, so these are
/// plain nonisolated functions which the main-actor center only calls inside
/// detached work.
struct LiveAudioSnapshot: Sendable {
    var outputID: AudioObjectID
    var outputName: String?
    var outputIsBluetooth: Bool
    var outputVolume: Float?
    var inputID: AudioObjectID
    var inputIsRunning: Bool
}

enum LiveAudioHardware {
    static let volumeSelector: AudioObjectPropertySelector = 0x766D_7663 /* 'vmvc', virtual main volume */

    static func snapshot() -> LiveAudioSnapshot {
        let output = AudioOutput.currentDevice()
        let outputID = output?.id ?? AudioObjectID(kAudioObjectUnknown)
        let inputID = defaultInputDevice()
        return LiveAudioSnapshot(
            outputID: outputID,
            outputName: output?.name,
            outputIsBluetooth: output.map {
                $0.transport == kAudioDeviceTransportTypeBluetooth || $0.transport == kAudioDeviceTransportTypeBluetoothLE
            } ?? false,
            outputVolume: volume(of: outputID),
            inputID: inputID,
            inputIsRunning: inputID == AudioObjectID(kAudioObjectUnknown) ? false : isRunning(inputID)
        )
    }

    static func volume(of device: AudioObjectID) -> Float? {
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var property = address(volumeSelector, scope: kAudioDevicePropertyScopeOutput)
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func isRunning(_ device: AudioObjectID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var property = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        AudioObjectGetPropertyData(device, &property, 0, nil, &size, &running)
        return running != 0
    }

    private static func defaultInputDevice() -> AudioObjectID {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var property = address(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device)
        return device
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}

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
    @Published private(set) var current: Activity?
    /// Ordered by priority; at most `Self.railCapacity` cards. `current` is
    /// always its first element.
    @Published private(set) var queue: [Activity] = []

    /// Tests inject a throwaway domain here; production uses `UserDefaults.droppy`.
    var defaults: UserDefaults = .droppy

    static let railCapacity = 4

    private var hideWorkItems: [UUID: DispatchWorkItem] = [:]
    private var pathMonitor: NWPathMonitor?
    private var lastPath: PathSummary?
    private var capsTicker: BackgroundTicker?
    private var capsMonitors: [Any] = []
    private var defaultsObserver: NSObjectProtocol?
    private var capsLock = false
    private var outputDevice = AudioObjectID(kAudioObjectUnknown)
    private var inputDevice = AudioObjectID(kAudioObjectUnknown)
    private let outputWatch = AudioDeviceWatch()
    private let inputWatch = AudioDeviceWatch()
    private var lastVolume: Float?
    private var micRunning = false
    private var audioSnapshotGeneration: UInt64 = 0
    private var audioAnnouncementPending = false
    private var volumeReadGeneration: UInt64 = 0
    private var micReadGeneration: UInt64 = 0
    private var isStarted = false

    // New opt-in readers. Each one is started only while its key is on and is
    // torn down in `update*` when the key is switched off.
    private var downloadObserver: DownloadObserver?
    private var bluetoothTicker: BackgroundTicker?
    private var lastBluetoothLevels: [String: Int] = [:]
    private var recordingTicker: BackgroundTicker?
    private var lastRecorders: Set<String> = []
    private var wifiTicker: BackgroundTicker?
    private var lastWifiName: String?
    private var lastDeniedPost: Date?
    private var wifiKeyWasOn = false

    private struct PathSummary: Equatable {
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

    private var brightnessTicker: Timer?
    private var brightnessEventsRegistered = false
    private var lastBrightness: Float?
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

    private func brightnessTick() {
        guard let level = BrightnessReader.level() else { return }
        brightnessDidChange(level)
    }

    fileprivate func brightnessDidChange(_ level: Float) {
        BrightnessState.shared.noteLevel(level)
        defer { lastBrightness = level }
        guard let last = lastBrightness, abs(level - last) >= 0.01 else { return }
        post("brightness", symbol: level < 0.05 ? "sun.min.fill" : "sun.max.fill", tint: "#FFD60A", title: L10n.s("Brightness"), level: Double(level), duration: 1.4)
    }

    /// Always shown: the app reporting on something the user just asked for.
    func announce(_ title: String, symbol: String, tint: String) {
        show(Activity(symbol: symbol, tint: tint, title: title), for: 2.4)
    }

    /// `key` is the Live Activities pane's switch for this kind of activity.
    func post(_ key: String, symbol: String, tint: String, title: String, detail: String? = nil, level: Double? = nil, ejectVolume: URL? = nil, tool: String? = nil, kind: ActivityKind = .generic, action: ActivityAction? = nil, duration: TimeInterval = 2.4) {
        guard LiveActivitySettings.enabled(key, defaults: defaults), !hiddenByFullscreen else { return }
        show(Activity(symbol: symbol, tint: tint, title: title, detail: detail, level: level,
                      ejectVolume: ejectVolume, tool: tool, kind: kind, action: action), for: duration)
    }

    private func show(_ activity: Activity, for duration: TimeInterval) {
        queue = LiveActivityQueue.inserting(activity, into: queue, capacity: Self.railCapacity)
        // `current` is the just-posted activity for announcement sinks: two
        // approvals raised in one poll must both become current so the second
        // is not silenced. The rail keeps its own priority order separately.
        current = activity
        hideWorkItems[activity.id]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            onMain { self?.expire(activity) }
        }
        hideWorkItems[activity.id] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    private func expire(_ activity: Activity) {
        guard hideWorkItems[activity.id] != nil else { return }
        hideWorkItems[activity.id] = nil
        queue.removeAll { $0.id == activity.id }
        current = queue.first
    }

    func eject(_ volume: URL) {
        for activity in queue where activity.ejectVolume == volume || activity.action == .eject(volume) {
            hideWorkItems[activity.id]?.cancel()
            hideWorkItems[activity.id] = nil
        }
        queue.removeAll { $0.ejectVolume == volume || $0.action == .eject(volume) }
        current = queue.first
        Task.detached(priority: .userInitiated) {
            try? NSWorkspace.shared.unmountAndEjectDevice(at: volume)
        }
    }

    /// Public stop for a screen stream this app started. No Stop control is
    /// drawn unless `ScreenRecordingDetector.canStop` says one exists, and
    /// Droppy never starts a display stream today.
    func stopScreenRecording() {
        ScreenRecordingReader.stopOwnStreamIfAny()
        for activity in queue where activity.action == .stopScreenRecording {
            hideWorkItems[activity.id]?.cancel()
            hideWorkItems[activity.id] = nil
        }
        queue.removeAll { $0.action == .stopScreenRecording }
        current = queue.first
    }

    /// Which island shows the short overlays, from "Show compact HUDs on".
    /// Snapshots show the activity on their offscreen display without
    /// touching the "Show on" preference.
    var previewShowsEverywhere = false

    /// The rail for one island, highest priority first and capped to four.
    func railActivities(on screen: NSScreen) -> [Activity] {
        guard isShown(on: screen) else { return [] }
        return queue
    }

    func isShown(on screen: NSScreen) -> Bool {
        guard current != nil else { return false }
        if previewShowsEverywhere { return true }
        switch defaults.string(forKey: "settings.live.hudDisplay") ?? "Under pointer" {
        case "Main display": return screen == NSScreen.screens.first
        case "All displays": return true
        default:
            let mouse = NSEvent.mouseLocation
            return NotchPanel.pointerHolds(mouse, frame: screen.frame, margin: 0)
        }
    }

    /// A normal-layer window covering the whole display is a fullscreen app.
    private var hiddenByFullscreen: Bool {
        guard (defaults.string(forKey: "settings.live.fullscreen") ?? "Hide all") == "Hide all",
              let screen = NSScreen.main else { return false }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return bounds["Width"] == screen.frame.width && bounds["Height"] == screen.frame.height
        }
    }

    // MARK: Opt-in readers

    private func updateDownloadWatcher() {
        let wanted = LiveActivitySettings.enabled(LiveActivityKeys.downloads, defaults: defaults)
        if wanted, downloadObserver == nil {
            let observer = DownloadObserver { [weak self] name, size, destination in
                onMain {
                    self?.post(LiveActivityKeys.downloads, symbol: "arrow.down.circle.fill", tint: "#34D399",
                               title: name, detail: "\(size) \u{00B7} \(destination)",
                               kind: .download, duration: 4)
                }
            }
            observer.start()
            downloadObserver = observer
        } else if !wanted, let observer = downloadObserver {
            observer.stop()
            downloadObserver = nil
        }
    }

    private func updateBluetoothWatcher() {
        let wanted = LiveActivitySettings.enabled(LiveActivityKeys.bluetoothBattery, defaults: defaults)
        if wanted, bluetoothTicker == nil {
            bluetoothTicker = BackgroundTicker(label: "droppy.live.bluetooth", interval: 60) { [weak self] in
                let devices = BluetoothBatteryReader.read()
                onMain { self?.bluetoothLevelsChanged(devices) }
            }
        } else if !wanted, let ticker = bluetoothTicker {
            ticker.cancel()
            bluetoothTicker = nil
            lastBluetoothLevels.removeAll()
        }
    }

    private func bluetoothLevelsChanged(_ devices: [BluetoothBattery.Device]) {
        var paired: Set<String> = []
        for device in devices {
            paired.insert(device.name)
            guard lastBluetoothLevels[device.name] != device.level else { continue }
            lastBluetoothLevels[device.name] = device.level
            post(LiveActivityKeys.bluetoothBattery,
                 symbol: device.level <= 20 ? "battery.25" : "battery.100.bolt",
                 tint: device.level <= 20 ? "#FF453A" : "#34D399",
                 title: device.name, detail: "\(device.level)%", level: Double(device.level) / 100,
                 duration: 3)
        }
        lastBluetoothLevels = lastBluetoothLevels.filter { paired.contains($0.key) }
    }

    private func updateRecordingWatcher() {
        let wanted = LiveActivitySettings.enabled(LiveActivityKeys.screenRecording, defaults: defaults)
        if wanted, recordingTicker == nil {
            recordingTicker = BackgroundTicker(label: "droppy.live.recording", interval: 5) { [weak self] in
                let recorders = ScreenRecordingReader.currentRecorders()
                onMain { self?.recordingChanged(recorders) }
            }
        } else if !wanted, let ticker = recordingTicker {
            ticker.cancel()
            recordingTicker = nil
            lastRecorders.removeAll()
        }
    }

    private func recordingChanged(_ recorders: [ScreenRecordingDetector.Recorder]) {
        let owners = Set(recorders.map(\.owner))
        guard owners != lastRecorders else { return }
        lastRecorders = owners
        guard let first = recorders.first else { return }
        let stoppable = recorders.allSatisfy { ScreenRecordingDetector.canStop($0) }
        post(LiveActivityKeys.screenRecording, symbol: "rectangle.on.rectangle.angled", tint: "#FF453A",
             title: L10n.f("Screen recording · %@", first.owner),
             detail: ScreenRecordingDetector.detail(for: recorders),
             kind: .screenRecording, action: stoppable ? .stopScreenRecording : nil, duration: 5)
    }

    private func updateWifiWatcher() {
        let wanted = LiveActivitySettings.enabled(LiveActivityKeys.wifiName, defaults: defaults)
        if wanted && !wifiKeyWasOn {
            // Only a user turning the switch on gets a Location prompt.
            WifiReader.shared.userDidEnable()
        }
        wifiKeyWasOn = wanted
        if wanted, wifiTicker == nil {
            readWifiName()
            wifiTicker = BackgroundTicker(label: "droppy.live.wifi", interval: 60) { [weak self] in
                onMain { self?.readWifiName() }
            }
        } else if !wanted, let ticker = wifiTicker {
            ticker.cancel()
            wifiTicker = nil
            lastWifiName = nil
            lastDeniedPost = nil
        }
    }

    private func readWifiName() {
        WifiReader.shared.read { [weak self] result in
            onMain { self?.wifiRead(result) }
        }
    }

    private func wifiRead(_ result: WifiReadResult) {
        switch result {
        case .name(let ssid):
            guard ssid != lastWifiName else { return }
            lastWifiName = ssid
            post(LiveActivityKeys.wifiName, symbol: "wifi", tint: "#5E9BFF", title: L10n.s("Wi-Fi network"),
                 detail: WifiNameCopy.detail(for: result), duration: 3)
        case .denied:
            // One honest card instead of one every minute.
            if let last = lastDeniedPost, Date().timeIntervalSince(last) < 600 { return }
            lastDeniedPost = Date()
            post(LiveActivityKeys.wifiName, symbol: "location.slash", tint: "#FF9F0A",
                 title: L10n.s("Wi-Fi name"), detail: WifiNameCopy.detail(for: result),
                 action: WifiNameCopy.needsSettingsAction(result) ? .openSettings : nil,
                 duration: 5)
        case .unavailable:
            break
        }
    }

    // MARK: Network

    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let summary = PathSummary(
                online: path.status == .satisfied,
                wifi: path.usesInterfaceType(.wifi),
                vpn: path.availableInterfaces.first?.type == .other
            )
            Task { @MainActor in self?.networkChanged(summary) }
        }
        monitor.start(queue: DispatchQueue(label: "droppy.live.network", qos: .utility))
        pathMonitor = monitor
    }

    private func networkChanged(_ path: PathSummary) {
        defer { lastPath = path }
        guard let previous = lastPath, previous != path else { return }
        if previous.online != path.online {
            post("offline", symbol: path.online ? "wifi" : "wifi.slash", tint: path.online ? "#34D399" : "#FF453A",
                 title: path.online ? L10n.s("Back online") : L10n.s("No internet"))
        } else if previous.vpn != path.vpn {
            post("vpn", symbol: "lock.shield.fill", tint: "#5E9BFF", title: path.vpn ? L10n.s("VPN connected") : L10n.s("VPN disconnected"))
        } else if previous.wifi != path.wifi {
            post("wifi", symbol: path.wifi ? "wifi" : "wifi.slash", tint: "#5E9BFF", title: path.wifi ? L10n.s("Wi-Fi connected") : L10n.s("Wi-Fi off"))
        }
    }

    // MARK: Caps Lock

    /// The flag is read from the session state on a background queue, and the
    /// main thread only hears about a change. A global flagsChanged monitor
    /// answers at once when macOS delivers it (it may need Accessibility, which
    /// an ad-hoc signed build loses), so the background sample stays as the
    /// fallback. Nothing runs while the Caps Lock activity is switched off.
    private func watchCapsLock() {
        capsLock = Self.capsLockIsOn()
        let handler: (NSEvent) -> Void = { [weak self] event in
            let on = event.modifierFlags.contains(.capsLock)
            Task { @MainActor in self?.capsLockChanged(on) }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler) {
            capsMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { handler($0); return $0 }) {
            capsMonitors.append(local)
        }
        updateCapsTicker()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.updateCapsTicker()
                self.updateBrightnessWatcher()
                self.updateDownloadWatcher()
                self.updateBluetoothWatcher()
                self.updateRecordingWatcher()
                self.updateWifiWatcher()
            }
        }
    }

    nonisolated static func capsLockIsOn() -> Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }

    private func updateCapsTicker() {
        let wanted = SettingsKey.bool("settings.live.capsLock", default: true)
        if wanted, capsTicker == nil {
            capsLock = Self.capsLockIsOn()
            // Seen from the background; the last value lives with the closure so
            // an unchanged flag never touches the main thread.
            let last = TickerMemory(capsLock)
            capsTicker = BackgroundTicker(label: "droppy.live.capslock", interval: 2, leeway: 0.5) { [weak self] in
                let on = Self.capsLockIsOn()
                guard on != last.value else { return }
                last.value = on
                Task { @MainActor in self?.capsLockChanged(on) }
            }
        } else if !wanted, let ticker = capsTicker {
            ticker.cancel()
            capsTicker = nil
        }
    }

    private func capsLockChanged(_ on: Bool) {
        guard on != capsLock else { return }
        capsLock = on
        ValidationRecorder.event("caps-lock", fields: ["on": String(on)])
        post("capsLock", symbol: on ? "capslock.fill" : "capslock", tint: on ? "#34D399" : "#8E8E93", title: L10n.s("Caps Lock"), detail: on ? L10n.s("On") : L10n.s("Off"))
    }

    // MARK: Drives

    private func watchDrives() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            onMain { self?.driveMounted(url) }
        }
    }

    private func driveMounted(_ url: URL) {
        let values = try? url.resourceValues(forKeys: [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeLocalizedNameKey, .volumeIsInternalKey])
        guard values?.volumeIsEjectable == true || values?.volumeIsRemovable == true || values?.volumeIsInternal == false else { return }
        let duration = Double((UserDefaults.droppy.string(forKey: "settings.live.driveDuration") ?? "6s").dropLast()) ?? 6
        post("drives", symbol: "externaldrive.fill", tint: "#FFB020", title: values?.volumeLocalizedName ?? url.lastPathComponent,
             ejectVolume: url, action: .eject(url), duration: duration)
    }

    // MARK: Audio

    private func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func watchAudio() {
        Task.detached(priority: .utility) { [weak self] in
            let queue = DispatchQueue.main
            var output = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, queue) { [weak self] _, _ in
                onMain { self?.refreshAudio(announceOutput: true) }
            }
            var input = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &input, queue) { [weak self] _, _ in
                onMain { self?.refreshAudio(announceOutput: false) }
            }
            await self?.refreshAudio(announceOutput: false)
        }
    }

    /// Reads the output/input state as one detached snapshot, then applies it
    /// on the main actor. Core Audio property reads are synchronous IPC: they
    /// are usually sub-millisecond here, but a measured cold read on this Mac
    /// once took 73 ms, so they must never sit in startup, view rendering or a
    /// device-change callback on the main thread.
    private func refreshAudio(announceOutput: Bool) {
        audioSnapshotGeneration &+= 1
        audioAnnouncementPending = audioAnnouncementPending || announceOutput
        let generation = audioSnapshotGeneration
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { LiveAudioHardware.snapshot() }.value
            self?.applyAudioSnapshot(snapshot, generation: generation)
        }
    }

    private func applyAudioSnapshot(_ snapshot: LiveAudioSnapshot, generation: UInt64) {
        guard generation == audioSnapshotGeneration else { return }
        let shouldAnnounce = audioAnnouncementPending
        audioAnnouncementPending = false

        if snapshot.outputID != outputDevice {
            outputDevice = snapshot.outputID
            lastVolume = snapshot.outputVolume
            let watched = snapshot.outputID
            outputWatch.watch(snapshot.outputID, address(LiveAudioHardware.volumeSelector, scope: kAudioDevicePropertyScopeOutput)) { [weak self] _, _ in
                onMain { self?.volumeChanged(on: watched) }
            }
            if shouldAnnounce, snapshot.outputIsBluetooth {
                let name = snapshot.outputName ?? L10n.s("Headphones")
                post("airpods", symbol: name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones", tint: "#FFFFFF", title: name, detail: L10n.s("Connected"))
            }
        }

        guard snapshot.inputID != inputDevice, snapshot.inputID != AudioObjectID(kAudioObjectUnknown) else { return }
        inputDevice = snapshot.inputID
        micRunning = snapshot.inputIsRunning
        let watchedInput = snapshot.inputID
        inputWatch.watch(snapshot.inputID, address(kAudioDevicePropertyDeviceIsRunningSomewhere)) { [weak self] _, _ in
            onMain { self?.micChanged(on: watchedInput) }
        }
    }

    private func volumeChanged(on device: AudioObjectID) {
        guard device == outputDevice else { return }
        volumeReadGeneration &+= 1
        let generation = volumeReadGeneration
        Task { [weak self] in
            let level = await Task.detached(priority: .utility) { LiveAudioHardware.volume(of: device) }.value
            self?.applyVolume(level, on: device, generation: generation)
        }
    }

    private func applyVolume(_ level: Float?, on device: AudioObjectID, generation: UInt64) {
        guard generation == volumeReadGeneration, device == outputDevice,
              let level, level != lastVolume else { return }
        lastVolume = level
        post("volume", symbol: level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", tint: "#FFFFFF", title: L10n.s("Volume"), level: Double(level), duration: 1.4)
    }

    private func micChanged(on device: AudioObjectID) {
        guard device == inputDevice else { return }
        micReadGeneration &+= 1
        let generation = micReadGeneration
        Task { [weak self] in
            let running = await Task.detached(priority: .utility) { LiveAudioHardware.isRunning(device) }.value
            self?.applyMicRunning(running, on: device, generation: generation)
        }
    }

    private func applyMicRunning(_ running: Bool, on device: AudioObjectID, generation: UInt64) {
        guard generation == micReadGeneration, device == inputDevice, running != micRunning else { return }
        micRunning = running
        post("recording", symbol: running ? "mic.fill" : "mic.slash.fill", tint: running ? "#FF9F0A" : "#8E8E93", title: L10n.s("Microphone"), detail: running ? L10n.s("In use") : L10n.s("Off"))
    }

}

/// Whether every island is closed, for messages that only matter then.
@MainActor
enum NotchFocus {
    static var isClosed = true {
        didSet {
            guard isClosed != oldValue else { return }
            SystemStatsService.shared.islandOpenChanged(!isClosed)
            NowPlayingService.shared.setWatched("island", !isClosed)
        }
    }
}

/// Shared display-brightness value for command tiles. Reading DisplayServices
/// is a synchronous XPC, so views never perform it in `body`; the one cold
/// read is detached and later changes arrive through the registered watcher.
@MainActor
final class BrightnessState: ObservableObject {
    static let shared = BrightnessState()

    @Published private(set) var level: Float?
    private var loadInFlight = false

    func ensureLoaded() {
        guard level == nil, !loadInFlight else { return }
        loadInFlight = true
        let display = BrightnessReader.displayID
        Task.detached(priority: .utility) {
            let level = BrightnessReader.level(display: display)
            await MainActor.run {
                if self.level == nil { self.level = level }
                self.loadInFlight = false
            }
        }
    }

    func noteLevel(_ level: Float) {
        self.level = level
    }
}

/// Reads the main built-in display's brightness (0…1) from the private
/// DisplayServices framework, loaded at run time; nil when unavailable.
enum BrightnessReader {
    private typealias Getter = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias ChangeHandler = @convention(c) (UnsafeMutableRawPointer?, UInt32, UnsafeMutableRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?) -> Void
    private typealias CanChange = @convention(c) (UInt32) -> Int32
    private typealias Register = @convention(c) (UInt32, UInt32, ChangeHandler) -> Int32
    private typealias Unregister = @convention(c) (UInt32, UInt32) -> Int32

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }

    private static let getter: Getter? = symbol("DisplayServicesGetBrightness", as: Getter.self)
    private static let canChange: CanChange? = symbol("DisplayServicesCanChangeBrightness", as: CanChange.self)
    private static let register: Register? = symbol("DisplayServicesRegisterForBrightnessChangeNotifications", as: Register.self)
    private static let unregister: Unregister? = symbol("DisplayServicesUnregisterForBrightnessChangeNotifications", as: Unregister.self)

    private static let changeHandler: ChangeHandler = { _, display, _, _, _ in
        guard let level = BrightnessReader.level(display: display) else { return }
        onMain { LiveActivityCenter.shared.brightnessDidChange(level) }
    }

    /// Capability only: unlike a brightness read, this must not make the
    /// CoreBrightness XPC that used to run once at launch. Where the older
    /// capability symbol is absent, keep the legacy optimistic behaviour and
    /// let an actual read decide.
    static var available: Bool {
        guard getter != nil else { return false }
        if let canChange { return canChange(displayID) != 0 }
        return true
    }

    static var displayID: UInt32 {
        (NSScreen.screens.first { $0.localizedName.lowercased().contains("built-in") }?
            .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func level(display: UInt32? = nil) -> Float? {
        guard let getter else { return nil }
        var value: Float = 0
        return getter(display ?? displayID, &value) == 0 ? max(0, min(1, value)) : nil
    }

    static func registerForBrightnessChanges() -> Bool {
        guard let canChange, canChange(displayID) != 0, let register else { return false }
        return register(displayID, displayID, changeHandler) == 0
    }

    static func unregisterForBrightnessChanges() {
        guard let unregister else { return }
        _ = unregister(displayID, displayID)
    }
}

/// One CoreAudio property listener on one audio device. `watch` removes the
/// previous registration before adding the new one, so switching the default
/// output or input device cannot pile up listeners in the audio server the
/// way the bare add-only calls used to. The HAL calls are injectable so the
/// swap semantics are testable without real devices.
@MainActor
final class AudioDeviceWatch {
    typealias Add = (AudioObjectID, UnsafePointer<AudioObjectPropertyAddress>, DispatchQueue, @escaping AudioObjectPropertyListenerBlock) -> OSStatus
    typealias Remove = (AudioObjectID, UnsafePointer<AudioObjectPropertyAddress>, DispatchQueue, @escaping AudioObjectPropertyListenerBlock) -> OSStatus

    private let queue: DispatchQueue
    private let add: Add
    private let remove: Remove
    private var watched: (device: AudioObjectID, property: AudioObjectPropertyAddress, listener: AudioObjectPropertyListenerBlock)?
    /// The device a listener is currently registered on; nil when none is.
    private(set) var device: AudioObjectID?

    init(queue: DispatchQueue = .main,
         add: @escaping Add = AudioObjectAddPropertyListenerBlock,
         remove: @escaping Remove = AudioObjectRemovePropertyListenerBlock) {
        self.queue = queue
        self.add = add
        self.remove = remove
    }

    /// Registers `listener` for `property` on `device`, first removing the
    /// listener registered by an earlier `watch`, if any. A failed add leaves
    /// the watch empty: nothing was registered, so nothing is removed later.
    func watch(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress, listener: @escaping AudioObjectPropertyListenerBlock) {
        unwatch()
        var property = property
        guard add(device, &property, queue, listener) == noErr else { return }
        watched = (device, property, listener)
        self.device = device
    }

    /// Removes the registered listener, if there is one.
    func unwatch() {
        guard let old = watched else { return }
        watched = nil
        device = nil
        var property = old.property
        _ = remove(old.device, &property, queue, old.listener)
    }
}
