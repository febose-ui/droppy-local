import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let speedHelp = "How quickly this opens and closes."
private let shortcutsHelp = "Choose the key combinations for this."

// MARK: - General

struct GeneralPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.smartExport) private var smartExport = false
    @AppStorage(SettingsKey.smartExportFolder) private var exportFolder = ""
    @AppStorage("settings.general.trackedFolders") private var trackedFolders = false

    var body: some View {
        SPage {
            SSection {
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
            SSection(title: "File handling") {
                SCard {
                    SToggleRow("Auto-remove", key: SettingsKey.autoRemove, help: "Take files off the tray once they are dragged out.")
                    SToggleRow("Protect originals", key: SettingsKey.protectOriginals, help: "Keep a private copy in the tray, so moving or changing the source doesn’t affect it.")
                }
            }
            SSection(title: "Quick Actions") {
                SCard {
                    SToggleRow("Quick Actions", key: "general.quickActions", on: true, help: "Show action tiles when dragging files.")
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
            SSection(title: "Automation") {
                SCard {
                    SToggleRow("Auto-copy OCR text", key: "general.autoOCR", help: "Copy recognised text straight away.")
                    SToggleRow("Smart Export", key: SettingsKey.smartExport, help: "Save processed files to a folder you choose.")
                    if smartExport {
                        SRow(title: "Export folder", help: "Converted files go here.") {
                            SSetUp(label: exportFolderName, chevron: false, action: chooseExportFolder)
                        }
                    }
                    SToggleRow("Tracked folders", key: "general.trackedFolders", help: "Watch folders for new files.")
                }
                if trackedFolders { SFolderList(key: SettingsKey.trackedFolderList).padding(.top, 10) }
            }
            SSection(title: "Language", trailingSpace: 0) {
                SCard {
                    SMenuRow(title: "Language", help: "Interface language.", key: "general.language", options: ["English"], selected: "English")
                }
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
                            ForEach(DroppyPalette.presets, id: \.self) { hex in
                                Button { store.accentHex = hex } label: {
                                    Circle()
                                        .fill(DroppyPalette.color(hex))
                                        .frame(width: 22, height: 22)
                                        .padding(3)
                                        .overlay { Circle().strokeBorder(store.accentHex == hex ? .white : .clear, lineWidth: 1.5) }
                                }
                                .buttonStyle(.plain)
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

// MARK: - Shelf

struct ShelfPane: View {
    @ObservedObject var store: DroppyStore
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection {
                SCard {
                    SMenuRow(title: "Shelf size", help: "How large the open shelf is.", key: "shelf.size", options: ["Compact", "Regular", "Large"], selected: "Regular", symbols: ["Compact": "rectangle.compress.vertical", "Regular": "tray", "Large": "rectangle.expand.vertical"])
                }
            }
            SSection(title: "Widgets") {
                SCard {
                    SBlockRow(title: "Custom Shelf", help: "Press and hold a widget to rearrange it.") {
                        CloudBanner(width: SettingsMetrics.innerWidth, height: 211, seed: 8) {
                            ZStack(alignment: .bottomTrailing) {
                                VStack(spacing: 0) {
                                    MockPlayer(scale: 1)
                                        .padding(.horizontal, 18)
                                        .padding(.top, 20)
                                        .padding(.bottom, 16)
                                        .frame(width: 330)
                                        .frame(height: 168)
                                        .background(NotchMock(bottomRadius: 32).fill(.black))
                                        .padding(.top, 22)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity)
                                TapBadge()
                            }
                        }
                    }
                    SBlockRow(title: "Widget icons", help: "Show widgets as a grid of icons.") {
                        CloudBanner(width: SettingsMetrics.innerWidth, height: 164, seed: 9) {
                            ZStack(alignment: .bottomTrailing) {
                                VStack(spacing: 0) {
                                    HStack(spacing: 22) {
                                        widget("File Tray", symbol: "folder.fill", colors: [Color(hex: "#6BC5FF"), Color(hex: "#1B7BE8")])
                                        widget("Now Playing", symbol: "waveform", colors: [Color(hex: "#E11D2E"), Color(hex: "#8F0B18")])
                                        widget("Clipboard", symbol: "doc.plaintext.fill", colors: [Color(hex: "#262626"), Color(hex: "#141414")], glyph: Color(hex: "#38BDF8"))
                                        widget("Audio Control", symbol: "slider.vertical.3", colors: [Color(hex: "#FB923C"), Color(hex: "#C2410C")])
                                    }
                                    .frame(width: 356, height: 118)
                                    .background(NotchMock(bottomRadius: 28).fill(.black))
                                    .padding(.top, 22)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity)
                                TapBadge()
                            }
                        }
                    }
                    SBlockRow(title: "Favorites", help: "Pin the widgets you use most.") {
                        HStack {
                            Spacer()
                            CloudBanner(width: 226, height: 80, seed: 10) { FavoritesMock() }
                            Spacer()
                        }
                        .padding(.bottom, 6)
                    }
                }
            }
            SSection(title: "Behavior") {
                SCard {
                    SToggleRow("Auto-collapse", key: SettingsKey.autoCollapse, on: true, help: "Close the shelf when the pointer leaves it.")
                    SSliderRow("Collapse delay", key: SettingsKey.collapseDelay, range: 0.1...2, initial: 0.1, help: "How long to wait before closing.") { value in
                        value.formatted(.number.precision(.fractionLength(2))) + "s"
                    }
                    SRow(title: "Auto-expand", help: "Open the shelf when the pointer rests on the notch.") { SSwitch(isOn: $store.hoverToExpand) }
                    SSpeedRow("Animation speed", key: SettingsKey.shelfAnimationSpeed, help: speedHelp)
                    SToggleRow("Gestures", key: "shelf.gestures", on: true, help: "Swipe between widgets.")
                    SToggleRow("Show navigation", key: "shelf.navigation", on: true, help: "Show the page control under the shelf.")
                }
            }
            SSection(title: "File tray") {
                SCard {
                    SToggleRow("Show file tray", key: "shelf.fileTray", on: true, help: "Keep a place for dropped files.")
                    SToggleRow("Open tray after drop", key: "shelf.openAfterDrop", on: true, help: "Jump to the tray when files land.")
                    SMenuRow(title: "File retention", help: "How long files stay in the tray.", key: "shelf.retention", options: ["1 hour", "1 day", "1 week", "Forever"], selected: "1 day")
                    SToggleRow("Sync with basket", key: SettingsKey.basketSyncShelf, help: "Share files with the Basket.")
                }
            }
            SSection(title: "Keyboard shortcuts", trailingSpace: 0) {
                SCard { SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .shelf } }
            }
        }
    }

    private func widget(_ title: String, symbol: String, colors: [Color], glyph: Color = .white) -> some View {
        VStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                .frame(width: 44, height: 44)
                .overlay { Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(glyph) }
            Text(title).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
        }
        .frame(width: 66)
    }
}

private struct TapBadge: View {
    var body: some View {
        Image(systemName: "hand.tap.fill")
            .font(.system(size: 11))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(.black.opacity(0.6), in: Circle())
            .padding(10)
    }
}

private struct FavoritesMock: View {
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "house.fill").foregroundStyle(.white)
            Image(systemName: "tray.fill").foregroundStyle(.white.opacity(0.55))
            Image(systemName: "square.grid.2x2.fill").foregroundStyle(.white.opacity(0.55))
            Image(systemName: "plus").foregroundStyle(.white.opacity(0.55))
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .frame(height: 32)
        .background(.white.opacity(0.14), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1) }
    }
}

