import Foundation

// MARK: - Storage

/// Raw preferences key for the command-centre board. Declared here rather than
/// in SettingsModel.swift so the command centre owns its own persisted value.
enum CommandCenterStorageKey {
    static let board = "commandCenter.layout.v1"
}

// MARK: - Layout, pages and tiles

/// Height budget for the tile area. The popup used to reserve the maximum
/// 196 points even for a one-row page, leaving a large black hole before the
/// stats strip. These pure rules let the board hug small pages while keeping
/// the same maximum and scroll behavior for full pages.
enum CommandCenterMetrics {
    /// The board's own layout/page morph. Menu resizing waits for this only
    /// when shrinking; growing can reserve the final transparent window at once.
    static let layoutAnimationDuration: TimeInterval = 0.16
    static var maximumTileAreaHeight: CGFloat { maximumTileAreaHeight(scale: DroppyUI.typeScale, page: .playback) }

    /// System and Tools tiles carry a two-line status, a detail and a control;
    /// their pages need more tile height than Playback's single-value cards.
    /// The list layout's rows are full-width and shorter, so its cap is a
    /// three-row height on every page.
    static func maximumTileAreaHeight(scale: CGFloat = DroppyUI.typeScale,
                                      page: CommandCenterPage = .playback,
                                      layout: CommandCenterLayout = .grid) -> CGFloat {
        if layout == .list { return 280 * scale }
        return (page == .playback ? 196 : 220) * scale
    }
    static var rowPitch: CGFloat { rowPitch(scale: DroppyUI.typeScale) }

    /// The tile width stays fixed while the text scales, so a large-type tile
    /// wraps onto more lines than a linear scale accounts for. Rows grow by an
    /// extra factor from 1.2× on; below that the reference pitch is exact.
    static func rowPitch(scale: CGFloat, page: CommandCenterPage = .playback,
                         layout: CommandCenterLayout = .grid) -> CGFloat {
        let base: CGFloat
        if layout == .list {
            // Full-width rows: one line of status rather than a wrapped card.
            base = 74
        } else {
            base = page == .playback ? 72 : 100
        }
        return base * scale * (scale >= 1.2 ? 1.35 : 1)
    }
    static var emptyHeight: CGFloat { 132 * DroppyUI.typeScale }
    static let pinnedChromeTopPadding: CGFloat = 2
    static let pinnedChromeBottomPadding: CGFloat = 4
    static var pinnedChromeRowHeight: CGFloat { 26 * DroppyUI.typeScale }
    static let pinnedChromeRowSpacing: CGFloat = 6
    /// Height reserved at the top of the scroll viewport for the pinned
    /// header/page strips. It is content padding, not a safe-area reservation,
    /// so tiles can travel underneath the strips once the user scrolls.
    static var pinnedChromeInset: CGFloat { pinnedChromeInset(scale: DroppyUI.typeScale) }

    static func pinnedChromeRowHeight(scale: CGFloat) -> CGFloat {
        26 * scale
    }

    static func pinnedChromeInset(scale: CGFloat) -> CGFloat {
        pinnedChromeTopPadding + pinnedChromeBottomPadding + (pinnedChromeRowHeight(scale: scale) * 2) + pinnedChromeRowSpacing
    }

    static func tileAreaHeight(tileCount: Int, layout: CommandCenterLayout,
                               scale: CGFloat = DroppyUI.typeScale,
                               page: CommandCenterPage = .playback) -> CGFloat {
        guard tileCount > 0 else { return 132 * scale }
        let rows: Int
        switch layout {
        case .list: rows = tileCount
        case .grid: rows = (tileCount + layout.columns - 1) / layout.columns
        case .focus: rows = 1
        }
        // The 8pt gaps between rows are part of the viewport; the old formula
        // left the last row a few points under the fold (most visible in the
        // list layout, where every row is short).
        let gaps = CGFloat(max(0, rows - 1)) * 8
        return min(maximumTileAreaHeight(scale: scale, page: page, layout: layout),
                   CGFloat(rows) * rowPitch(scale: scale, page: page, layout: layout) + gaps + 2)
    }

    /// Total scroll viewport height. Subtracting the pinned inset leaves the
    /// same visible tile height as before the glass overlay, preserving the
    /// short-page fit from round 2 while letting content pass underneath it.
    static func boardHeight(tileCount: Int, layout: CommandCenterLayout,
                            scale: CGFloat = DroppyUI.typeScale,
                            page: CommandCenterPage = .playback) -> CGFloat {
        tileAreaHeight(tileCount: tileCount, layout: layout, scale: scale, page: page) + pinnedChromeInset(scale: scale)
    }
}

