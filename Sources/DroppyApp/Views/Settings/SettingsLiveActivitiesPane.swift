import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live Activities

struct LiveActivitiesPane: View {
    /// Mirrors the Wi-Fi-name switch so turning it on can request Location
    /// permission. This is the only place a prompt is triggered: never launch.
    @AppStorage(LiveActivityKeys.full(LiveActivityKeys.wifiName), store: .droppy) private var wifiNamesOn = false

    var body: some View {
        SPinnedPage(caption: "Live Activities") {
            CloudBanner(width: SettingsMetrics.contentWidth, height: 190, seed: 14) { LiveMock() }
        } content: {
            // Every switch here is read by LiveActivityCenter or a service it drives.
            SSection(title: "System alerts", subtitle: "Shown in the notch when something changes.") {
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
                    SMenuRow(title: "Drive card duration", help: "How long the drive card stays up.", key: "live.driveDuration", options: ["3s", "6s", "10s"], selected: "6s")
                    // New readers are opt-in. Wi-Fi is the only one that needs a
                    // permission, and it is requested from the switch's onChange.
                    live("Downloaded file", "When a download finishes", LiveActivityKeys.downloads, on: false)
                    live("Bluetooth battery", "AirPods and headset charge", LiveActivityKeys.bluetoothBattery, on: false)
                    live("Screen recording", "When a recording app is on screen", LiveActivityKeys.screenRecording, on: false,
                         help: "Public window ownership is a hint, not proof. Droppy can't stop another app's recording; the card says so.")
                    live("Wi-Fi network name", "Shows the network you're on", LiveActivityKeys.wifiName, on: false,
                         help: "Needs Location access. Droppy asks only when you turn this on, never at launch; if access is denied the card offers a Settings action.")
                    .onChange(of: wifiNamesOn) { _, on in
                        if on { Task { @MainActor in WifiReader.shared.userDidEnable() } }
                    }
                    SRow(title: "Keyboard brightness",
                         subtitle: KeyboardBrightnessReader.unsupportedText,
                         help: "There is no public API to read the keyboard backlight on macOS, so no switch is offered.") {
                        EmptyView()
                    }
                }
            }
            .padding(.top, 30)
            SSection(title: L10n.s("Meetings"), subtitle: L10n.s("Shown while a call is open.")) {
                SCard {
                    SToggleRow(L10n.s("Meeting controls"), key: CallSettings.controlsEnabledKey, on: false,
                               help: L10n.s("Show mute, camera, share and leave on the call card. Each click sends the meeting app's own shortcut; Accessibility is only asked for then."))
                }
            }
            SSection(title: "Agents") {
                SCard {
                    SToggleRow("Show agent menu bar item", key: AgentMenuBarItem.enabledKey, on: true)
                    SToggleRow("Show task in menu bar title", key: "settings.agents.taskInMenuBar", on: false,
                               help: "Uses more menu bar space. The task is always available in the menu and tooltip.")
                    ForEach(AgentSession.Tool.allCases, id: \.self) { tool in
                        SToggleRow(tool == .claude ? "Claude Code" : tool.rawValue,
                                   key: AgentVisibility.key(tool), on: true,
                                   help: "Show this source in Agents, the closed pill and menu bar. Turning it off stops reading it.")
                    }
                }
            }
            SSection(title: "Connections") {
                AgentHookSettings()
            }
            SSection(title: "Checkpoints") {
                SCard {
                    SToggleRow("Checkpoint before approved commands", key: "agents.checkpoints", on: true,
                               subtitle: "Saves a snapshot of the project before an approved command runs, so Undo to checkpoint can put the files back. Your branch, staged changes and stash are never touched.")
                }
            }
            SSection(title: "Agent privacy") {
                AgentPrivacySettings()
            }
            SSection(title: "Visibility") {
                SCard {
                    SThumbRow("Show on external displays", key: "live.external", selected: "When active", help: "When the island appears on other screens.", thumbWidth: 73, thumbHeight: 50, choices: [
                        SThumbChoice(id: "Never", notch: AnyView(EmptyView())),
                        SThumbChoice(id: "When active", notch: AnyView(externalNotch(width: 50))),
                        SThumbChoice(id: "Always", notch: AnyView(externalNotch(width: 28))),
                    ])
                    SMenuRow(title: "Show the island on", help: "On a display without a notch it's a small pill at the top centre, under the menu bar, with the same pages and approvals.",
                             key: "island.display", options: IslandDisplays.options, selected: IslandDisplays.every,
                             symbols: [IslandDisplays.every: "display.2", IslandDisplays.main: "display"])
                    SToggleRow("Hide physical notch", key: "live.hideNotch", help: "Paint the menu bar black around the notch.")
                }
            }
            SSection(title: "Alert display") {
                SCard {
                    SMenuRow(title: "Show alerts on", help: "Which display gets the small alerts.", key: "live.hudDisplay", options: ["Under pointer", "Main display", "All displays"], selected: "Under pointer", symbols: ["Under pointer": "cursorarrow.rays", "Main display": "display", "All displays": "display.2"])
                    SMenuRow(title: "In fullscreen", help: "What happens over fullscreen apps.", key: "live.fullscreen", options: ["Show all", "Hide all"], selected: "Hide all", symbols: ["Show all": "eye", "Hide all": "eye"])
                }
            }
        }
    }

    private func live(_ title: String, _ subtitle: String, _ key: String, on: Bool = true, help: String? = nil) -> some View {
        SToggleRow(title, key: "live.\(key)", on: on, subtitle: subtitle, help: help)
    }

    private func externalNotch(width: CGFloat) -> some View {
        VStack {
            Capsule().fill(.black).frame(width: width, height: 9).padding(.top, 5)
            Spacer()
        }
    }
}