// MARK: - Basket

struct BasketPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            VStack(spacing: 10) {
                SCard {
                    SToggleRow("Instant appear", key: "basket.instant", help: "Show the basket the moment a drag starts.")
                    SSliderRow("Shake sensitivity", key: "basket.shake", range: 0...4, initial: 2, step: 1, help: "How firmly to shake a drag to call the basket.", trackWidth: 287) { value in
                        ["Gentle", "Soft", "Balanced", "Firm", "Strong"][Int(value)]
                    }
                    SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .basket }
                    SToggleRow("Auto-hide", key: "basket.autoHide", help: "Tuck the basket away when it is idle.")
                }
                SCard { SToggleRow("Sync with shelf", key: "basket.syncShelf", help: "Share files with the shelf’s tray.") }
                SCard {
                    SToggleRow("Multi-Basket", key: "basket.multi", on: true, help: "Keep several baskets at once.")
                    SButtonRow(title: "Keyboard shortcuts", help: shortcutsHelp, button: "Set up", chevron: true) { model.shortcutSheet = .multiBasket }
                }
            }
        }
    }
}

// MARK: - Clipboard

struct ClipboardPane: View {
    @ObservedObject private var clipboard = ClipboardService.shared
    @AppStorage(SettingsKey.historyLimit) private var historyLimit = Double(ClipboardService.maximumItems)
    @ObservedObject private var shortcuts = ShortcutCenter.shared
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection {
                SCard {
                    SRow(title: "Clipboard locations", help: "Where else the clipboard can be opened from.") {
                        HStack(spacing: 18) {
                            SCheck("Menu bar", key: "clipboard.locationMenuBar")
                            SCheck("Shelf right-click menu", key: "clipboard.locationShelf")
                        }
                    }
                }
            }
            SSection(title: "Clipboard appearance") {
                SCard {
                    VStack(spacing: 0) {
                        SRowSeparator()
                        CloudBanner(width: SettingsMetrics.innerWidth, height: 188, seed: 12) { ClipCardsMock() }
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 8)
                    }
                    SMenuRow(title: "Clipboard layout", help: "How entries are arranged.", key: "clipboard.layout", options: ["New clipboard", "Classic list"], selected: "New clipboard", symbols: ["New clipboard": "rectangle.stack.fill", "Classic list": "list.bullet"])
                    SRow(title: "Show") {
                        HStack(spacing: 18) {
                            SCheck("Type filters", key: "clipboard.showFilters")
                            SCheck("Titles", key: "clipboard.showTitles", on: true)
                            SCheck("Source app icon", key: "clipboard.showSource", on: true)
                        }
                    }
                    SSpeedRow("Animation speed", key: "clipboard.animationSpeed", help: speedHelp)
                }
            }
            SSection(title: "Behavior") {
                SCard {
                    SRow(title: "Keyboard shortcuts", help: shortcutsHelp, height: 41) {
                        SSetUp(label: shortcuts.summary(for: .clipboard) ?? "Set up") { model.shortcutSheet = .clipboard }
                    }
                    SToggleRow("Tags", key: "clipboard.tags", on: true, help: "Label entries so they are easy to find.")
                    SToggleRow("Copy + favorite", key: "clipboard.copyFavorite", help: "Star an entry when it is copied twice.")
                    SToggleRow("Auto-focus", key: "clipboard.autoFocus", help: "Put the cursor in search when it opens.")
                }
            }
            SSection(title: "History") {
                SCard {
                    SSliderRow("History limit", key: SettingsKey.historyLimit, range: 10...500, initial: Double(ClipboardService.maximumItems), snap: 10, help: "The most entries to keep.", trackWidth: 247, chip: false) { value in
                        "\(clipboard.items.count) of \(Int(value)) items saved"
                    }
                    SToggleRow("No entry limit", key: SettingsKey.noEntryLimit, help: "Keep entries without a cap.")
                    SMenuRow(title: "Keep entries for", help: "Delete entries older than this. Pinned clips stay.", key: "clipboard.keepFor", options: ["1 day", "1 week", "1 month", "∞ Forever"], selected: "∞ Forever")
                    SMenuRow(title: "Pinned entries", help: "Where pinned entries sort.", key: "clipboard.pinnedOrder", options: ["Before favorites", "After favorites"], selected: "Before favorites")
                    SToggleRow("Reject duplicates", key: SettingsKey.rejectDuplicates, help: "Ignore a copy that is already saved.")
                    SToggleRow("Sync clipboard history", key: ClipboardSync.enabledKey, help: "Share text clips with your other Macs through iCloud Drive. Files, images and passwords stay here.")
                    SButtonRow(title: "Import from another app", help: "A JSON export, or text with clips split by blank lines.", button: "Import history…") { importHistory() }
                }
                .padding(.bottom, 15)
                SLooseButton(title: "Clear all except pinned") {
                    clipboard.clearAll()
                    model.show("Cleared everything except pinned clips")
                }
            }
            SSection(title: "Privacy") {
                SCard {
                    SToggleRow("Skip passwords", key: "clipboard.skipPasswords", on: true, help: "Never save items a password manager marks as private.")
                    SToggleRow("Clear history on quit", key: SettingsKey.clearOnQuit, help: "Empty the clipboard history when Droppy quits. Pinned clips stay.")
                }
            }
            SSection(title: "Excluded apps", subtitle: "Copies made in these apps stay out of the history.", trailingSpace: 0) {
                SAppList(key: SettingsKey.excludedApps)
            }
        }
    }

    /// Reads another app's export with an open panel; nothing is written back.
    private func importHistory() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText, .text]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a clipboard history export"
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url) else { return }
        let texts = ClipboardService.parseImport(data)
        guard !texts.isEmpty else {
            model.show("No clips found in \(url.lastPathComponent)")
            return
        }
        let added = clipboard.importTexts(texts)
        model.show(added == 0 ? "Everything there is already saved" : "Imported \(added) clip\(added == 1 ? "" : "s")")
    }
}

