import AppKit
import CoreLocation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live Activities

struct LiveActivitiesPane: View {
    /// Mirrors the Wi-Fi-name switch so turning it on can request Location
    /// permission. This is the only place a prompt is triggered: never launch.
    @AppStorage(LiveActivityKeys.full(LiveActivityKeys.wifiName), store: .droppy) private var wifiNamesOn = false
    /// Read on appear and on an explicit Refresh, never polled. Located here so
    /// the status card can say whether the one permission in this page is
    /// granted without starting a reader of its own.
    @State private var wifiLocation: CLAuthorizationStatus?

    private static let locationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!

    var body: some View {
        SPinnedPage(caption: L10n.s("Live Activities")) {
            // The banner follows the detail column instead of overflowing it
            // when the sidebar takes more room.
            GeometryReader { proxy in
                CloudBanner(
                    width: min(SettingsMetrics.contentWidth, max(1, proxy.size.width)),
                    height: 190,
                    seed: 14
                ) {
                    LiveMock()
                }
            }
            .frame(height: 190)
        } content: {
            // Every switch here is read by LiveActivityCenter or a service it drives.
            SSection(title: L10n.s("System alerts"), subtitle: L10n.s("Shown in the notch when something changes.")) {
                SCard {
                    live("Volume", "When the volume changes", "volume")
                    live("Brightness", "When the screen brightness changes", "brightness")
                    live("Battery status", "Charging and low power", "battery")
                    live("Caps Lock", "Shows on or off", "capsLock")
                    live("Recording status", "When the microphone is in use", "recording")
                    live("AirPods & headphones", "When they connect", "airpods")
                    live("No internet", "When you go offline", "offline")
                    live("VPN", "When a VPN connects or disconnects", "vpn")
                    live("Wi-Fi", "When Wi-Fi turns on or off", "wifi")
                    live("External drives", "Connected, with an Eject button", "drives")
                    SMenuRow(title: L10n.s("Drive card duration"), help: L10n.s("How long the drive card stays up."), key: "live.driveDuration", options: ["3s", "6s", "10s"], selected: "6s")
                    // New readers are opt-in. Wi-Fi is the only one that needs a
                    // permission, and it is requested from the switch's onChange.
                    live("Downloaded file", "When a download finishes", LiveActivityKeys.downloads, on: false)
                    live("Bluetooth battery", "AirPods and headset charge", LiveActivityKeys.bluetoothBattery, on: false)
                    live("Screen recording", "When a recording app is on screen", LiveActivityKeys.screenRecording, on: false,
                         help: L10n.s("Public window ownership is a hint, not proof. Droppy can't stop another app's recording; the card says so."))
                    live("Wi-Fi network name", "Shows the network you're on", LiveActivityKeys.wifiName, on: false,
                         help: L10n.s("Needs Location access. Droppy asks only when you turn this on, never at launch; if access is denied the card offers a Settings action."))
                    .onChange(of: wifiNamesOn) { _, on in
                        readWifiLocation()
                        if on { Task { @MainActor in WifiReader.shared.userDidEnable() } }
                    }
                    if wifiNamesOn, let status = wifiLocation {
                        wifiPermissionRow(status)
                    }
                    SRow(title: L10n.s("Keyboard brightness"),
                         subtitle: L10n.s(KeyboardBrightnessReader.unsupportedText),
                         help: L10n.s("There is no public API to read the keyboard backlight on macOS, so no switch is offered.")) {
                        EmptyView()
                    }
                }
            }
            .padding(.top, 20)
            SSection(title: L10n.s("Browser playback"), subtitle: L10n.s("Best effort, from a frontmost music tab.")) {
                BrowserPlaybackSettings()
            }
            SSection(title: L10n.s("Meetings"), subtitle: L10n.s("Shown while a call is open.")) {
                SCard {
                    SToggleRow(L10n.s("Meeting controls"), key: CallSettings.controlsEnabledKey, on: false,
                               help: L10n.s("Show mute, camera, share and leave on the call card. Each click sends the meeting app's own shortcut; Accessibility is only asked for then."))
                }
            }
            SSection(title: L10n.s("Agents"), subtitle: L10n.s("Show this source in Agents, the closed pill and menu bar. Turning it off stops reading it.")) {
                SCard {
                    SToggleRow(L10n.s("Show agent menu bar item"), key: AgentMenuBarItem.enabledKey, on: AgentMenuBarItem.enabledByDefault)
                    SToggleRow(L10n.s("Show task in menu bar title"), key: "settings.agents.taskInMenuBar", on: false,
                               help: L10n.s("Uses more menu bar space. The task is always available in the menu and tooltip."))
                    ForEach(AgentSession.Tool.allCases, id: \.self) { tool in
                        SToggleRow(L10n.s(tool.rawValue), key: AgentVisibility.key(tool), on: true)
                    }
                }
            }
            SSection(title: L10n.s("Connections"), subtitle: L10n.s("Connect adds Droppy's hook to the agent's own settings (~/.claude/settings.json, ~/.codex/hooks.json) and backs the file up first. Other hooks stay as they are.")) {
                AgentHookSettings()
            }
            SSection(title: L10n.s("Checkpoints")) {
                SCard {
                    SToggleRow(L10n.s("Checkpoint before approved commands"), key: "agents.checkpoints", on: true,
                               subtitle: L10n.s("Saves a snapshot of the project before an approved command runs, so Undo to checkpoint can put the files back. Your branch, staged changes and stash are never touched."))
                }
            }
            SSection(title: L10n.s("Agent privacy")) {
                AgentPrivacySettings()
            }
            SSection(title: L10n.s("Visibility")) {
                SCard {
                    SThumbRow(L10n.s("Show on external displays"), key: "live.external", selected: "When active", help: L10n.s("When the island appears on other screens."), thumbWidth: 73, thumbHeight: 50, choices: [
                        SThumbChoice(id: "Never", notch: AnyView(EmptyView())),
                        SThumbChoice(id: "When active", notch: AnyView(externalNotch(width: 50))),
                        SThumbChoice(id: "Always", notch: AnyView(externalNotch(width: 28))),
                    ])
                    SMenuRow(title: L10n.s("Show the island on"), help: L10n.s("On a display without a notch it's a small pill at the top centre, under the menu bar, with the same pages and approvals."),
                             key: "island.display", options: IslandDisplays.options, selected: IslandDisplays.every,
                             symbols: [IslandDisplays.every: "display.2", IslandDisplays.main: "display"])
                    SToggleRow(L10n.s("Hide physical notch"), key: "live.hideNotch", help: L10n.s("Paint the menu bar black around the notch."))
                }
            }
            SSection(title: L10n.s("Alert display"), trailingSpace: 0) {
                SCard {
                    SMenuRow(title: L10n.s("Show alerts on"), help: L10n.s("Which display gets the small alerts."), key: "live.hudDisplay", options: ["Under pointer", "Main display", "All displays"], selected: "Under pointer", symbols: ["Under pointer": "cursorarrow.rays", "Main display": "display", "All displays": "display.2"])
                    SMenuRow(title: L10n.s("In fullscreen"), help: L10n.s("What happens over fullscreen apps."), key: "live.fullscreen", options: ["Show all", "Hide all"], selected: "Hide all", symbols: ["Show all": "eye", "Hide all": "eye"])
                }
            }
        }
        .onAppear { readWifiLocation() }
        // A permission changed in System Settings, or the Location prompt just
        // closed, updates the card on return. Notification only: no timer.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if wifiNamesOn { readWifiLocation() }
        }
    }

    private func live(_ title: String, _ subtitle: String, _ key: String, on: Bool = true, help: String? = nil) -> some View {
        SToggleRow(L10n.s(title), key: "live.\(key)", on: on, subtitle: L10n.s(subtitle), help: help.map { L10n.s($0) })
    }

    private func externalNotch(width: CGFloat) -> some View {
        VStack {
            Capsule().fill(.black).frame(width: width, height: 9).padding(.top, 5)
            Spacer()
        }
    }

    // MARK: - Wi-Fi name permission

    /// The one permission behind this page. It is shown only while the owner
    /// has Wi-Fi names on, and it reports the real authorization state rather
    /// than assuming the prompt was accepted.
    private func wifiPermissionRow(_ status: CLAuthorizationStatus) -> some View {
        let allowed = Self.wifiAllowed(status)
        return SRow(
            title: Self.wifiTitle(status),
            help: allowed ? nil : L10n.s("Needs Location access. Droppy asks only when you turn this on, never at launch; if access is denied the card offers a Settings action."),
            symbol: Self.wifiSymbol(status),
            height: 44
        ) {
            HStack(spacing: 6) {
                if !allowed {
                    if status == .denied || status == .restricted {
                        SSetUp(label: L10n.s("Open settings"), name: "Location settings", chevron: false) {
                            NSWorkspace.shared.open(Self.locationSettingsURL)
                        }
                        .accessibilityHint(L10n.s("Wi-Fi network name"))
                    } else {
                        SSetUp(label: L10n.s("Allow"), name: "Location access", chevron: false) {
                            WifiReader.shared.userDidEnable()
                            readWifiLocation()
                        }
                        .accessibilityHint(L10n.s("Wi-Fi network name"))
                    }
                    SSetUp(label: L10n.s("Refresh"), name: "Refresh location access", chevron: false) {
                        readWifiLocation()
                    }
                    .accessibilityHint(L10n.s("Wi-Fi network name"))
                }
            }
        }
    }

    /// Reads the current Location authorization without prompting. Isolated
    /// reviews leave it nil so a host permission never leaks into a snapshot.
    private func readWifiLocation() {
        guard !AppRuntime.isIsolated else {
            wifiLocation = nil
            return
        }
        wifiLocation = CLLocationManager().authorizationStatus
    }

    private static func wifiAllowed(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorized || status == .authorizedAlways
    }

    private static func wifiTitle(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorized, .authorizedAlways: L10n.s("Location allowed")
        case .denied: L10n.s("Location denied")
        case .restricted: L10n.s("Location unavailable")
        case .notDetermined: L10n.s("Location not asked yet")
        @unknown default: L10n.s("Location unavailable")
        }
    }

    private static func wifiSymbol(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorized, .authorizedAlways: "location.fill"
        case .notDetermined: "location"
        default: "exclamationmark.triangle.fill"
        }
    }
}

