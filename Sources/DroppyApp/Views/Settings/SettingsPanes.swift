import AppKit
import SwiftUI
import UniformTypeIdentifiers

let speedHelp = "How quickly this opens and closes."
let shortcutsHelp = "Choose the key combinations for this."

// MARK: - General

struct GeneralPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.smartExport, store: .droppy) private var smartExport = false
    @AppStorage(SettingsKey.smartExportFolder, store: .droppy) private var exportFolder = ""
    @AppStorage("settings.general.trackedFolders", store: .droppy) private var trackedFolders = false

    var body: some View {
        SPage {
            SSection(title: "Startup") {
                SCard {
                    SRow(title: "Launch at login", help: "Start Droppy when you log in.") { SSwitch(isOn: $store.launchAtLogin) }
                    SRow(title: "Visibility") {
                        HStack(spacing: 18) {
                            SCheck("Menu bar icon", key: SettingsKey.menuBarIcon, on: true)
                            SCheck("Dock icon", key: SettingsKey.dockIcon)
                        }
                    }
                }
            }
            SSection(title: L10n.s("Language")) {
                SCard {
                    SRow(title: L10n.s("App language"), help: L10n.s("Applies to the island, Settings and menus. Uses your system language by default.")) {
                        LanguageMenu()
                    }
                }
            }
            SSection(title: "Appearance and access") {
                SCard {
                    SLinkRow(title: "Appearance", subtitle: "Accent colour, surface and menu icon.", route: .appearance, iconRoute: .appearance)
                    SLinkRow(title: "Permissions", subtitle: "See and change what Droppy can access.", route: .permissions, iconRoute: .permissions)
                }
            }
            SSection(title: "Notch") {
                SCard {
                    SThumbRow("Right-click Notch", key: SettingsKey.rightClickNotch, selected: "Open settings", help: "What a right-click on the closed notch does.", choices: [
                        SThumbChoice(id: "Open settings", notch: AnyView(thumbNotch("gearshape.fill"))),
                        SThumbChoice(id: "Hide", notch: AnyView(thumbNotch("eye.fill"))),
                    ])
                    SToggleRow("Right-click to reveal", key: SettingsKey.rightClickReveal, on: true, help: "Bring a hidden notch back with a right-click.")
                    SToggleRow("Hold to reveal", key: SettingsKey.holdToReveal, help: "Press and hold to open the notch.")
                    SToggleRow("Haptic feedback", key: SettingsKey.hapticFeedback, on: true, help: "A light trackpad tap when the notch opens.")
                    SToggleRow("Hide in Mission Control", key: SettingsKey.hideInMissionControl, help: "Keep the notch out of Mission Control.")
                    SToggleRow("Hide from screenshots", key: SettingsKey.hideFromScreenshots, help: "Leave the notch out of screenshots and recordings.")
                }
            }
            SSection(title: "Hide in apps", subtitle: "The notch steps aside and clicks pass through while these apps are frontmost.") {
                SAppList(key: SettingsKey.hideInApps)
            }
            SSection(title: "Files", subtitle: "What happens to files you drag into a basket or the shelf.") {
                SCard {
                    SToggleRow("Auto-remove", key: SettingsKey.autoRemove, help: "Take files off a basket once they are dragged out.")
                    SToggleRow("Protect originals", key: SettingsKey.protectOriginals, help: "Keep a private copy in a basket, so moving or changing the original does not affect it.")
                }
            }
            SSection(title: "Quick Actions") {
                SCard {
                    SToggleRow("Show Quick Actions", key: "general.quickActions", on: true, help: "Show action tiles when dragging files.")
                    SBlockRow(title: "Quick Action tiles") {
                        CloudBanner(width: SettingsMetrics.innerWidth, height: 120, seed: 5) { QuickTilesEditor() }
                        HStack(spacing: 6) {
                            Image(systemName: "hand.tap.fill").font(.system(size: 11))
                            Text("Tap a tile to change or remove it, or + to add one. They appear while you drag files.")
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                    }
                }
            }
            SSection(title: "Automation", trailingSpace: 0) {
                SCard {
                    SToggleRow("Copy text from images", key: "general.autoOCR", help: "When Droppy reads text from an image, copy it to the clipboard straight away.")
                    SToggleRow("Smart Export", key: SettingsKey.smartExport, help: "Save converted files to a folder you choose.")
                    if smartExport {
                        SRow(title: "Export folder", help: "Converted files go here.") {
                            SSetUp(label: exportFolderName, chevron: false, action: chooseExportFolder)
                        }
                    }
                    SToggleRow("Tracked folders", key: "general.trackedFolders", help: "Add new files from chosen folders to Clips.")
                }
                if trackedFolders { SFolderList(key: SettingsKey.trackedFolderList).padding(.top, 10) }
            }
        }
    }

    private var exportFolderName: String {
        exportFolder.isEmpty ? "Choose…" : FileManager.default.displayName(atPath: exportFolder)
    }

    private func chooseExportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.begin { response in
            if response == .OK, let url = panel.url { exportFolder = url.path }
        }
    }

    private func thumbNotch(_ symbol: String) -> some View {
        VStack {
            NotchMock(bottomRadius: 7)
                .fill(.black)
                .frame(width: 84, height: 23)
                .overlay { Image(systemName: symbol).font(.system(size: 8)).foregroundStyle(.white) }
            Spacer()
        }
    }
}