private struct ClipCardsMock: View {
    var body: some View {
        HStack(spacing: 7) {
            card(selected: true, kind: "Screenshot", symbol: "circle.fill", tint: Color(hex: "#60A5FA")) {
                Image(systemName: "photo").font(.system(size: 26)).foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            card(kind: "Text", symbol: "minus", tint: Color(hex: "#FBBF24")) {
                sample("Meeting moved to three, notes are in the shared folder.")
            }
            card(kind: "Work", symbol: "circle.fill", tint: Color(hex: "#60A5FA")) {
                sample("Back up the project before Friday and tag the release.")
            }
        }
        .padding(7)
        .background(.black, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 50)
        .padding(.bottom, -14)
    }

    private func sample(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(10)
    }

    private func card<Content: View>(selected: Bool = false, kind: String, symbol: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .bottom) {
            content()
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 6)).foregroundStyle(tint)
                Text(kind).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
            }
            .padding(.horizontal, 8)
            .frame(height: 18)
            .background(.white.opacity(selected ? 0.12 : 0), in: Capsule())
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity)
        .background(Color(hex: "#1A1A1A"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? .white.opacity(0.9) : .white.opacity(0.12), lineWidth: selected ? 2 : 1)
        }
    }
}

// MARK: - Lock screen