struct LiveMock: View {
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(.black).frame(width: 50, height: 50)
                .overlay {
                    Circle().stroke(DroppyUI.amber, lineWidth: 3).frame(width: 34, height: 34)
                    Image(systemName: "timer").font(DroppyUI.titleFont()).foregroundStyle(DroppyUI.amber)
                }
            HStack(spacing: 8) {
                Image(systemName: "phone.fill").font(DroppyUI.font(16))
                Text("05:12").font(DroppyUI.font(19, .medium)).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                Spacer()
                HStack(spacing: 2) {
                    ForEach([5, 9, 12, 16, 12, 18, 14, 20, 12, 16, 9, 6, 4], id: \.self) { height in
                        Capsule().frame(width: 2.2, height: CGFloat(height))
                    }
                }
            }
            .foregroundStyle(DroppyUI.Palette.liveGreen)
            .padding(.horizontal, 20)
            .frame(minWidth: 210 * DroppyUI.typeScale, minHeight: 44 * DroppyUI.typeScale)
            .background(.black, in: Capsule())
            Circle().fill(.black).frame(width: 50, height: 50)
                .overlay { SampleArtwork(size: 32, radius: 16) }
        }
    }
}

/// Hidden folders are never tracked (no rows, laps, overlaps, approvals go
/// back to the agent's own prompt); the lap data they left can be deleted.
struct AgentPrivacySettings: View {
    @State private var folders = LapPrivacy.hiddenFolders()
    @State private var status: String?
    @State private var statusFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SCard {
                ForEach(folders, id: \.self) { folder in
                    // The folder's own name is the title; the abbreviated path
                    // below it can wrap without pushing the Remove button out.
                    SRow(title: folderName(folder),
                         subtitle: (folder as NSString).abbreviatingWithTildeInPath,
                         help: L10n.s("Never tracked")) {
                        SSetUp(label: L10n.s("Remove"), name: "Remove \(folderName(folder))", chevron: false) {
                            folders.removeAll { $0 == folder }
                            LapPrivacy.setHiddenFolders(folders)
                        }
                        .accessibilityLabel(L10n.f("Remove %@", folderName(folder)))
                        .accessibilityHint(folder)
                    }
                }
                SButtonRow(title: L10n.s("Hidden folders"), help: folders.isEmpty
                           ? L10n.s("Agents working in these folders are never shown, and their approvals stay in the terminal.")
                           : L10n.f("%lld hidden", folders.count), button: L10n.s("Add folder…")) { addFolder() }
            }
            SCard {
                SButtonRow(title: L10n.s("Delete old lap data"), help: L10n.s("Laps were removed. This clears what they left in ~/.notchagent and lap edits. Agents' own logs are theirs and stay."), button: L10n.s("Delete…")) { deleteAll() }
            }
            if let status {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: statusFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(DroppyUI.systemFont(.s12))
                        .foregroundStyle(statusFailed ? DroppyUI.caution : DroppyUI.Palette.liveGreen)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    Text(status)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(status)
            }
        }
    }

    private func folderName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.s("Hide")
        guard panel.runModal() == .OK else { return }
        folders = Array(Set(folders + panel.urls.map(\.path))).sorted()
        LapPrivacy.setHiddenFolders(folders)
    }

    private func deleteAll() {
        let alert = NSAlert()
        alert.messageText = L10n.s("Delete old lap data?")
        alert.informativeText = L10n.s("This removes Droppy's lap database (~/.notchagent/data.db) and your lap edits. It can't be undone. Claude Code and Codex keep their own logs.")
        alert.addButton(withTitle: L10n.s("Delete"))
        alert.addButton(withTitle: L10n.s("Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Only Droppy's own files, by exact name; the folder goes only if that leaves it empty.
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".notchagent", isDirectory: true)
        var failure: Error?
        for name in ["data.db", "data.db-wal", "data.db-shm"] {
            let file = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            do { try FileManager.default.removeItem(at: file) }
            catch { failure = failure ?? error }
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            do { try FileManager.default.removeItem(at: folder) }
            catch { failure = failure ?? error }
        }
        UserDefaults.droppy.removeObject(forKey: LapEdits.key)
        if let failure {
            status = L10n.f("Failed: %@", failure.localizedDescription)
            statusFailed = true
        } else {
            status = L10n.s("Lap data deleted.")
            statusFailed = false
        }
    }
}

