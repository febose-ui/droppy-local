import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live Activities

struct LiveActivitiesPane: View {
    var body: some View {
        SPinnedPage(caption: "Multi Live Activities") {
            CloudBanner(width: SettingsMetrics.contentWidth, height: 190, seed: 14) { LiveMock() }
        } content: {
            SSection(title: "Layout") {
                SCard { SToggleRow("Multi Live Activities", key: "live.multi", on: true) }
            }
            .padding(.top, 30)
            SSection(title: "System") {
                SCard {
                    live("Volume", "Takes over the volume overlay", "volume")
                    live("Brightness", "Takes over the brightness overlay", "brightness")
                    live("Keyboard brightness", "Takes over the backlight overlay", "keyboard")
                    live("Battery status", "Charging and low power", "battery")
                    live("Caps Lock", "Shows on or off", "capsLock")
                    live("Recording status", "Microphone and screen in use", "recording")
                    live("Screen recording", "Controls and a preview of the clip", "screenRecording")
                    live("Droppy updates", "When a new build is ready", "updates")
                    live("AirPods & headphones", "When they connect", "airpods")
                    live("Focus mode", "When it changes", "focus", on: false)
                    live("No internet", "When you go offline", "offline")
                    live("VPN connected", "Tunnel and time connected", "vpn")
                    live("Wi-Fi", "Network and hotspot battery", "wifi")
                    live("External drives", "Connected, with an Eject button", "drives")
                }
            }
            SSection(title: "Agent monitor") {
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
            SSection(title: "Ask") {
                AskSettings()
            }
            SSection(title: "Agent privacy") {
                AgentPrivacySettings()
            }
            SSection(title: "Droplets") {
                SCard {
                    droplet("Meetings", "Call time and live audio", "phone.fill", Color(hex: "#30D158"))
                    droplet("Calendar", "How far through an event you are", "calendar", Color(hex: "#FF453A"))
                    droplet("Notifications", "Alerts as they arrive", "bell.fill", Color(hex: "#FF453A"))
                    droplet("High Alert", "While the Mac is kept awake", "cup.and.saucer.fill", Color(hex: "#FF9F0A"))
                    droplet("Termi-Notch", "A terminal in the notch", "terminal.fill", .white)
                    droplet("Agents", "Coding agent progress", "cpu.fill", Color(hex: "#5E5CE6"))
                }
                .padding(.bottom, 10)
                VStack(spacing: 10) {
                    SCard { SButtonRow(title: "Wi-Fi network names", help: "Allow location access so network names can be read.", button: "Allow…") }
                    SCard { SMenuRow(title: "Drive card duration", help: "How long the drive card stays up.", key: "live.driveDuration", options: ["3s", "6s", "10s"], selected: "6s") }
                    SCard { SToggleRow("Hide the macOS capture thumbnail", key: "live.hideThumb", help: "Show captures here instead of in the corner.") }
                }
            }
            SSection(title: "Visibility") {
                SCard {
                    SThumbRow("Show on external displays", key: "live.external", selected: "When active", help: "When the island appears on other screens.", thumbWidth: 73, thumbHeight: 50, choices: [
                        SThumbChoice(id: "Never", notch: AnyView(EmptyView())),
                        SThumbChoice(id: "When active", notch: AnyView(externalNotch(width: 50))),
                        SThumbChoice(id: "Always", notch: AnyView(externalNotch(width: 28))),
                    ])
                    SToggleRow("Hide physical notch", key: "live.hideNotch", help: "Paint the menu bar black around the notch.")
                }
            }
            SSection(title: "Behavior") {
                SCard {
                    SMenuRow(title: "Show compact HUDs on", help: "Which display gets the small overlays.", key: "live.hudDisplay", options: ["Under pointer", "Main display", "All displays"], selected: "Under pointer", symbols: ["Under pointer": "cursorarrow.rays", "Main display": "display", "All displays": "display.2"])
                    SMenuRow(title: "In fullscreen", help: "What happens over fullscreen apps.", key: "live.fullscreen", options: ["Show all", "Hide all"], selected: "Hide all", symbols: ["Show all": "eye", "Hide all": "eye"])
                }
            }
        }
    }

    private func live(_ title: String, _ subtitle: String, _ key: String, on: Bool = true) -> some View {
        SToggleRow(title, key: "live.\(key)", on: on, subtitle: subtitle)
    }

    private func droplet(_ title: String, _ subtitle: String, _ symbol: String, _ tint: Color) -> some View {
        DropletLiveRow(title: title, subtitle: subtitle, symbol: symbol, tint: tint)
    }

    private func externalNotch(width: CGFloat) -> some View {
        VStack {
            Capsule().fill(.black).frame(width: width, height: 9).padding(.top, 5)
            Spacer()
        }
    }
}

struct DropletLiveRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    @AppStorage private var isOn: Bool
    @EnvironmentObject private var model: SettingsModel

