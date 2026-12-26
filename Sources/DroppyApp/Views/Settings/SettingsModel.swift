import SwiftUI

/// Every destination in the Settings window. `appearance` and `permissions`
/// are sub-pages of General; the sidebar keeps General highlighted for them.
enum SettingsRoute: String, CaseIterable, Identifiable, Hashable {
    case general, account, usage, store, shelf, basket, clipboard, lockScreen, shortcuts, liveActivities, about
    case audioControl, converter, dropletsParity, integrations
    case appearance, permissions

    var id: String { rawValue }

    /// The catalog key is the English title; the sidebar, navigation bar and
    /// page headers must draw the resolved value, not the raw key.
    var localizedTitle: String { L10n.s(title) }

    var title: String {
        switch self {
        case .account: "Local Account"
        case .usage: "Usage"
        case .general: "General"
        case .store: "Droplet Store"
        case .shelf: "Shelf"
        case .basket: "Basket"
        case .clipboard: "Clipboard"
        case .lockScreen: "Lock screen"
        case .shortcuts: "Shortcuts"
        case .liveActivities: "Live Activities"
        case .about: "About"
        case .audioControl: "Audio Control"
        case .converter: "Converter"
        case .dropletsParity: "Droplets"
        case .integrations: "Integrations"
        case .appearance: "Appearance"
        case .permissions: "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle.fill"
        case .usage: "chart.bar.xaxis"
        case .general: "gearshape.fill"
        case .store: "drop.fill"
        case .shelf: "tray.fill"
        case .basket: "basket.fill"
        case .clipboard: "clipboard.fill"
        case .lockScreen: "lock.fill"
        case .shortcuts: "command"
        case .liveActivities: "timer"
        case .about: "info"
        case .audioControl: "slider.vertical.3"
        case .converter: "arrow.left.arrow.right"
        case .dropletsParity: "circle.grid.3x3.fill"
        case .integrations: "link.circle.fill"
        case .appearance: "paintbrush.pointed.fill"
        case .permissions: "checkmark.shield.fill"
        }
    }

    var tint: [Color] {
        switch self {
        case .account: [DroppyUI.success, Color(hex: "#0F766E")]
        case .usage: [Color(hex: "#38BDF8"), Color(hex: "#2563EB")]
        case .general: [Color(hex: "#8E8E93"), Color(hex: "#5E5E63")]
        case .store: [Color(hex: "#5B5BF0"), Color(hex: "#7C3AED")]
        case .shelf: [Color(hex: "#6366F1"), Color(hex: "#4338CA")]
        case .basket: [Color(hex: "#FFB020"), Color(hex: "#F97316")]
        case .clipboard: [Color(hex: "#5EEAD4"), Color(hex: "#22A6C7")]
        case .lockScreen: [Color(hex: "#8E8E93"), Color(hex: "#55555A")]
        case .shortcuts: [DroppyUI.info, Color(hex: "#3F5FE0")]
        case .liveActivities: [Color(hex: "#C026D3"), Color(hex: "#7C3AED")]
        case .about: [Color(hex: "#4ADE80"), Color(hex: "#16A34A")]
        case .audioControl: [Color(hex: "#FB923C"), Color(hex: "#C2410C")]
        case .dropletsParity: [Color(hex: "#38BDF8"), Color(hex: "#0369A1")]
        case .integrations: [Color(hex: "#A78BFA"), Color(hex: "#6D28D9")]
        case .converter: [DroppyUI.success, Color(hex: "#0F766E")]
        case .appearance: [Color(hex: "#F472B6"), Color(hex: "#DB2777")]
        case .permissions: [Color(hex: "#4ADE80"), Color(hex: "#16A34A")]
        }
    }

    /// The sidebar row that stays lit for this page.
    var sidebarRow: SettingsRoute {
        switch self {
        case .appearance, .permissions: .general
        default: self
        }
    }

    /// Words the sidebar search matches against. The raw English list is the
    /// catalog key; `localizedKeywords` is what the search compares, so a
    /// pt-PT word like "háptico" finds its pane, not only its title.
    var localizedKeywords: String { L10n.s(keywords) }