/// Progressive opacity curve applied to the scrolling tiles inside the pinned
/// chrome zone. The system's `.scrollEdgeEffectStyle(.soft)` is a compositor
/// effect: it does not render into direct view bitmaps, does nothing on the
/// macOS 14–25 material fallback, and its strength is not ours to tune. This
/// curve is deterministic instead, so captures and every supported system show
/// the same thing: tiles dissolve as they travel under the glass, ghosted
/// enough that pinned labels stay legible yet present enough for the glass to
/// refract their motion. Locations are fractions of `height`; opacities are
/// the mask alpha at that point.
enum CommandCenterScrollFade {
    static let stops: [(location: CGFloat, opacity: Double)] = [
        (0.00, 0.00),
        (0.30, 0.008),
        (0.55, 0.015),
        (0.75, 0.03),
        (0.88, 0.06),
        (0.94, 0.14),
        (1.00, 1.00)
    ]

    /// The fade spans exactly the pinned inset: content is fully opaque by the
    /// time it exits the canopy, and invisible at the viewport's clipped top
    /// edge, so no hard-clipped glyph is ever visible.
    static var height: CGFloat { CommandCenterMetrics.pinnedChromeInset }

    /// Solid chrome hides moving tiles behind an opaque canopy already, so the
    /// mask (and its compositing pass) is only worth its cost when the chrome
    /// lets content show through.
    static func applies(to surface: CommandCenterChromeSurface) -> Bool {
        surface != .solid
    }
}

/// Which pinned chrome surface the board can use. Kept as a pure decision so
/// the accessibility and older-macOS fallbacks are testable without a window.
enum CommandCenterChromeSurface: Equatable, Sendable {
    case nativeGlass
    case material
    case solid

    static func choose(glassEnabled: Bool, reduceTransparency: Bool, supportsNativeGlass: Bool) -> CommandCenterChromeSurface {
        guard glassEnabled, !reduceTransparency else { return .solid }
        return supportsNativeGlass ? .nativeGlass : .material
    }

    /// The surface for the system the app is running on.
    static func current(glassEnabled: Bool, reduceTransparency: Bool) -> CommandCenterChromeSurface {
        var supportsNativeGlass = false
        if #available(macOS 26.0, *) { supportsNativeGlass = true }
        return choose(
            glassEnabled: glassEnabled,
            reduceTransparency: reduceTransparency,
            supportsNativeGlass: supportsNativeGlass
        )
    }
}

/// How the board arranges the tiles on a page.
enum CommandCenterLayout: String, CaseIterable, Identifiable, Codable, Sendable {
    case list
    case grid
    case focus

    var id: String { rawValue }

    var name: String {
        switch self {
        case .list: "List"
        case .grid: "Grid"
        case .focus: "Focus"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .grid: "square.grid.2x2"
        case .focus: "rectangle.on.rectangle"
        }
    }

    /// Columns used when drawing this layout (the focus strip flows sideways).
    var columns: Int {
        switch self {
        case .list, .focus: 1
        case .grid: 2
        }
    }
}

/// The board's pages. Their order is persisted and user-reorderable.
enum CommandCenterPage: String, CaseIterable, Identifiable, Codable, Sendable {
    case playback
    case system
    case tools

    var id: String { rawValue }

    var name: String {
        switch self {
        case .playback: "Playback"
        case .system: "System"
        case .tools: "Tools"
        }
    }

    var symbol: String {
        switch self {
        case .playback: "play.circle"
        case .system: "gearshape"
        case .tools: "wrench.and.screwdriver"
        }
    }
}

/// Every tile the board knows how to draw. A tile's capability is declared up
/// front so the UI never offers a switch for something the app cannot do.
enum CommandTileID: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case playback
    case stayAwake
    case connectivity
    case brightness
    case output
    case screenshot
    case launcher
    case timers

    var id: String { rawValue }

    var name: String {
        switch self {
        case .playback: "Now playing"
        case .stayAwake: "Stay awake"
        case .connectivity: "Connectivity"
        case .brightness: "Brightness"
        case .output: "Sound output"
        case .screenshot: "Screenshots"
        case .launcher: "Launcher"
        case .timers: "Timers"
        }
    }

    var symbol: String {
        switch self {
        case .playback: "music.note"
        case .stayAwake: "cup.and.saucer.fill"
        case .connectivity: "wifi"
        case .brightness: "sun.max.fill"
        case .output: "hifispeaker.fill"
        case .screenshot: "camera.viewfinder"
        case .launcher: "bolt.fill"
        case .timers: "timer"
        }
    }

    var defaultPage: CommandCenterPage {
        switch self {
        case .playback, .output: .playback
        case .stayAwake, .connectivity, .brightness: .system
        case .screenshot, .launcher, .timers: .tools
        }
    }
}