    init(title: String, subtitle: String, symbol: String, tint: Color) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        _isOn = AppStorage(wrappedValue: false, "settings.live.droplet.\(title)", store: .droppy)
    }

    var body: some View {
        SRow(title: title, subtitle: subtitle, tile: AnyView(Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(tint).frame(width: 14))) {
            HStack(spacing: 10) {
                SSetUp(label: "Set up", name: title, chevron: false)
                SSwitch(isOn: $isOn)
            }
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
                           ? "Agents working in these folders are never tracked: no rows, laps or overlaps, and their approvals stay in the terminal."
                           : "\(folders.count) hidden", button: "Add folder\u{2026}") { addFolder() }
            }
            SCard {
                SButtonRow(title: "Export all lap data", help: "Every lap from the last 30 days as JSON with full replays, masked.", button: "Export\u{2026}") { export() }
                SButtonRow(title: "Delete all lap data", help: "Clears ~/.notchagent/data.db and lap edits. Agents' own logs are theirs and stay.", button: "Delete\u{2026}") { deleteAll() }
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

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "droppy-laps.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            let since = Date().addingTimeInterval(-30 * 86_400)
            let hidden = LapPrivacy.hiddenFolders()
            AgentHub.shared.flushNow()
            let hooked = await AgentHub.shared.lapRecorder?.laps(since: since) ?? []
            let logged = await SessionLapReader.shared.laps(since: since, hidden: hidden)
            let laps = LapBoard.merge(hook: hooked.filter { !LapPrivacy.isHidden($0.repoPath, hidden: hidden) }, log: logged)
            do {
                try LapExport.render(laps, level: .replay, format: .json).write(to: url, atomically: true, encoding: .utf8)
                status = "Exported \(laps.count) laps to \(url.lastPathComponent), masked."
            } catch {
                status = "Couldn't write \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    private func deleteAll() {
        let alert = NSAlert()
        alert.messageText = "Delete all lap data?"
        alert.informativeText = "This clears Droppy's lap database and your trims, splits and hides. It can't be undone. Claude Code and Codex keep their own logs, so laps read from them will come back."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor in
            await AgentHub.shared.lapRecorder?.clear()
            UserDefaults.droppy.removeObject(forKey: LapEdits.key)
            status = "Lap data deleted."
        }
    }
}

/// Ask's AI part runs on the user's own Anthropic key (Keychain only);
/// without one, Ask takes direct commands. Shortcuts and scripts run only
/// when listed here.
struct AskSettings: View {
    @State private var keySet = AnthropicKey.isSet
    @State private var draft = ""
    @State private var shortcuts = AskApprovals.shortcuts()
    @State private var scripts = AskApprovals.scripts()
    @State private var newShortcut = ""

    var body: some View {
        VStack(spacing: 10) {
            SCard {
                SRow(title: "Anthropic API key", help: keySet
                     ? "Saved in your Keychain. Requests go straight to api.anthropic.com with it; nothing else is sent anywhere."
                     : "Optional. With your own key, Ask understands requests in your own words. Without one it takes direct commands.", height: 54) {
                    if keySet {
                        SSetUp(label: "Remove", name: "Anthropic API key", chevron: false) {
                            AnthropicKey.remove(); keySet = false
                        }
                    } else {
                        HStack(spacing: 6) {
                            SecureField("sk-ant-\u{2026}", text: $draft).textFieldStyle(.roundedBorder).frame(width: 170)
                            SSetUp(label: "Save", name: "Save key", chevron: false) {
                                keySet = AnthropicKey.save(draft); draft = ""
                            }
                        }
                    }
                }
            }
            SCard {
                ForEach(shortcuts, id: \.self) { name in
                    SRow(title: name, help: "Shortcut Ask may run", height: 40) {
                        SSetUp(label: "Remove", name: name, chevron: false) {
                            shortcuts.removeAll { $0 == name }; AskApprovals.setShortcuts(shortcuts)
                        }
                    }
                }
                SRow(title: "Approved shortcuts", help: "Exact names from the Shortcuts app.", height: 44) {
                    HStack(spacing: 6) {
                        TextField("Shortcut name", text: $newShortcut).textFieldStyle(.roundedBorder).frame(width: 150)
                        SSetUp(label: "Add", name: "Add shortcut", chevron: false) {
                            let name = newShortcut.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty, !shortcuts.contains(name) else { return }
                            shortcuts.append(name); AskApprovals.setShortcuts(shortcuts); newShortcut = ""
                        }
                    }
                }
            }
            SCard {
                ForEach(scripts.keys.sorted(), id: \.self) { name in
                    SRow(title: name, help: (scripts[name] ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~"), height: 40) {
                        SSetUp(label: "Remove", name: name, chevron: false) {
                            scripts[name] = nil; AskApprovals.setScripts(scripts)
                        }
                    }
                }
                SButtonRow(title: "Approved scripts", help: "Executable files Ask may run, by name. Nothing else runs.", button: "Add script\u{2026}") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = true
                    panel.allowsMultipleSelection = false
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    scripts[url.deletingPathExtension().lastPathComponent] = url.path
                    AskApprovals.setScripts(scripts)
                }
            }
        }
    }
}