    /// Words the sidebar search matches against.
    var keywords: String {
        switch self {
        case .account: "profile local account name delete sync icloud"
        case .usage: "usage limits quota cliproxy tokens claude codex t3 sessions laps leverage commits stats clips notes recipes"
        case .general: "power stay awake duration sleep launch login visibility menu bar dock icon appearance permissions notch right-click reveal haptic mission control screenshots watch folder hide apps file handling auto-remove protect originals quick actions automation text images smart export tracked folders"
        case .store: "droplets install community plugins local handbook repository"
        case .dropletsParity: "droplets timer weather calculator window snap voice transcribe ring emoji translate camera breather batteries teleprompter text capture obsidian cleaner"
        case .integrations: "integrations finder services url scheme shortcuts alfred mcp server loopback claude codex cursor approval"
        case .shelf: "size widgets custom favorites behavior auto-collapse collapse delay auto-expand animation speed gestures navigation retention sync basket keyboard shortcuts"
        case .basket: "instant appear shake sensitivity auto-hide sync shelf multi-basket keyboard shortcuts"
        case .clipboard: "locations appearance layout type filters titles source animation tags favorite auto-focus history limit entries pinned duplicates import privacy passwords excluded"
        case .lockScreen: "high alert artwork now playing edge sliders volume brightness screensaver awake widget backgrounds timer status"
        case .shortcuts: "shelf basket clipboard keyboard shortcuts"
        case .liveActivities: "volume brightness battery caps lock recording airpods headphones internet vpn wi-fi drives agents external displays physical notch fullscreen media meetings call controls"
        case .about: "version update channel privacy tracking data troubleshooting export import reset changelog introduction"
        case .audioControl: "volumes paused apps system sounds curve reset"
        case .converter: "files convert recipes resize batch"
        case .appearance: "accent colour color surface finish menu icon theme"
        case .permissions: "calendar automation accessibility access"
        }
    }

    static let sidebarGroups: [[SettingsRoute]] = [
        [.general, .shelf, .basket, .clipboard, .lockScreen],
        [.usage, .shortcuts, .liveActivities],
        [.store],
        [.about],
    ]
    static let dropletRows: [SettingsRoute] = [.audioControl, .converter, .dropletsParity, .integrations]
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published private(set) var route: SettingsRoute = .general
    @Published var search = ""
    @Published var storeQuery = ""
    @Published var storeSort: DropletSort = .popular
    /// The store's All / By Droppy / Community filter lives here with the
    /// query and sort, so leaving the pane and coming back keeps the view.
    @Published var storeFilter: DropletStorePane.Filter = .all
    @Published var toast: String?
    @Published var shortcutSheet: ShortcutGroup?

    private static let maximumHistoryDepth = 64

    private var backStack: [SettingsRoute] = []
    private var forwardStack: [SettingsRoute] = []
    private var toastTask: Task<Void, Never>?

    isolated deinit {
        toastTask?.cancel()
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var backHistoryCount: Int { backStack.count }

    func go(_ destination: SettingsRoute) {
        guard destination != route else { return }
        backStack.append(route)
        if backStack.count > Self.maximumHistoryDepth {
            backStack.removeFirst(backStack.count - Self.maximumHistoryDepth)
        }
        forwardStack.removeAll()
        route = destination
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(route)
        route = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(route)
        route = next
    }

    /// Opens one of the island's pages, closing nothing here.
    func openIsland(_ tab: NotchHUDView.Tab) {
        NotificationCenter.default.post(name: .droppyOpenPage, object: nil, userInfo: ["tab": tab.rawValue])
    }

    func show(_ message: String) {
        toastTask?.cancel()
        withAnimation(IslandMotion.systemReduceMotion ? nil : .easeOut(duration: 0.18)) { toast = message }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(IslandMotion.systemReduceMotion ? nil : .easeIn(duration: 0.2)) { self?.toast = nil }
        }
    }

    /// Clears per-opening transient UI when the reusable Settings window closes,
    /// leaving navigation route, search and store filters intact.
    func dismissTransientUI() {
        toastTask?.cancel()
        toastTask = nil
        toast = nil
        shortcutSheet = nil
    }

    func matches(_ row: SettingsRoute) -> Bool {
        let query = Self.folded(search.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return true }
        let indexedRow = SettingsSearchIndex.entries.contains { entry in
            guard entry.route == row || entry.route.sidebarRow == row else { return false }
            return Self.folded(entry.label).contains(query)
                || entry.terms.contains { Self.folded($0).contains(query) }
        }
        return indexedRow
            || Self.folded(row.title).contains(query)
            || Self.folded(row.localizedTitle).contains(query)
            || Self.folded(row.keywords).contains(query)
            || Self.folded(row.localizedKeywords).contains(query)
    }

    /// Search folds case and diacritics on both sides, so "haptico" still
    /// finds "háptico" in either language.
    private static func folded(_ string: String) -> String {
        string.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }
}

