import AppKit

/// Which displays get the island. On a screen with a notch it hugs the notch;
/// on one without (a Mac without a notch, or an external display) the same
/// panel is a small pill at the top centre, under the menu bar.
enum IslandDisplays {
    static let key = "settings.island.display"
    static let every = "Every display"
    static let main = "Main display"

    struct Candidate: Equatable {
        let name: String
        let isMain: Bool
    }

    /// Indices of the displays that get an island. A named display that isn't
    /// connected falls back to the main one, so the island never disappears.
    static func pick(_ candidates: [Candidate], choice: String) -> [Int] {
        guard !candidates.isEmpty else { return [] }
        let mainIndex = candidates.firstIndex(where: \.isMain) ?? 0
        switch choice {
        case every, "": return Array(candidates.indices)
        case main: return [mainIndex]
        default:
            let named = candidates.indices.filter { candidates[$0].name == choice }
            return named.isEmpty ? [mainIndex] : [named[0]]
        }
    }

    static var choice: String { UserDefaults.droppy.string(forKey: key) ?? every }

    /// Every choice the setting offers right now: the two defaults, then each display by name.
    @MainActor
    static var options: [String] { [every, main] + NSScreen.screens.map(\.localizedName).filter { $0 != every && $0 != main } }

    @MainActor
    static func screens(choice: String = IslandDisplays.choice) -> [NSScreen] {
        let screens = NSScreen.screens
        let candidates = screens.map { Candidate(name: $0.localizedName, isMain: $0 == NSScreen.main) }
        return pick(candidates, choice: choice).map { screens[$0] }
    }
}
