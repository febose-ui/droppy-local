import Foundation

/// One lap as the Laps page shows it: a piece of work in one repo, with one
/// lane per agent session that worked on it at the same time.
struct LapCard: Identifiable, Equatable, Sendable {
    let id: String
    let repoPath: String
    var lanes: [Lap]

    var project: String { URL(fileURLWithPath: repoPath).lastPathComponent }
    var title: String { lanes.compactMap(\.task).first ?? "Work in \(project)" }
    var startedAt: Date { lanes.map(\.startedAt).min() ?? .distantPast }
    var endedAt: Date { lanes.map(\.endedAt).max() ?? .distantPast }
    var span: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }
    var agentSeconds: Double { lanes.map(\.agentSeconds).reduce(0, +) }
    /// Nil when no lane measured it.
    var handsOnSeconds: Double? {
        let known = lanes.compactMap(\.handsOnSeconds)
        return known.isEmpty ? nil : known.reduce(0, +)
    }
    var stepIns: Int { lanes.map(\.stepIns).reduce(0, +) }
    var commits: [String] { lanes.flatMap(\.commits) }
    var filesModified: Int { lanes.map(\.filesModified).reduce(0, +) }
    var isLive: Bool { false }

    /// Gaps of at least this long with nothing happening count as drift.
    static let driftGap: TimeInterval = 300

    /// Minutes with nothing running between the first and last thing that
    /// happened; nil for a lap with too little to judge.
    var driftSeconds: Double? {
        let dates = lanes.flatMap { lane in lane.steps.map(\.date) + [lane.startedAt, lane.endedAt] }.sorted()
        guard dates.count >= 3, span >= 120 else { return nil }
        var drift: Double = 0
        for (previous, next) in zip(dates, dates.dropFirst()) {
            let gap = next.timeIntervalSince(previous)
            if gap >= Self.driftGap { drift += gap }
        }
        return drift
    }

    /// The share of the lap something was happening: 1 − drift ÷ span.
    var focus: Double? {
        guard let driftSeconds, span > 0 else { return nil }
        return max(0, min(1, 1 - driftSeconds / span))
    }
}


/// Trims, splits and hides, kept on this Mac. Keyed by card id, so they
/// survive a reload.
struct LapEdits: Codable, Equatable, Sendable {
    struct Trim: Codable, Equatable, Sendable { var start: Date; var end: Date }
    var hidden: Set<String> = []
    var trims: [String: Trim] = [:]
    var splits: [String: [Date]] = [:]

    static let key = "laps.edits.v1"

    static func load(_ defaults: UserDefaults = .droppy) -> LapEdits {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(LapEdits.self, from: $0) } ?? LapEdits()
    }

    func save(_ defaults: UserDefaults = .droppy) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

enum LapBoard {
    /// Sessions in one repo this close together are one lap.
    static let joinGap: TimeInterval = 15 * 60

    /// Hook laps win over the same session read from its log: they know the
    /// approval waits. Hosted laps (T3's store) fill only what neither source
    /// already has, using the provider's native transcript id when T3 records it.
    static func merge(hook: [Lap], log: [Lap], hosted: [Lap] = []) -> [Lap] {
        let hooked = Set(hook.flatMap { identifiers(of: $0, includePrefixedBareID: false) })
        let fromLogs = log.filter { lap in
            identifiers(of: lap).isDisjoint(with: hooked)
        }
        let primary = hook + fromLogs
        let known = Set(primary.flatMap { identifiers(of: $0) })
        var seenHosted = Set<String>()
        let fromHosted = hosted.filter { lap in
            if !identifiers(of: lap).isDisjoint(with: known) { return false }
            return seenHosted.insert((lap.nativeSessionID ?? lap.id).lowercased()).inserted
        }
        return primary + fromHosted
    }

    /// Every id by which a lap can be the same session. Claude/Codex log ids
    /// carry a provider prefix ("claude-<session>"); hook ids and T3's recorded
    /// native ids do not. Unknown hyphenated ids are not split, or one UUID
    /// fragment could false-match another session.
    private static func identifiers(of lap: Lap, includePrefixedBareID: Bool = true) -> Set<String> {
        var ids = Set([lap.id.lowercased()])
        if includePrefixedBareID,
           let prefix = lap.id.split(separator: "-", maxSplits: 1).first,
           prefix == "claude" || prefix == "codex",
           let bare = lap.id.split(separator: "-", maxSplits: 1).last {
            ids.insert(String(bare).lowercased())
        }
        if let native = lap.nativeSessionID { ids.insert(native.lowercased()) }
        return ids
    }

    /// Groups sessions into cards: same repo, overlapping or within `joinGap`.
    static func cards(_ laps: [Lap]) -> [LapCard] {
        var cards: [LapCard] = []
        for lap in laps.sorted(by: { $0.startedAt < $1.startedAt }) {
            if let index = cards.lastIndex(where: { $0.repoPath == lap.repoPath && lap.startedAt <= $0.endedAt.addingTimeInterval(joinGap) }) {
                cards[index].lanes.append(lap)
            } else {
                cards.append(LapCard(id: lap.id, repoPath: lap.repoPath, lanes: [lap]))
            }
        }
        return cards.sorted { $0.endedAt > $1.endedAt }
    }

}