/// Preference keys the rest of the app reads. Every row in the window stores
/// under `settings.*`, and a row whose key nothing reads is removed rather than
/// left as a switch that does nothing.
enum SettingsKey {
    static let menuBarIcon = "settings.general.menuBarIcon"
    static let dockIcon = "settings.general.dockIcon"
    static let rightClickNotch = "settings.general.rightClickNotch"
    static let hapticFeedback = "settings.general.haptics"
    static let hideInMissionControl = "settings.general.hideInMissionControl"
    static let hideFromScreenshots = "settings.general.hideFromScreenshots"
    static let autoCollapse = "settings.shelf.autoCollapse"
    static let collapseDelay = "settings.shelf.collapseDelay"
    static let shelfAnimationSpeed = "settings.shelf.animationSpeed"
    static let historyLimit = "settings.clipboard.historyLimit"
    static let noEntryLimit = "settings.clipboard.noEntryLimit"
    static let clearOnQuit = "settings.clipboard.clearOnQuit"
    static let rejectDuplicates = "settings.clipboard.rejectDuplicates"
    static let keepEntriesFor = "settings.clipboard.keepFor"
    /// Registry alias: the size cap's single source is
    /// `ClipboardService.sizeCapKey`.
    static let sizeCapMB = ClipboardService.sizeCapKey
    static let rightClickReveal = "settings.general.rightClickReveal"
    static let holdToReveal = "settings.general.holdReveal"
    static let hideInApps = "settings.general.hideInApps"
    static let autoRemove = "settings.general.autoRemove"
    static let protectOriginals = "settings.general.protectOriginals"
    static let excludedApps = "settings.clipboard.excludedApps"
    static let batteryStatus = "settings.live.battery"
    static let basketEnabled = "settings.basket.enabled"
    static let basketInstant = "settings.basket.instant"
    static let basketShake = "settings.basket.shake"
    static let basketAutoHide = "settings.basket.autoHide"
    static let basketMulti = "settings.basket.multi"
    static let shelfEnabled = "settings.shelf.enabled"
    static let openingTab = "settings.island.openingTab"
    static let convertFormat = "settings.converter.format"
    static let convertQuality = "settings.converter.quality"
    static let smartExport = "settings.general.smartExport"
    static let smartExportFolder = "settings.general.smartExportFolder"
    static let trackedFolderList = "settings.general.trackedFolderList"
    static let watchScreenshots = ScreenshotMonitorSettings.watchFolderKey
    static let clipboardMenuBar = "settings.clipboard.locationMenuBar"
    static let clipboardShelfMenu = "settings.clipboard.locationShelf"
    /// In-app language override: "en", "pt-PT", or unset for system.
    static let language = "settings.language"
    /// Command Center's translucent pinned chrome; true when unset.
    static let commandCenterGlass = "settings.commandCenter.glass"
    static let shortcutsFilter = "settings.shortcuts.filter"
    static let agentsMenuBarItem = "settings.agents.menuBarItem"
    static let quickActions = "settings.general.quickActions"
    static let trackedFolders = "settings.general.trackedFolders"
    static let liveAgents = "settings.live.agents"
    static let clipboardLayout = "settings.clipboard.layout"
    static let clipboardShowFilters = "settings.clipboard.showFilters"
    static let clipboardShowTitles = "settings.clipboard.showTitles"
    static let clipboardShowSource = "settings.clipboard.showSource"
    static let clipboardTags = "settings.clipboard.tags"
    static let clipboardAutoFocus = "settings.clipboard.autoFocus"
    static let shelfNavigation = "settings.shelf.navigation"
    static let shelfSize = "settings.shelf.size"
    static let clipboardSkipPasswords = "settings.clipboard.skipPasswords"
    static let clipboardCopyFavorite = "settings.clipboard.copyFavorite"
    static let clipboardPinnedOrder = "settings.clipboard.pinnedOrder"
    static let clipboardAnimationSpeed = "settings.clipboard.animationSpeed"
    static let liveHudDisplay = "settings.live.hudDisplay"
    static let liveFullscreen = "settings.live.fullscreen"
    static let liveDriveDuration = "settings.live.driveDuration"
    static let liveExternal = "settings.live.external"
    static let liveCapsLock = "settings.live.capsLock"
    static let agentsTaskInMenuBar = "settings.agents.taskInMenuBar"
    static let agentsCheckpoints = "settings.agents.checkpoints"
    static let autoOCR = "settings.general.autoOCR"

    /// The `settings.*` key a row stores under. Rows take either the full key or
    /// the short name, so a key is never prefixed twice.
    static func storageKey(_ key: String) -> String {
        key.hasPrefix("settings.") ? key : "settings.\(key)"
    }

    static func bool(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.droppy.object(forKey: key) as? Bool ?? fallback
    }

    static func double(_ key: String, default fallback: Double) -> Double {
        UserDefaults.droppy.object(forKey: key) as? Double ?? fallback
    }

    /// App lists are one bundle identifier per line, so `@AppStorage` can hold them.
    static func bundleIDs(_ key: String, defaults: UserDefaults = .droppy) -> [String] {
        (defaults.string(forKey: key) ?? "").split(separator: "\n").map(String.init)
    }

    /// Spring response for the island, from the Shelf pane's four speeds.
    static var islandSpringResponse: Double { springResponse(forKey: shelfAnimationSpeed) }

    static func springResponse(forKey key: String) -> Double {
        switch (UserDefaults.droppy.object(forKey: key) as? Int) ?? 1 {
        case 0: 0.55
        case 2: 0.26
        case 3: 0.18
        default: 0.35
        }
    }
}