struct LockScreenPane: View {
    var body: some View {
        SPinnedPage(caption: "Now Playing") {
            Color(hex: "#1414E8")
                .frame(width: SettingsMetrics.contentWidth, height: 190)
                .overlay {
                    MockPlayer(scale: 0.8)
                        .padding(14)
                        .frame(width: 287, height: 136)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } content: {
            VStack(spacing: 10) {
                SCard {
                    SToggleRow("High Alert", key: "lock.highAlert", on: true)
                    SToggleRow("Fullscreen animated artwork", key: "lock.artwork", on: true)
                }
                SCard { SLinkRow(title: "Now Playing", subtitle: "The media card on the lock screen and its position.") }
            }
            .padding(.bottom, 29)
            SSection(title: "Edge sliders") {
                SCard {
                    SToggleRow("Volume slider", key: "lock.volume", on: true, help: "Slide along the edge to change volume.", symbol: "speaker.wave.2.fill")
                    SToggleRow("Brightness slider", key: "lock.brightness", on: true, help: "Slide along the edge to change brightness.", symbol: "sun.max.fill")
                }
            }
            SSection(title: "Behavior") {
                SCard {
                    SToggleRow("Keep visible during screensaver", key: "lock.screensaver", help: "Stay on screen while the screensaver runs.")
                    SSliderRow("Keep screen awake", key: "lock.awake", range: 0...60, initial: 0, snap: 5) { value in
                        value == 0 ? "Off" : "\(Int(value))m"
                    }
                }
            }
            SSection(title: "Widget backgrounds") {
                SCard {
                    SToggleRow("Darker timer background", key: "lock.darkTimer", symbol: "circle.lefthalf.filled")
                    SToggleRow("Darker high alert background", key: "lock.darkAlert", symbol: "circle.lefthalf.filled")
                }
            }
            SSection(title: "Small widgets", trailingSpace: 0) {
                SCard { SToggleRow("Status widgets row", key: "lock.statusRow", help: "Battery and connection icons in one row.", symbol: "square.grid.2x2.fill") }
            }
        }
    }
}

// MARK: - Shortcuts

struct ShortcutsPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SHero(route: .shortcuts, subtitle: "All of Droppy’s key combinations, together.")
            SSection(title: "Hyper key", trailingSpace: 0) {
                VStack(spacing: 10) {
                    SCard { SToggleRow("Hyper key", key: "shortcuts.hyper", help: "Treat Caps Lock as ⌃⌥⇧⌘.") }
                    SCard { SLinkRow(title: "Shelf", subtitle: "Open the shelf at a chosen widget.", iconRoute: .shelf) { model.shortcutSheet = .shelf } }
                    SCard { SLinkRow(title: "Basket", subtitle: "Call the basket mid-drag and move between baskets.", iconRoute: .basket) { model.shortcutSheet = .basket } }
                    SCard { SLinkRow(title: "Clipboard", subtitle: "Open your history and act on what’s selected.", iconRoute: .clipboard) { model.shortcutSheet = .clipboard } }
                    SCard { SLinkRow(title: "Live Activities", subtitle: "Change the keyboard backlight from anywhere.", iconRoute: .liveActivities) }
                }
            }
        }
    }
}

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

