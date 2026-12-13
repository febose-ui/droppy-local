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

    isolated deinit {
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
