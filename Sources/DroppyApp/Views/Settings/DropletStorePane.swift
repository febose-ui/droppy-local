import SwiftUI

enum DropletSort: String, CaseIterable, Identifiable {
    case popular = "Most installed"
    case name = "Name"
    var id: String { rawValue }
}

struct DropletItem: Identifiable {
    enum Author: Equatable { case droppy, community(String) }
    enum Kind {
        case widget, utility, media, capture, ai, files
        var symbol: String {
            switch self {
            case .widget: "list.bullet.below.rectangle"
            case .utility: "gearshape.2.fill"
            case .media: "play.circle.fill"
            case .capture: "viewfinder"
            case .ai: "sparkle"
            case .files: "doc.on.doc.fill"
            }
        }
    }

    let name: String
    let blurb: String
    let symbol: String
    let colors: [Color]
    let author: Author
    let kind: Kind
    let installs: Int
    var isNew = false
    var isInstalled = false

    var id: String { name }

    /// What a droplet is in this build: a page or pane it already has, an
    /// optional feature switched on here, or nothing (listed, not installable).
    enum Availability: Equatable {
        case page(NotchHUDView.Tab)
        case pane(SettingsRoute)
        case toggle(key: String, note: String)
        case comingLater(reason: String)
        case detail(DropletDetail)
        case unavailable
    }

    var availability: Availability {
        switch name {
        case "Calendar": return .page(.today)
        case "Agents": return .page(.agents)
        case "Apple Music Integration", "Spotify Integration": return .page(.shelf)
        case "Notes": return .page(.notes)
        case "Converter", "OCR": return .pane(.converter)
        case "Lyrics": return .toggle(key: LyricsService.enabledKey, note: L10n.s("Lines come from lrclib.net, which is sent the song and artist"))
        case "Kaset YouTube Music": return .comingLater(reason: L10n.s(MediaSourceSupport.youTubeMusicNote))
        default:
            if let capability = DropletRegistry.capability(for: name) {
                guard capability.isAvailableOnThisMac else { return .comingLater(reason: capability.summary) }
                // A droplet needing no consent can be switched right here;
                // one that asks a permission keeps the pane's explain-then-ask flow.
                return capability.permissionRequirement == nil
                    ? .toggle(key: capability.settingsKey, note: capability.summary)
                    : .pane(.dropletsParity)
            }
            if let contribution = DropletsParityB.registryContribution.first(where: { $0.storeName == name }) {
                guard contribution.isAvailableOnThisMac else { return .comingLater(reason: contribution.summary) }
                if contribution.permissionRequirement == nil, let key = contribution.settingsKey {
                    return .toggle(key: key, note: contribution.summary)
                }
                return .pane(.dropletsParity)
            }
            if let detail = DropletDetail.forStoreName(name) { return .detail(detail) }
            return .unavailable
        }
    }
}

/// Writes a store-row toggle: the droplet's enable key first, then its own
/// service so the switch takes effect without a restart. `notify` is
/// injectable so a test never touches the live registries.
enum DropletStoreInstall {
    @MainActor
    static func set(_ on: Bool, for key: String, in defaults: UserDefaults = .droppy,
                    notify: @MainActor (String) -> Void = liveNotify) {
        defaults.set(on, forKey: key)
        notify(key)
    }

    @MainActor
    static func liveNotify(key: String) {
        if key == LyricsService.enabledKey {
            LyricsService.shared.settingsChanged()
        } else {
            DropletRegistry.shared.settingsChanged(key)
            DropletsParityB.settingsChanged()
        }
    }
}

/// Live view of a `.toggle` droplet's settings key. Seeded once, then
/// re-read on every defaults change, so the row's Install/Remove label
/// follows out-of-band writes — a Settings › Droplets switch, an imported
/// file or a hard reset — instead of the value it was created with.
/// `nil`-key rows (pages, panes, "Coming later") keep no observer.
@MainActor
final class DropletToggleState: ObservableObject {
    @Published private(set) var on: Bool
    let key: String
    private let defaults: UserDefaults
    private var observer: NSObjectProtocol?

