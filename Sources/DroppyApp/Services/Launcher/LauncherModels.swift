import Foundation

// MARK: - Shared value types
//
// Pulse's result model is deliberately plain: every type here is `Sendable`
// and holds no live objects, so a search can be assembled off the main actor
// and the pure ranking / evaluation code can be tested without a desktop.

/// The groups Pulse shows, in display order. The order is fixed here rather
/// than derived from results so the panel never reshuffles while typing.
enum LauncherGroup: String, CaseIterable, Sendable {
    case apps, settings, files, clips, snippets, windows

    static let displayOrder: [LauncherGroup] = [.apps, .settings, .files, .clips, .snippets, .windows]

    var title: String {
        switch self {
        case .apps: L10n.s("Applications")
        case .settings: L10n.s("Settings")
        case .files: L10n.s("Files")
        case .clips: L10n.s("Clips")
        case .snippets: L10n.s("Snippets")
        case .windows: L10n.s("Open windows")
        }
    }

    var symbol: String {
        switch self {
        case .apps: "square.grid.2x2"
        case .settings: "gearshape"
        case .files: "doc"
        case .clips: "clipboard"
        case .snippets: "text.alignleft"
        case .windows: "rectangle.on.rectangle"
        }
    }
}

enum LauncherKind: String, Sendable {
    case app, file, settingsPane, clip, snippet, window
}

/// What activating a row actually does. Keeping it data-only is what makes
/// the ranking and grouping functions pure and testable.
enum LauncherPayload: Hashable, Sendable {
    case app(path: String)
    case file(path: String)
    case settingsPane(route: String)
    case clip(id: String)
    case snippet(id: String)
    case window(owner: String)
}

/// A searchable record before it has been scored.
struct LauncherCandidate: Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let keywords: String?
    let symbol: String
    let group: LauncherGroup
    let kind: LauncherKind
    let payload: LauncherPayload
    /// Folded once at construction: a search over hundreds of candidates must
    /// not re-fold every title/subtitle/keyword on each keystroke.
    let normalizedTitle: String
    let normalizedSubtitle: String
    let normalizedKeywords: String
    /// ASCII byte presence per field and combined across all three normalized
    /// fields, split at bit 64. Allows rejecting non-matching fields and
    /// candidates in two bitwise instructions without touching string memory.
    let titleASCIILow: UInt64
    let titleASCIIHigh: UInt64
    let subtitleASCIILow: UInt64
    let subtitleASCIIHigh: UInt64
    let keywordsASCIILow: UInt64
    let keywordsASCIIHigh: UInt64
    let normalizedASCIILow: UInt64
    let normalizedASCIIHigh: UInt64
    /// True when all three normalized fields contain only 7-bit ASCII bytes,
    /// allowing zero-ICU UTF-8 byte scans with identical matching semantics.
    let normalizedIsASCII: Bool

    init(
        id: String,
        title: String,
        subtitle: String? = nil,
        keywords: String? = nil,
        symbol: String,
        group: LauncherGroup,
        kind: LauncherKind,
        payload: LauncherPayload
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.keywords = keywords
        self.symbol = symbol
        self.group = group
        self.kind = kind
        self.payload = payload
        let nTitle = LauncherRanking.normalize(title)
        let nSubtitle = LauncherRanking.normalize(subtitle ?? "")
        let nKeywords = LauncherRanking.normalize(keywords ?? "")
        self.normalizedTitle = nTitle
        self.normalizedSubtitle = nSubtitle
        self.normalizedKeywords = nKeywords
        func mask(of text: String) -> (low: UInt64, high: UInt64, ascii: Bool) {
            var low: UInt64 = 0
            var high: UInt64 = 0
            var ascii = true
            for byte in text.utf8 {
                if byte < 64 { low |= UInt64(1) << UInt64(byte) }
                else if byte < 128 { high |= UInt64(1) << UInt64(byte - 64) }
                else { ascii = false }
            }
            return (low, high, ascii)
        }
        let tm = mask(of: nTitle)
        let sm = mask(of: nSubtitle)
        let km = mask(of: nKeywords)
        self.titleASCIILow = tm.low
        self.titleASCIIHigh = tm.high
        self.subtitleASCIILow = sm.low
        self.subtitleASCIIHigh = sm.high
        self.keywordsASCIILow = km.low
        self.keywordsASCIIHigh = km.high
        self.normalizedASCIILow = tm.low | sm.low | km.low
        self.normalizedASCIIHigh = tm.high | sm.high | km.high
        self.normalizedIsASCII = tm.ascii && sm.ascii && km.ascii
    }

    func normalizedFieldsContainASCIIByte(_ byte: UInt8) -> Bool {
        guard byte < 128 else { return false }
        if byte < 64 {
            return (normalizedASCIILow & (UInt64(1) << UInt64(byte))) != 0
        }
        return (normalizedASCIIHigh & (UInt64(1) << UInt64(byte - 64))) != 0
    }

    @inline(__always)
    func normalizedFieldsContainASCIIMask(low: UInt64, high: UInt64) -> Bool {
        (normalizedASCIILow & low) == low && (normalizedASCIIHigh & high) == high
    }
}

/// A scored, displayable row.
struct LauncherItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let symbol: String
    let group: LauncherGroup
    let kind: LauncherKind
    let payload: LauncherPayload
    let score: Int
    /// Pre-folded tie-break key: sorting hundreds of rows with a locale-aware
    /// compare on every comparison is needlessly expensive.
    let sortKey: String

    init(_ candidate: LauncherCandidate, score: Int) {
        self.id = "\(candidate.group.rawValue).\(candidate.id)"
        self.title = candidate.title
        self.subtitle = candidate.subtitle
        self.symbol = candidate.symbol
        self.group = candidate.group
        self.kind = candidate.kind
        self.payload = candidate.payload
        self.score = score
        self.sortKey = candidate.normalizedTitle
    }
}

struct LauncherSection: Identifiable, Sendable {
    let group: LauncherGroup
    let items: [LauncherItem]
    var id: String { group.rawValue }
}

enum LauncherLimits {
    /// Kept small on purpose: a launcher is scanned by eye, not by scrolling.
    static let maxResultsPerGroup = 5
    static let maxResults = 12
    static let fileResults = 8
    /// Rank a wider pool, then let grouping give every source a fair slice
    /// before trimming to `maxResults`.
    static let rankingPool = 72
    /// A Spotlight-style query shouldn't hold the panel hostage.
    static let fileSearchTimeout: TimeInterval = 0.45
}

/// A minimal file hit returned by `LauncherFileSearch`.
struct LauncherFileHit: Hashable, Sendable {
    let name: String
    let path: String
}

/// A discovered application, gathered once at launch and reused per query.
struct LauncherAppRecord: Hashable, Sendable {
    let name: String
    let path: String
    let bundleID: String?
}

/// A user-saved text snippet, stored under one raw preference key.
struct LauncherSnippet: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var text: String

    init(id: String = UUID().uuidString, title: String, text: String) {
        self.id = id
        self.title = title
        self.text = text
    }
}

enum LauncherSnippets {
    static let key = "settings.launcher.snippets"

    static func load(from defaults: UserDefaults = .droppy) -> [LauncherSnippet] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([LauncherSnippet].self, from: data)) ?? []
    }

    static func save(_ snippets: [LauncherSnippet], to defaults: UserDefaults = .droppy) {
        guard let data = try? JSONEncoder().encode(snippets) else { return }
        defaults.set(data, forKey: key)
    }
}