struct LiveMock: View {
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(.black).frame(width: 50, height: 50)
                .overlay {
                    Circle().stroke(Color(hex: "#FF9F0A"), lineWidth: 3).frame(width: 34, height: 34)
                    Image(systemName: "timer").font(.system(size: 15)).foregroundStyle(Color(hex: "#FF9F0A"))
                }
            HStack(spacing: 8) {
                Image(systemName: "phone.fill").font(.system(size: 16))
                Text("05:12").font(.system(size: 19, weight: .medium))
                Spacer()
                HStack(spacing: 2) {
                    ForEach([5, 9, 12, 16, 12, 18, 14, 20, 12, 16, 9, 6, 4], id: \.self) { height in
                        Capsule().frame(width: 2.2, height: CGFloat(height))
                    }
                }
            }
            .foregroundStyle(Color(hex: "#30D158"))
            .padding(.horizontal, 20)
            .frame(width: 210, height: 44)
            .background(.black, in: Capsule())
            Circle().fill(.black).frame(width: 50, height: 50)
                .overlay { SampleArtwork(size: 32, radius: 16) }
        }
    }
}

/// Hidden folders are never tracked (no rows, laps, overlaps, approvals go
/// back to the agent's own prompt); lap data can be exported or deleted.
struct AgentPrivacySettings: View {
    @State private var folders = LapPrivacy.hiddenFolders()
    @State private var status: String?

    var body: some View {
        VStack(spacing: 10) {
            SCard {
                ForEach(folders, id: \.self) { folder in
                    SRow(title: (folder as NSString).abbreviatingWithTildeInPath, help: "Never tracked", height: 40) {
                        SSetUp(label: "Remove", name: folder, chevron: false) {
                            folders.removeAll { $0 == folder }
                            LapPrivacy.setHiddenFolders(folders)
                        }
                    }
                }
                SButtonRow(title: "Hidden folders", help: folders.isEmpty
                           ? "Agents working in these folders are never shown, and their approvals stay in the terminal."
                           : "\(folders.count) hidden", button: "Add folder\u{2026}") { addFolder() }
            }
            SCard {
                SButtonRow(title: "Delete old lap data", help: "Laps were removed. This clears what they left in ~/.notchagent and lap edits. Agents' own logs are theirs and stay.", button: "Delete\u{2026}") { deleteAll() }
            }
            if let status {
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Hide"
        guard panel.runModal() == .OK else { return }
        folders = Array(Set(folders + panel.urls.map(\.path))).sorted()
        LapPrivacy.setHiddenFolders(folders)
    }

    private func deleteAll() {
        let alert = NSAlert()
        alert.messageText = "Delete old lap data?"
        alert.informativeText = "This removes Droppy's lap database (~/.notchagent/data.db) and your lap edits. It can't be undone. Claude Code and Codex keep their own logs."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Only Droppy's own files, by exact name; the folder goes only if that leaves it empty.
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".notchagent", isDirectory: true)
        for name in ["data.db", "data.db-wal", "data.db-shm"] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
        }
        UserDefaults.droppy.removeObject(forKey: LapEdits.key)
        status = "Lap data deleted."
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
                    SRow(title: agent.displayName, subtitle: help(agent, status), height: 54) {
                        HStack(spacing: 6) {
                            if center.busy == agent {
                                ProgressView().controlSize(.small)
                            } else if let status {
                                if !status.isGood {
                                    SSetUp(label: status.installed || status.stale ? "Repair" : "Connect", name: "\(agent.displayName) hook", chevron: false) {
                                        center.connect(agent)
                                    }
                                }
                                if status.installed || status.stale {
                                    SSetUp(label: "Disconnect", name: "Disconnect \(agent.displayName)", chevron: false) { center.disconnect(agent) }
                                }
                            }
                        }
                    }
                }
            }
            if let message = center.message {
                Text(message).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Connect adds Droppy's hook to the agent's own settings (~/.claude/settings.json, ~/.codex/hooks.json) and backs the file up first. Other hooks stay as they are.")
                .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { center.refresh(force: true) }
    }

    private func help(_ agent: AgentHookInstaller.Agent, _ status: AgentHookInstaller.Status?) -> String {
        guard let status else { return "Checking\u{2026}" }
        var parts = [status.summary]
        if status.installed {
            parts.append(status.current ? "hook is current" : "hook is out of date")
            parts.append(status.reachable ? "Droppy is listening" : "Droppy isn't listening")
            // The summary already says so when Codex doesn't trust it.
            if status.trusted == true { parts.append("Codex trusts it") }
        } else if !AgentHookCenter.cliInstalled(agent) {
            parts.append("\(agent.displayName) isn't installed on this Mac")
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