    init(key: String?, defaults: UserDefaults = .droppy) {
        self.key = key ?? ""
        self.defaults = defaults
        on = key.map { defaults.bool(forKey: $0) } ?? false
        guard key != nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Re-reads the key; only a real change republishes.
    func reload() {
        let read = defaults.bool(forKey: key)
        if read != on { on = read }
    }

    /// The row's own write: defaults first, then the droplet's service.
    func set(_ newValue: Bool, notify: @escaping @MainActor (String) -> Void = DropletStoreInstall.liveNotify) {
        on = newValue
        DropletStoreInstall.set(newValue, for: key, in: defaults, notify: notify)
    }
}

/// Names and install counts as listed in the recording; one-liners are this
/// app's own. Nothing here downloads anything.
enum DropletCatalog {
    private static func c(_ a: String, _ b: String) -> [Color] { [Color(hex: a), Color(hex: b)] }
    private static let dark = c("#2B2B2E", "#111113")

    static let all: [DropletItem] = [
        .init(name: "OpenRouter Usage", blurb: "How much API credit you have left", symbol: "gauge.with.needle.fill", colors: dark, author: .community("M"), kind: .ai, installs: 38, isNew: true),
        .init(name: "AI Stats", blurb: "Your AI usage on a printed receipt", symbol: "doc.text.fill", colors: dark, author: .community("B"), kind: .widget, installs: 92, isNew: true),
        .init(name: "Plane Tasks", blurb: "Open Plane issues beside your files", symbol: "paperplane.fill", colors: c("#4FA8E8", "#1D6FB8"), author: .community("M"), kind: .widget, installs: 35, isNew: true),
        .init(name: "Calendar", blurb: "Events and reminders, typed in plain English", symbol: "calendar", colors: c("#FFFFFF", "#D9D9DE"), author: .community("V"), kind: .widget, installs: 4700),
        .init(name: "Notifications", blurb: "Alerts that land in the notch", symbol: "bell.fill", colors: c("#F43F4E", "#A5121F"), author: .community("V"), kind: .utility, installs: 3900),
        .init(name: "Agents", blurb: "Watch your coding agents work", symbol: "cpu.fill", colors: c("#3B3F9E", "#1C1E5C"), author: .droppy, kind: .ai, installs: 3400),
        .init(name: "Apple Music Integration", blurb: "Playback controls for Music", symbol: "music.note", colors: c("#FB5C74", "#E11D48"), author: .droppy, kind: .media, installs: 3300),
        .init(name: "Weather", blurb: "The forecast at a glance", symbol: "cloud.sun.fill", colors: c("#4FA8E8", "#2563EB"), author: .droppy, kind: .widget, installs: 2700),
        .init(name: "Spotify Integration", blurb: "Control Spotify from the notch", symbol: "waveform", colors: c("#1ED760", "#128A3E"), author: .droppy, kind: .media, installs: 2600),
        .init(name: "Camera", blurb: "A mirror in the notch", symbol: "video.fill", colors: c("#5BE584", "#16A34A"), author: .droppy, kind: .capture, installs: 2000),
        .init(name: "Meetings", blurb: "Mute and share without leaving your work", symbol: "phone.fill", colors: c("#5BE584", "#16A34A"), author: .community("A"), kind: .widget, installs: 2000),
        .init(name: "Mac Duo", blurb: "Lid-open sounds and animation", symbol: "book.fill", colors: dark, author: .droppy, kind: .utility, installs: 1900),
        .init(name: "Thunderstorm", blurb: "A launcher to replace Spotlight", symbol: "cloud.bolt.fill", colors: dark, author: .droppy, kind: .widget, installs: 1700),
        .init(name: "Audio Control", blurb: "A volume slider for every app", symbol: "slider.vertical.3", colors: c("#FB923C", "#C2410C"), author: .droppy, kind: .media, installs: 1700, isInstalled: true),
        .init(name: "Lyrics", blurb: "Words in time with the song", symbol: "quote.bubble.fill", colors: dark, author: .droppy, kind: .media, installs: 1700),
        .init(name: "Element Capture", blurb: "Grab and annotate any part of the screen", symbol: "viewfinder", colors: dark, author: .droppy, kind: .capture, installs: 1700),
        .init(name: "Notes", blurb: "Jot things down right at the notch", symbol: "note.text", colors: c("#FFF3B0", "#F5F5F7"), author: .droppy, kind: .widget, installs: 1600),
        .init(name: "Thaw", blurb: "Tidy away menu bar icons", symbol: "cube.fill", colors: c("#FBBF24", "#EA8A0B"), author: .community("T"), kind: .utility, installs: 1600),
        .init(name: "High Alert", blurb: "Stop your Mac from sleeping", symbol: "cup.and.saucer.fill", colors: dark, author: .community("V"), kind: .utility, installs: 1400),
        .init(name: "Termi-Notch", blurb: "A tabbed shell at the top of the screen", symbol: "terminal.fill", colors: dark, author: .droppy, kind: .widget, installs: 1300),
        .init(name: "DropClip", blurb: "Highlight text and do something with it", symbol: "text.cursor", colors: c("#FFFFFF", "#E5E5EA"), author: .community("D"), kind: .widget, installs: 1100),
        .init(name: "Mechey", blurb: "Typewriter sounds for your keyboard", symbol: "keyboard.fill", colors: dark, author: .droppy, kind: .utility, installs: 1100),
        .init(name: "LocalSend", blurb: "Send files nearby, with no account", symbol: "dot.radiowaves.left.and.right", colors: dark, author: .droppy, kind: .files, installs: 990),
        .init(name: "OCR", blurb: "Turn images and PDFs into text", symbol: "text.viewfinder", colors: c("#FACC15", "#EAB308"), author: .droppy, kind: .capture, installs: 982),
        .init(name: "Obsidian", blurb: "Your notes vault, one click away", symbol: "diamond.fill", colors: dark, author: .droppy, kind: .widget, installs: 937),
        .init(name: "LiquidMouse", blurb: "Smoother scrolling for external mice", symbol: "computermouse.fill", colors: dark, author: .droppy, kind: .utility, installs: 929),
        .init(name: "Window Snap", blurb: "Arrange windows from the keyboard", symbol: "rectangle.split.2x2.fill", colors: dark, author: .droppy, kind: .utility, installs: 921),
        .init(name: "AI Background Removal", blurb: "Lift subjects off their background", symbol: "person.crop.rectangle.fill", colors: dark, author: .droppy, kind: .ai, installs: 856),
        .init(name: "DockDoor", blurb: "Window previews from the Dock", symbol: "dock.rectangle", colors: c("#BFE3F5", "#F5D9A8"), author: .community("E"), kind: .utility, installs: 835),
        .init(name: "Video Target Size", blurb: "Shrink a video to a file size", symbol: "video.fill", colors: c("#4FA8E8", "#2563EB"), author: .droppy, kind: .files, installs: 822),
        .init(name: "Teleprompter", blurb: "Scrolling script beside your webcam", symbol: "text.alignleft", colors: dark, author: .community("J"), kind: .widget, installs: 692),
        .init(name: "Droppy Cloud", blurb: "Share links that tidy themselves up", symbol: "cloud.fill", colors: dark, author: .droppy, kind: .files, installs: 688),
        .init(name: "Voice Transcribe", blurb: "Turn speech into text", symbol: "waveform", colors: dark, author: .droppy, kind: .ai, installs: 597),
        .init(name: "Finder Services", blurb: "Droppy in the Finder context menu", symbol: "face.smiling.inverse", colors: c("#6BC5FF", "#1B7BE8"), author: .droppy, kind: .files, installs: 585),
        .init(name: "Ring", blurb: "A radial menu on one shortcut", symbol: "circle.circle.fill", colors: c("#3B3BF0", "#2020B8"), author: .droppy, kind: .widget, installs: 538),
        .init(name: "Emoji Picker", blurb: "Find an emoji without the mouse", symbol: "face.smiling.fill", colors: dark, author: .droppy, kind: .utility, installs: 448),
        .init(name: "Kaset YouTube Music", blurb: "Control playback in Kaset", symbol: "play.circle.fill", colors: dark, author: .droppy, kind: .media, installs: 410),
        .init(name: "PDF Compress", blurb: "Make PDFs much smaller", symbol: "doc.fill", colors: dark, author: .droppy, kind: .files, installs: 362),
        .init(name: "Batteries", blurb: "Charge levels for all your devices", symbol: "battery.75percent", colors: dark, author: .community("A"), kind: .utility, installs: 241),
        .init(name: "Fringe", blurb: "Trackpad edge swipes for volume and light", symbol: "hand.point.up.left.fill", colors: dark, author: .community("D"), kind: .utility, installs: 175),
        .init(name: "Converter", blurb: "Change one file format to another", symbol: "arrow.left.arrow.right", colors: c("#1F3B30", "#0F1F19"), author: .droppy, kind: .files, installs: 130, isInstalled: true),
        .init(name: "Alfred Workflow", blurb: "Send files from Alfred", symbol: "magnifyingglass", colors: dark, author: .droppy, kind: .widget, installs: 113),
        .init(name: "Sales", blurb: "Today’s takings at the top of the screen", symbol: "chart.bar.xaxis", colors: c("#FFFFFF", "#E5E5EA"), author: .community("D"), kind: .widget, installs: 104),
        .init(name: "Devly", blurb: "Developer utilities close at hand", symbol: "gearshape.fill", colors: c("#4F8DF7", "#2563EB"), author: .community("A"), kind: .widget, installs: 79),
        .init(name: "Breather", blurb: "Reminders to rest your eyes and stretch", symbol: "leaf.fill", colors: dark, author: .community("A"), kind: .widget, installs: 78),
        .init(name: "Timer", blurb: "Focus and break countdowns", symbol: "timer", colors: dark, author: .droppy, kind: .utility, installs: 64),
        .init(name: "Calculator", blurb: "A safe calculator that never runs code", symbol: "equal.circle.fill", colors: dark, author: .droppy, kind: .utility, installs: 52),
        .init(name: "Translate", blurb: "On-device translation", symbol: "character.bubble.fill", colors: dark, author: .droppy, kind: .utility, installs: 47),
        .init(name: "Cleaner", blurb: "See what Droppy caches and clear it", symbol: "trash", colors: dark, author: .droppy, kind: .utility, installs: 41),
        .init(name: "Pixpaw", blurb: "A tiny desktop pet that chats", symbol: "pawprint.fill", colors: dark, author: .community("J"), kind: .utility, installs: 71),
        .init(name: "Stocks & Crypto", blurb: "Market prices from around the world", symbol: "chart.line.uptrend.xyaxis", colors: dark, author: .community("A"), kind: .widget, installs: 31),
    ]