private struct DropletLiveRow: View {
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
        _isOn = AppStorage(wrappedValue: false, "settings.live.droplet.\(title)")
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

private struct LiveMock: View {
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

// MARK: - About

struct AboutPane: View {
    let version: String
    let appIcon: NSImage?
    let onReplayIntro: () -> Void
    @EnvironmentObject private var model: SettingsModel
    @State private var confirmReset = false

    var body: some View {
        SPage {
            SSection {
                SCard {
                    VStack(spacing: 0) {
                        SRowSeparator()
                        HStack(spacing: 10) {
                            if let appIcon {
                                Image(nsImage: appIcon).resizable().frame(width: 32, height: 32)
                            } else {
                                SettingsTile(route: .store, size: 32)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(AppIdentity.displayName).font(.system(size: 13, weight: .semibold))
                                Text("Version \(version)").font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 50)
                    }
                    SMenuRow(title: "Update channel", help: "Which builds to follow.", key: "about.channel", options: ["Stable", "Beta"], selected: "Stable", symbols: ["Stable": "checkmark.seal", "Beta": "testtube.2"])
                    SToggleRow("Update droplets automatically", key: "about.updateDroplets", on: true, help: "Keep installed droplets current.")
                }
            }
            SSection(title: "Privacy") {
                SCard {
                    value("Tracking", "Off", help: "Droppy doesn’t track you.")
                    value("On-device data", "Stays on your Mac", help: "Your data isn’t uploaded.")
                    value("Online features", "Opt-in", help: "Nothing online runs unless you turn it on.")
                    SToggleRow("Anonymous install counter", key: "about.installCounter", on: true, help: "Count installs without identifying you.")
                }
            }
            SSection(title: "Troubleshooting", trailingSpace: 10) {
                SCard {
                    SRow(title: "Transfer settings", help: "Move these settings to another Mac.", height: 40) {
                        HStack(spacing: 8) {
                            SSetUp(label: "Export…", chevron: false, action: exportSettings)
                            SSetUp(label: "Import…", chevron: false, action: importSettings)
                        }
                    }
                    SButtonRow(title: "Reset panel size", help: "Return the island to its default size.", button: "Reset") {
                        UserDefaults.standard.removeObject(forKey: "settings.shelf.size")
                        model.show("Panel size reset")
                    }
                    SButtonRow(title: "Hard reset", help: "Put every setting in this window back to its default.", button: "Reset…") { confirmReset = true }
                }
            }
            SCard {
                SButtonRow(title: "Changelog", help: "See what changed.", button: "Open")
                SButtonRow(title: "Introduction", help: "Play the opening of the island again.", button: "Replay", action: onReplayIntro)
            }
            .padding(.bottom, 12)
            Text("A personal build of Droppy.")
                .font(.system(size: 11))
                .foregroundStyle(SettingsMetrics.secondary)
                .padding(.leading, 10)
        }
        .confirmationDialog("Reset every setting in this window?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                SettingsTransfer.reset()
                model.show("Settings reset")
            }
        } message: {
            Text("Your notes, homework and clipboard history are not affected.")
        }
    }