/// An honest description of what a tile can actually do. Views render
/// `status`/`label` directly; no tile with a non-interactive status draws a
/// switch or button that pretends to work.
struct CommandTileCapability: Equatable, Sendable {
    enum Status: String, Sendable {
        /// Reads live state and can act on it.
        case live
        /// Shows partially available state (one half needs a private API).
        case partial
        /// Shows real state but cannot be changed through public APIs.
        case readOnly
        /// No backing service in this build.
        case comingLater
    }

    var status: Status
    var label: String
    var isInteractive: Bool
}

extension CommandTileID {
    var capability: CommandTileCapability {
        switch self {
        case .playback:
            .init(status: .live, label: "Live · Music and Spotify playback", isInteractive: true)
        case .stayAwake:
            .init(status: .live, label: "Live · power assertion", isInteractive: true)
        case .connectivity:
            .init(status: .partial, label: "Network type · Bluetooth needs a private API", isInteractive: false)
        case .brightness:
            .init(status: .readOnly, label: "Read-only · adjusting needs a private API", isInteractive: false)
        case .output:
            .init(status: .live, label: "Live · system audio devices", isInteractive: true)
        case .screenshot:
            .init(status: .live, label: "Live after opt-in · watches the screenshot folder", isInteractive: true)
        case .launcher:
            .init(status: .live, label: "Posts a Pulse open request", isInteractive: true)
        case .timers:
            // The Timer droplet shipped in pass 2: a live focus/break countdown
            // with a start/pause control mirrored on the closed pill. Keep this
            // capability honest instead of claiming no timer service exists.
            .init(status: .live, label: "Live · focus/break timer droplet, start and pause", isInteractive: true)
        }
    }
}

/// Fired by the Launcher tile. The lead wires this to Pulse; until then the
/// tile still performs a real, observable action rather than faking a launch.
extension Notification.Name {
    static let droppyCommandCenterLaunch = Notification.Name("droppy.commandCenter.launch")
}

// MARK: - Persisted configuration

/// One tile's home. Kept as an array of placements (not a dictionary) so the
/// JSON round-trip is deterministic and has no dictionary-key edge cases.
struct CommandCenterPlacement: Codable, Equatable, Sendable {
    var tile: CommandTileID
    var page: CommandCenterPage

    init(_ tile: CommandTileID, page: CommandCenterPage) {
        self.tile = tile
        self.page = page
    }
}

/// The whole board: a chosen layout, the page order and where every tile lives.
/// All helpers are pure value transformations so they can be unit-tested
/// without opening a panel or touching a live service.
struct CommandCenterConfiguration: Codable, Equatable, Sendable {
    var layout: CommandCenterLayout
    var pageOrder: [CommandCenterPage]
    var tiles: [CommandCenterPlacement]

    /// The board never shows more than this many pages.
    static let maxPages = CommandCenterPage.allCases.count

    static let `default` = CommandCenterConfiguration(
        layout: .grid,
        pageOrder: CommandCenterPage.allCases,
        tiles: CommandTileID.allCases.map { CommandCenterPlacement($0, page: $0.defaultPage) }
    )

    // MARK: Queries

    func page(for tile: CommandTileID) -> CommandCenterPage? {
        tiles.first { $0.tile == tile }?.page
    }

    func tiles(on page: CommandCenterPage) -> [CommandTileID] {
        let placed = Dictionary(tiles.map { ($0.tile, $0.page) }, uniquingKeysWith: { first, _ in first })
        return CommandTileID.allCases.filter { placed[$0] == page }
    }

    /// False for duplicate pages, a page order that is empty or too long,
    /// duplicate tiles, or a tile parked on a page that is not in the order.
    func isValid() -> Bool {
        guard !pageOrder.isEmpty, pageOrder.count <= Self.maxPages,
              Set(pageOrder).count == pageOrder.count else { return false }
        let pages = Set(pageOrder)
        var seen = Set<CommandTileID>()
        for placement in tiles {
            guard pages.contains(placement.page), !seen.contains(placement.tile) else { return false }
            seen.insert(placement.tile)
        }
        return true
    }