// MARK: - Appearance and permissions (General sub-pages)

struct AppearancePane: View {
    @ObservedObject var store: DroppyStore

    var body: some View {
        SPage {
            SSection(title: "Accent colour") {
                SCard {
                    VStack(spacing: 0) {
                        SRowSeparator()
                        HStack(spacing: 8) {
                            ForEach(Array(DroppyPalette.presets.enumerated()), id: \.element) { index, hex in
                                Button { store.accentHex = hex } label: {
                                    Circle()
                                        .fill(DroppyPalette.color(hex))
                                        .frame(width: 22, height: 22)
                                        .padding(3)
                                        .overlay { Circle().strokeBorder(store.accentHex == hex ? .white : .clear, lineWidth: 1.5) }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(IslandAccessibility.accentSwatch(
                                    index: index, count: DroppyPalette.presets.count, selected: store.accentHex == hex))
                                .accessibilityAddTraits(store.accentHex == hex ? .isSelected : [])
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 50)
                    }
                }
            }
            SSection(title: "Island") {
                SCard {
                    SRow(title: "Surface") {
                        Picker("", selection: $store.finish) {
                            ForEach(IslandFinish.allCases) { Text($0.name).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    SRow(title: "Menu icon") {
                        Picker("", selection: $store.menuIcon) {
                            ForEach(IslandMenuIcon.allCases) { Text($0.name).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
        }
    }
}

struct PermissionsPane: View {
    private func open(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    var body: some View {
        SPage {
            SSection(title: "System access", trailingSpace: 0) {
                SCard {
                    SButtonRow(title: "Calendars", help: "Used when no school timetable is available.", button: "Open") { open("Privacy_Calendars") }
                    SButtonRow(title: "Automation", help: "Lets Droppy control Music and Spotify.", button: "Open") { open("Privacy_Automation") }
                }
            }
        }
    }
}

/// Language picker: persists `settings.language` and applies the override live.
private struct LanguageMenu: View {
    @AppStorage(SettingsKey.language, store: .droppy) private var language = "en"

    var body: some View {
        Picker("", selection: $language) {
            ForEach(L10n.pickerLocales, id: \.code) { Text($0.label).tag($0.code) }
        }
        .labelsHidden()
        .onAppear { if language.isEmpty { language = "en" } }
        .onChange(of: language) { _, newValue in L10n.applyOverride(newValue) }
    }
}
