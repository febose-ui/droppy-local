import AppKit
import Combine
import CoreAudio
import Network

extension LiveActivityCenter {
    func updateDownloadWatcher() {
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

    func updateBluetoothWatcher() {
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

    func bluetoothLevelsChanged(_ devices: [BluetoothBattery.Device]) {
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

    func updateRecordingWatcher() {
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

    func recordingChanged(_ recorders: [ScreenRecordingDetector.Recorder]) {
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

    func updateWifiWatcher() {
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

    func readWifiName() {
        WifiReader.shared.read { [weak self] result in
            onMain { self?.wifiRead(result) }
        }
    }

    func wifiRead(_ result: WifiReadResult) {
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

    func watchNetwork() {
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

    func networkChanged(_ path: PathSummary) {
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
    func watchCapsLock() {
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

    func updateCapsTicker() {
        let wanted = SettingsKey.bool(SettingsKey.liveCapsLock, default: true)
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

    func capsLockChanged(_ on: Bool) {
        guard on != capsLock else { return }
        capsLock = on
        ValidationRecorder.event("caps-lock", fields: ["on": String(on)])
        post("capsLock", symbol: on ? "capslock.fill" : "capslock", tint: on ? "#34D399" : "#8E8E93", title: L10n.s("Caps Lock"), detail: on ? L10n.s("On") : L10n.s("Off"))
    }

    // MARK: Drives

    func watchDrives() {
        guard driveMountObserver == nil else { return }
        driveMountObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            onMain { self?.driveMounted(url) }
        }
    }

    func driveMounted(_ url: URL) {
        let values = try? url.resourceValues(forKeys: [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeLocalizedNameKey, .volumeIsInternalKey])
        guard values?.volumeIsEjectable == true || values?.volumeIsRemovable == true || values?.volumeIsInternal == false else { return }
        let duration = Double((UserDefaults.droppy.string(forKey: SettingsKey.liveDriveDuration) ?? "6s").dropLast()) ?? 6
        post("drives", symbol: "externaldrive.fill", tint: "#FFB020", title: values?.volumeLocalizedName ?? url.lastPathComponent,
             ejectVolume: url, action: .eject(url), duration: duration)
    }

    // MARK: Audio

}