    private func value(_ title: String, _ detail: String, help: String) -> some View {
        SRow(title: title, help: help) {
            Text(detail).font(.system(size: 13)).foregroundStyle(SettingsMetrics.secondary)
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Droppy Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.export(to: url)
            model.show("Settings exported")
        } catch {
            model.show("Couldn’t export settings")
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.importSettings(from: url)
            model.show("Settings imported")
        } catch {
            model.show("That file isn’t a Droppy settings export")
        }
    }
}

/// Moves the `settings.*` preferences in and out of a JSON file.
enum SettingsTransfer {
    enum Failure: Error { case notSettings }

    static func currentValues(in defaults: UserDefaults = .standard) -> [String: Any] {
        defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("settings.") }
    }

    static func export(to url: URL, defaults: UserDefaults = .standard) throws {
        let data = try JSONSerialization.data(withJSONObject: currentValues(in: defaults), options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    static func importSettings(from url: URL, defaults: UserDefaults = .standard) throws {
        let data = try Data(contentsOf: url)
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.notSettings }
        let settings = values.filter { $0.key.hasPrefix("settings.") }
        guard !settings.isEmpty else { throw Failure.notSettings }
        for (key, value) in settings { defaults.set(value, forKey: key) }
    }

    static func reset(in defaults: UserDefaults = .standard) {
        for key in currentValues(in: defaults).keys { defaults.removeObject(forKey: key) }
    }
}

// MARK: - Droplet settings

struct AudioControlPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SHero(route: .audioControl, subtitle: "Per-app volume sliders", help: "Set a separate volume for each app.")
            SSection(title: "Behavior") {
                SCard {
                    SToggleRow("Remember volumes", key: "audio.remember", on: true, help: "Restore each app’s level.")
                    SToggleRow("Show paused apps", key: "audio.paused", on: true, help: "List apps that aren’t playing right now.")
                    SToggleRow("Include system sounds", key: "audio.system", on: true, help: "Add a slider for alerts.")
                }
            }
            SSection(title: "Volume") {
                SCard {
                    SMenuRow(title: "Volume curve", help: "How slider movement maps to loudness.", key: "audio.curve", options: ["Natural", "Linear"], selected: "Natural", symbols: ["Natural": "waveform.path", "Linear": "line.diagonal"])
                }
                .padding(.bottom, 13)
                SLooseButton(title: "Reset all volumes")
            }
        }
    }
}

struct ConverterPane: View {
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.convertFormat) private var format = FileConverter.ImageFormat.png.rawValue
    @State private var isTargeted = false

    var body: some View {
        SPage {
            SHero(route: .converter, subtitle: "Convert files on your Mac")
            SSection(title: "Format") {
                SCard {
                    SMenuRow(title: "Images become", help: "Video becomes MP4 and audio becomes M4A.", key: SettingsKey.convertFormat, options: FileConverter.ImageFormat.allCases.map(\.rawValue), selected: FileConverter.ImageFormat.png.rawValue)
                    if format == FileConverter.ImageFormat.jpeg.rawValue || format == FileConverter.ImageFormat.heic.rawValue {
                        SSliderRow("Quality", key: SettingsKey.convertQuality, range: 0.1...1, initial: 0.85, snap: 0.05, help: "Lower makes smaller files.") { value in
                            "\(Int((value * 100).rounded()))%"
                        }
                    }
                }
            }
            SSection(title: "Convert", trailingSpace: 0) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(isTargeted ? 0.6 : 0.22), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                    .frame(height: 120)
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.left.arrow.right").font(.system(size: 20))
                            Text("Drop files here").font(.system(size: 13, weight: .semibold))
                            Text("The originals are left alone.").font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
                        }
                    }
                    .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                        providers.loadFileURLs(convert)
                    }
                    .padding(.bottom, 12)
                SLooseButton(title: "Choose files…", action: choose)
            }
        }
    }

    private func convert(_ urls: [URL]) {
        Task {
            let settings = FileConverter.Settings.current
            var finished = 0
            for url in urls where (try? await FileConverter.convert(url, settings: settings)) != nil { finished += 1 }
            model.show(finished == urls.count ? "Converted \(finished) file\(finished == 1 ? "" : "s")" : "Converted \(finished) of \(urls.count)")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.prompt = "Convert"
        panel.begin { response in
            if response == .OK { convert(panel.urls) }
        }
    }
}
