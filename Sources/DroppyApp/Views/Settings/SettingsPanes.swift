import AppKit
import SwiftUI
import UniformTypeIdentifiers

var speedHelp: String { L10n.s("How quickly this opens and closes.") }
var shortcutsHelp: String { L10n.s("Choose the key combinations for this.") }

// MARK: - General

private struct VisibilityChecks: View {
    @AppStorage(SettingsKey.menuBarIcon, store: .droppy) private var menuBarIcon = true
    @AppStorage(SettingsKey.dockIcon, store: .droppy) private var dockIcon = AppVisibilityGuard.dockIconVisibleByDefault

    var body: some View {
        HStack(spacing: 18) {
            DroppyCheckboxRepresentable(title: L10n.s("Menu bar icon"), isOn: menuBarBinding)
                .fixedSize()
            DroppyCheckboxRepresentable(title: L10n.s("Dock icon"), isOn: dockBinding)
                .fixedSize()
        }
    }

    private var menuBarBinding: Binding<Bool> {
        Binding(get: { menuBarIcon }, set: { value in
            if value || AppVisibilityGuard.mayDisable(.menuBar, menuBar: menuBarIcon, dock: dockIcon) {
                menuBarIcon = value
            }
        })
    }

    private var dockBinding: Binding<Bool> {
        Binding(get: { dockIcon }, set: { value in
            if value || AppVisibilityGuard.mayDisable(.dock, menuBar: menuBarIcon, dock: dockIcon) {
                dockIcon = value
            }
        })
    }
}