    // MARK: Pure transformations

    /// Trims the page order to `maxPages` unique entries and moves tiles that
    /// were parked on a removed page onto the first remaining page, so no tile
    /// is silently lost when a saved board is capped.
    func capped() -> CommandCenterConfiguration {
        var order: [CommandCenterPage] = []
        for page in pageOrder {
            guard order.count < Self.maxPages else { break }
            if !order.contains(page) { order.append(page) }
        }
        if order.isEmpty { order = Array(CommandCenterPage.allCases.prefix(Self.maxPages)) }
        var result = self
        result.pageOrder = order
        result.tiles = tiles.map { placement in
            order.contains(placement.page)
                ? placement
                : CommandCenterPlacement(placement.tile, page: order[0])
        }
        return result
    }

    /// Repairs any saved board so it can be drawn: caps pages and drops
    /// duplicate or orphaned placements. A deliberately reduced tile set stays
    /// reduced — this never re-adds a tile the user removed.
    func validated() -> CommandCenterConfiguration {
        let cappedBoard = capped()
        let order = cappedBoard.pageOrder
        var seen = Set<CommandTileID>()
        var placements: [CommandCenterPlacement] = []
        for placement in cappedBoard.tiles where order.contains(placement.page) && !seen.contains(placement.tile) {
            seen.insert(placement.tile)
            placements.append(placement)
        }
        var result = cappedBoard
        result.tiles = placements
        return result
    }

    /// Moves a tile to a page, adding it first if it was not on the board.
    func moving(_ tile: CommandTileID, to page: CommandCenterPage) -> CommandCenterConfiguration {
        guard pageOrder.contains(page) else { return self }
        var result = self
        if let index = result.tiles.firstIndex(where: { $0.tile == tile }) {
            result.tiles[index].page = page
        } else {
            result.tiles.append(CommandCenterPlacement(tile, page: page))
        }
        return result
    }

    /// Adds a missing tile. An existing tile is left where it is.
    func adding(_ tile: CommandTileID, to page: CommandCenterPage) -> CommandCenterConfiguration {
        guard pageOrder.contains(page), self.page(for: tile) == nil else { return self }
        var result = self
        result.tiles.append(CommandCenterPlacement(tile, page: page))
        return result
    }

    /// Removes a tile from the board entirely.
    func removing(_ tile: CommandTileID) -> CommandCenterConfiguration {
        var result = self
        result.tiles.removeAll { $0.tile == tile }
        return result
    }

    /// Swaps a page with its neighbour. Returns `self` when it cannot move.
    func movingPage(_ page: CommandCenterPage, by delta: Int) -> CommandCenterConfiguration {
        guard let from = pageOrder.firstIndex(of: page) else { return self }
        let to = from + delta
        guard delta != 0, to >= 0, to < pageOrder.count else { return self }
        var result = self
        result.pageOrder.swapAt(from, to)
        return result
    }

    // MARK: Persistence

    static func load(from defaults: UserDefaults = .droppy) -> CommandCenterConfiguration {
        guard let data = defaults.data(forKey: CommandCenterStorageKey.board),
              let decoded = try? JSONDecoder().decode(CommandCenterConfiguration.self, from: data) else {
            return .default
        }
        return decoded.validated()
    }

    func save(to defaults: UserDefaults = .droppy) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: CommandCenterStorageKey.board)
    }
}

// MARK: - Observable owner

/// Main-actor owner of the board. Every mutation saves straight back to the
/// app's preference domain, so a reopened popup shows the same arrangement.
@MainActor
final class CommandCenterModel: ObservableObject {
    @Published var configuration: CommandCenterConfiguration {
        didSet { configuration.save(to: defaults) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        self.configuration = CommandCenterConfiguration.load(from: defaults)
    }

    func setLayout(_ layout: CommandCenterLayout) {
        configuration.layout = layout
    }

    func movePage(_ page: CommandCenterPage, by delta: Int) {
        configuration = configuration.movingPage(page, by: delta)
    }

    func move(_ tile: CommandTileID, to page: CommandCenterPage) {
        configuration = configuration.moving(tile, to: page)
    }

    func add(_ tile: CommandTileID, to page: CommandCenterPage) {
        configuration = configuration.adding(tile, to: page)
    }

    func remove(_ tile: CommandTileID) {
        configuration = configuration.removing(tile)
    }

    func reset() {
        configuration = .default
    }
}