/// Per agent: whether the hook is installed, current and reachable, with
/// Connect / Repair and Disconnect. Every change backs the config up first.
struct AgentHookSettings: View {
    @ObservedObject private var center = AgentHookCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SCard {
                ForEach(AgentHookInstaller.Agent.allCases) { agent in
                    let status = center.statuses[agent]
                    SRow(title: L10n.s(agent.displayName),
                         subtitle: help(agent, status),
                         symbol: symbol(status),
                         height: 54) {
                        if center.busy == agent {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel(agent.displayName)
                        } else if let status {
                            HStack(spacing: 6) {
                                if !status.isGood {
                                    let label = status.installed || status.stale ? L10n.s("Repair") : L10n.s("Connect")
                                    SSetUp(label: label, name: "\(agent.displayName) hook", chevron: false) {
                                        center.connect(agent)
                                    }
                                    .accessibilityLabel("\(label) \(agent.displayName)")
                                }
                                if status.installed || status.stale {
                                    SSetUp(label: L10n.s("Disconnect"), name: "Disconnect \(agent.displayName)", chevron: false) {
                                        center.disconnect(agent)
                                    }
                                    .accessibilityLabel("\(L10n.s("Disconnect")) \(agent.displayName)")
                                }
                            }
                            // Each setup button can expand to 260pt. Keep the
                            // pair at label width so the status can wrap.
                            .fixedSize(horizontal: true, vertical: false)
                            // One hook change at a time: a second click would be
                            // ignored by AgentHookCenter, so block it and dim it.
                            .disabled(center.busy != nil)
                            .opacity(center.busy == nil ? 1 : 0.45)
                        }
                    }
                }
            }
            if let message = center.message {
                AgentHookStatusMessage(message: message)
            }
        }
        .onAppear { center.refresh(force: true) }
    }

    private func symbol(_ status: AgentHookInstaller.Status?) -> String {
        guard let status else { return "clock" }
        return status.isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    private func help(_ agent: AgentHookInstaller.Agent, _ status: AgentHookInstaller.Status?) -> String {
        guard let status else { return L10n.s("Checking…") }
        var parts = [L10n.s(status.summary)]
        if status.installed {
            parts.append(status.current ? L10n.s("hook is current") : L10n.s("hook is out of date"))
            parts.append(status.reachable ? L10n.s("Droppy is listening") : L10n.s("Droppy isn't listening"))
            // The summary already says so when Codex doesn't trust it.
            if status.trusted == true { parts.append(L10n.s("Codex trusts it")) }
        } else if !AgentHookCenter.cliInstalled(agent) {
            parts.append(L10n.f("%@ isn't installed on this Mac", agent.displayName))
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// The last connect/disconnect result. It can be a success or a failure, so it
/// stays neutral and wraps; it never replaces the per-agent Repair buttons.
private struct AgentHookStatusMessage: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(DroppyUI.systemFont(.s13))
                .foregroundStyle(SettingsMetrics.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(message)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }
}