struct GeneralPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.smartExport, store: .droppy) private var smartExport = false
    @AppStorage(SettingsKey.smartExportFolder, store: .droppy) private var exportFolder = ""
    @AppStorage(SettingsKey.trackedFolders, store: .droppy) private var trackedFolders = false

    var body: some View {
        SPage {
            SSection(title: L10n.s("Startup")) {
                SCard {
                    SRow(title: L10n.s("Launch at login"), help: L10n.s("Start Droppy when you log in.")) {
                        SSwitch(isOn: $store.launchAtLogin, label: L10n.s("Launch at login"))
                            .accessibilityLabel(L10n.s("Launch at login"))
                    }
                    SRow(title: L10n.s("Visibility"), subtitle: L10n.s("At least one stays on so Droppy remains reachable.")) {
                        VisibilityChecks()
                    }
                }
            }
            SSection(title: L10n.s("Power")) {
                SCard {
                    SRow(title: L10n.s("Stay awake"), subtitle: L10n.s("Keep the display and Mac awake while you work.")) {
                        SSwitch(isOn: $store.stayAwakeEnabled, label: L10n.s("Stay awake"))
                            .accessibilityLabel(L10n.s("Stay awake"))
                    }
                    SRow(title: L10n.s("Duration"), help: L10n.s("Choose how long Stay Awake keeps running.")) {
                        Menu {
                            ForEach(StayAwakeDuration.allCases) { duration in
                                Button(duration.title) { store.stayAwakeDurationMinutes = duration.minutes }
                            }
                        } label: {
                            Text(StayAwakeDuration(minutes: store.stayAwakeDurationMinutes).title)
                                .font(DroppyUI.emphasisFont())
                                .lineLimit(1)
                        }
                        .accessibilityLabel(L10n.s("Duration"))
                        .accessibilityValue(StayAwakeDuration(minutes: store.stayAwakeDurationMinutes).title)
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
            SSection(title: L10n.s("Appearance and access")) {
                SCard {
                    SLinkRow(title: L10n.s("Appearance"), subtitle: L10n.s("Accent colour, surface and menu icon."), route: .appearance, iconRoute: .appearance)
                    SLinkRow(title: L10n.s("Permissions"), subtitle: L10n.s("See and change what Droppy can access."), route: .permissions, iconRoute: .permissions)
                }
            }
            SSection(title: L10n.s("Notch")) {
                SCard {
                    SThumbRow(L10n.s("Right-click Notch"), key: SettingsKey.rightClickNotch, selected: "Open settings", help: L10n.s("What a right-click on the closed notch does."), choices: [
                        SThumbChoice(id: "Open settings", notch: AnyView(thumbNotch("gearshape.fill"))),
                        SThumbChoice(id: "Hide", notch: AnyView(thumbNotch("eye.fill"))),
                    ])
                    SToggleRow(L10n.s("Right-click to reveal"), key: SettingsKey.rightClickReveal, on: true, help: L10n.s("Bring a hidden notch back with a right-click."))
                    SToggleRow(L10n.s("Hold to reveal"), key: SettingsKey.holdToReveal, help: L10n.s("Press and hold to open the notch."))
                    SToggleRow(L10n.s("Haptic feedback"), key: SettingsKey.hapticFeedback, on: true, help: L10n.s("A light trackpad tap when the notch opens."))
                    SToggleRow(L10n.s("Hide in Mission Control"), key: SettingsKey.hideInMissionControl, help: L10n.s("Keep the notch out of Mission Control."))
                    SToggleRow(L10n.s("Hide from screenshots"), key: SettingsKey.hideFromScreenshots, help: L10n.s("Leave the notch out of screenshots and recordings."))
                }
            }
            SSection(title: L10n.s("Hide in apps"), subtitle: L10n.s("The notch steps aside and clicks pass through while these apps are frontmost.")) {
                SAppList(key: SettingsKey.hideInApps)
            }
            SSection(title: L10n.s("Files"), subtitle: L10n.s("What happens to files you drag into a basket or the shelf.")) {
                SCard {
                    SToggleRow(L10n.s("Auto-remove"), key: SettingsKey.autoRemove, help: L10n.s("Take files off a basket once they are dragged out."))
                    SToggleRow(L10n.s("Protect originals"), key: SettingsKey.protectOriginals, help: L10n.s("Keep a private copy in a basket, so moving or changing the original does not affect it."))
                }
            }
            SSection(title: L10n.s("Quick Actions")) {
                SCard {
                    SToggleRow(L10n.s("Show Quick Actions"), key: "general.quickActions", on: true, help: L10n.s("Show action tiles when dragging files."))
                    SBlockRow(title: L10n.s("Quick Action tiles")) {
                        // Follow the card's inner width so the banner never
                        // spills past the 704pt column when it has to shrink.
                        GeometryReader { proxy in
                            CloudBanner(
                                width: min(SettingsMetrics.innerWidth, max(1, proxy.size.width)),
                                height: 120,
                                seed: 5
                            ) { QuickTilesEditor() }
                        }
                        .frame(height: 120)
                        HStack(spacing: 6) {
                            Image(systemName: "hand.tap.fill").font(DroppyUI.systemFont(.s11))
                            Text(L10n.s("Tap a tile to change or remove it, or + to add one. They appear while you drag files."))
                        }
                        .font(DroppyUI.systemFont(.s11))
                        .foregroundStyle(SettingsMetrics.secondary)
                    }
                }
            }
            SSection(title: L10n.s("Automation"), trailingSpace: 0) {
                SCard {
                    SToggleRow(L10n.s("Copy text from images"), key: "general.autoOCR", help: L10n.s("When Droppy reads text from an image, copy it to the clipboard straight away."))
                    SToggleRow(L10n.s("Notice new screenshots"), key: SettingsKey.watchScreenshots, subtitle: L10n.s("Watch the screenshot folder; macOS may ask permission."), help: L10n.s("Watch the folder where macOS saves screenshots (usually Desktop) and show new captures in the notch. When you turn this on, macOS may ask permission to access that folder."))
                    SToggleRow(L10n.s("Smart Export"), key: SettingsKey.smartExport, help: L10n.s("Save converted files to a folder you choose."))
                    if smartExport {
                        SRow(title: L10n.s("Export folder"), help: L10n.s("Converted files go here.")) {
                            SSetUp(label: exportFolderName, chevron: false, action: chooseExportFolder)
                                .accessibilityLabel(L10n.s("Export folder"))
                                .accessibilityValue(exportFolderName)
                                .accessibilityHint(L10n.s("Converted files go here."))
                        }
                    }
                    SToggleRow(L10n.s("Tracked folders"), key: "general.trackedFolders", help: L10n.s("Add new files from chosen folders to Clips."))
                }
                if trackedFolders { SFolderList(key: SettingsKey.trackedFolderList).padding(.top, 10) }
            }
        }
    }

    private var exportFolderName: String {
        exportFolder.isEmpty ? L10n.s("Choose…") : FileManager.default.displayName(atPath: exportFolder)
    }

    private func chooseExportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L10n.s("Choose")
        panel.begin { response in
            if response == .OK, let url = panel.url { exportFolder = url.path }
        }
    }

    private func thumbNotch(_ symbol: String) -> some View {
        VStack {
            NotchMock(bottomRadius: 7)
                .fill(.black)
                .frame(width: 84, height: 23)
                .overlay { Image(systemName: symbol).font(DroppyUI.systemFont(.s8)).foregroundStyle(.white) }
            Spacer()
        }
    }
}

// MARK: - Appearance and permissions (General sub-pages)

struct AppearancePane: View {
    @ObservedObject var store: DroppyStore

    var body: some View {
        SPage {
            SSection(title: L10n.s("Accent colour")) {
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
            SSection(title: L10n.s("Island")) {
                SCard {
                    SRow(title: L10n.s("Surface")) {
                        Picker("", selection: $store.finish) {
                            ForEach(IslandFinish.allCases) { Text(L10n.s($0.name)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel(L10n.s("Surface"))
                    }
                    SRow(title: L10n.s("Menu icon")) {
                        Picker("", selection: $store.menuIcon) {
                            ForEach(IslandMenuIcon.allCases) { Text(L10n.s($0.name)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel(L10n.s("Menu icon"))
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
            SSection(title: L10n.s("System access"), trailingSpace: 0) {
                SCard {
                    SButtonRow(title: L10n.s("Calendars"), help: L10n.s("Used when no school timetable is available."), button: L10n.s("Open")) { open("Privacy_Calendars") }
                    SButtonRow(title: L10n.s("Automation"), help: L10n.s("Lets Droppy control Music and Spotify."), button: L10n.s("Open")) { open("Privacy_Automation") }
                }
            }
        }
    }
}

/// Language picker: persists `settings.language` and applies the override live.
private struct LanguageMenu: View {
    @AppStorage(SettingsKey.language, store: .droppy) private var language = ""

    var body: some View {
        Picker("", selection: $language) {
            ForEach(L10n.pickerLocales, id: \.code) { Text(L10n.s($0.label)).tag($0.code) }
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(L10n.s("App language"))
        .onChange(of: language) { _, newValue in L10n.applyOverride(newValue.isEmpty ? nil : newValue) }
    }
}