    static func compact(_ count: Int) -> String {
        guard count >= 1000 else { return "\(count)" }
        return (Double(count) / 1000).formatted(.number.precision(.fractionLength(0...1))) + "K"
    }
}

struct DropletStorePane: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All droplets"
        case droppy = "By Droppy"
        case community = "Community"
        var id: String { rawValue }
    }

    @EnvironmentObject private var model: SettingsModel
    @State private var selectedDetail: DropletDetail?
    let onScroll: (CGFloat) -> Void

    private var visible: [DropletItem] {
        let query = model.storeQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = DropletCatalog.all.filter { item in
            switch model.storeFilter {
            case .all: true
            case .droppy: item.author == .droppy
            case .community: item.author != .droppy
            }
        }.filter {
            query.isEmpty || $0.name.lowercased().contains(query) || $0.blurb.lowercased().contains(query)
        }
        switch model.storeSort {
        case .popular: return list
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private func count(_ filter: Filter) -> Int {
        switch filter {
        case .all: DropletCatalog.all.count
        case .droppy: DropletCatalog.all.filter { $0.author == .droppy }.count
        case .community: DropletCatalog.all.filter { $0.author != .droppy }.count
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    Color.clear.preference(key: StoreScrollKey.self, value: proxy.frame(in: .named("store")).minY)
                }
                .frame(height: 0)

                hero
                LazyVStack(spacing: 2) {
                    ForEach(visible) { DropletRow(item: $0) { selectedDetail = $0 } }
                }
                .padding(.top, 14)
                if visible.isEmpty {
                    emptyResults
                }
            }
            .frame(maxWidth: 903)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: "store")
        .onPreferenceChange(StoreScrollKey.self) { onScroll($0) }
        .sheet(item: $selectedDetail) { detail in
            DropletDetailSheet(detail: detail)
        }
    }

    private var hero: some View {
        VStack(spacing: 0) {
            SettingsTile(route: .store, size: 64)
                .accessibilityHidden(true)
            Text(L10n.s("Droplet Store"))
                .font(.system(size: 24, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 13)
            Text(L10n.s("Pick the extras you want. Skip the rest."))
                .font(.system(size: 13))
                .foregroundStyle(SettingsMetrics.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            HStack(spacing: 0) {
                ForEach(Filter.allCases) { item in
                    Button {
                        model.storeFilter = item
                    } label: {
                        HStack(spacing: 6) {
                            Text(L10n.s(item.rawValue)).font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text("\(count(item))").font(.system(size: 13, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(model.storeFilter == item ? Color(hex: "#1070FD") : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.s(item.rawValue))
                    .accessibilityValue(matchCount(count(item)))
                    .accessibilityAddTraits(model.storeFilter == item ? [.isSelected] : [])
                }
            }
            .background(SettingsMetrics.chip.opacity(0.75), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.top, 18)
        }
    }

    /// "1 match" / "51 matches", so a filter chip's count is spoken as a count.
    private func matchCount(_ count: Int) -> String {
        count == 1 ? L10n.s("1 match") : L10n.f("%lld matches", count)
    }

    /// A search that matches nothing says so, with the words to try instead of
    /// an empty page under the chips.
    private var emptyResults: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(SettingsMetrics.tertiary)
                .accessibilityHidden(true)
            Text(L10n.f("No matches for “%@”", storeQuery))
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(L10n.s("Try another search or filter"))
                .font(.system(size: 12))
                .foregroundStyle(SettingsMetrics.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }

    /// The trimmed query the results were filtered by.
    private var storeQuery: String {
        model.storeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct StoreScrollKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct DropletRow: View {
    let item: DropletItem
    var onDetail: (DropletDetail) -> Void
    @EnvironmentObject private var model: SettingsModel
    @State private var hovering = false
    /// The on/off state for a `.toggle` row, live from its settings key.
    @StateObject private var installState: DropletToggleState

    init(item: DropletItem, onDetail: @escaping (DropletDetail) -> Void = { _ in }) {
        self.item = item
        self.onDetail = onDetail
        var key: String?
        if case .toggle(let toggleKey, _) = item.availability {
            key = toggleKey
        }
        _installState = StateObject(wrappedValue: DropletToggleState(key: key))
    }

    /// "Coming later" rows are shown, not offered; they render like
    /// `.unavailable` but carry the real reason instead of "Not in this build".
    private var notOfferedReason: String? {
        switch item.availability {
        case .unavailable: L10n.s("Not in this build")
        case .comingLater(let reason): reason
        default: nil
        }
    }

    private var isInstalled: Bool {
        switch item.availability {
        case .page, .pane: true
        case .toggle: installState.on
        case .detail, .comingLater, .unavailable: false
        }
    }

    private var isDetail: Bool {
        if case .detail = item.availability { return true }
        return false
    }

    private var actionLabel: String {
        switch item.availability {
        case .page, .pane: L10n.s("Open")
        case .toggle: isInstalled ? L10n.s("Remove") : L10n.s("Install")
        case .detail: L10n.s("Details")
        case .comingLater, .unavailable: ""
        }
    }

    /// Only a row that leaves this list shows a chevron; a row that installs
    /// in place (or cannot be used) must not look like navigation.
    private var navigates: Bool {
        switch item.availability {
        case .page, .pane, .detail: true
        case .toggle, .comingLater, .unavailable: false
        }
    }

    /// What VoiceOver says after the name: what the droplet does, then either
    /// the action the row performs or why there is none.
    private var accessibilityValue: String {
        var parts: [String] = [item.blurb]
        if item.isNew { parts.append(L10n.s("New")) }
        if let reason = notOfferedReason {
            parts.append(reason)
        } else {
            parts.append(actionLabel)
        }
        switch item.author {
        case .droppy: parts.append(L10n.s("By Droppy"))
        case .community: parts.append(L10n.s("Community"))
        }
        return parts.joined(separator: ", ")
    }

    /// The catalog's install count, so "Most installed" sorting is visible.
    /// Rows that cannot be used spend that space on the reason instead.
    @ViewBuilder
    private var installsCount: some View {
        if notOfferedReason == nil {
            HStack(spacing: 3) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(DropletCatalog.compact(item.installs))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(SettingsMetrics.tertiary)
            .frame(minWidth: 30, alignment: .trailing)
            .fixedSize()
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var trailingStatus: some View {
        if let reason = notOfferedReason {
            Text(reason)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(2)
                .truncationMode(.tail)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 210, alignment: .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        } else {
            HStack(spacing: 4) {
                Image(systemName: isInstalled ? "checkmark.circle.fill" : isDetail ? "info.circle" : "arrow.down.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(isInstalled ? Color(hex: "#34C759") : Color(hex: "#F08A24"))
                    .accessibilityHidden(true)
                Text(actionLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize()
            }
        }
    }

    private func open() {
        switch item.availability {
        case .page(let tab):
            model.openIsland(tab)
        case .pane(let route):
            model.go(route)
        case .toggle(_, let note):
            installState.set(!installState.on)
            model.show(installState.on
                       ? L10n.f("%@ installed. %@.", item.name, note)
                       : L10n.f("%@ removed", item.name))
        case .detail(let detail):
            onDetail(detail)
        case .comingLater, .unavailable:
            break
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                SettingsTile(symbol: item.symbol, colors: item.colors, size: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if item.isNew {
                            Text(L10n.s("New"))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .padding(.horizontal, 6)
                                .frame(height: 15)
                                .background(SettingsMetrics.chip, in: Capsule())
                                .fixedSize()
                                .accessibilityHidden(true)
                        }
                    }
                    Text(item.blurb)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 12)
                installsCount
                authorBadge
                    .accessibilityHidden(true)
                Image(systemName: item.kind.symbol)
                    .font(.system(size: 10))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                trailingStatus
                if navigates {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(SettingsMetrics.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .opacity(notOfferedReason != nil ? 0.55 : 1)
            .padding(.horizontal, 8)
            .frame(minHeight: 48)
            .background(hovering ? Color.white.opacity(0.04) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(notOfferedReason != nil)
        .help(notOfferedReason ?? item.blurb)
        .accessibilityLabel(item.name)
        .accessibilityValue(accessibilityValue)
        .onHover { hovering = $0 && notOfferedReason == nil }
    }

    @ViewBuilder
    private var authorBadge: some View {
        switch item.author {
        case .droppy:
            Image(systemName: "drop.fill")
                .font(.system(size: 8))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(Color(hex: "#4A3FD8"), in: Circle())
        case .community(let letter):
            Text(letter)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(SettingsMetrics.secondary)
                .frame(width: 15, height: 15)
                .background(SettingsMetrics.chip, in: Circle())
        }
    }
}
