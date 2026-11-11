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
                    live("File tray", "Appears after a drop", "fileTray")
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
            SSection(title: "Droplets") {
                SCard {
                    droplet("Meetings", "Call time and live audio", "phone.fill", Color(hex: "#30D158"))
                    droplet("Pomodoro", "Focus and break countdown", "clock.fill", .white)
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
