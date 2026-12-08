import Foundation

/// "Overlap · two agents on the same file": two sessions in one repo edited
/// the same file in the last half hour, and `git status` still shows it
/// changed. Works for every agent with a log, hooked or not.
enum GitOverlapDetector {
    static let window: TimeInterval = 30 * 60

    /// `dirty(repo)` returns the absolute paths `git status` lists as changed.
    /// `resolve` maps a lap id to the id the hub knows (so Hold can reach it).
    static func overlaps(laps: [Lap], now: Date, dirty: (String) -> Set<String>, resolve: (Lap) -> String = { $0.id }) -> [AgentOverlap] {
        let since = now.addingTimeInterval(-window)
        let active = laps.filter { $0.endedAt >= since && !$0.editedPaths.isEmpty }
        var found: [AgentOverlap] = []
        for (repo, group) in Dictionary(grouping: active, by: \.repoPath) where hasDistinctIDs(group, \.id) {
            var editors: [String: [(lap: Lap, date: Date)]] = [:]
            for lap in group {
                for (path, date) in lap.editedPaths where date >= since { editors[path, default: []].append((lap, date)) }
            }
            let shared = editors.filter { hasDistinctIDs($0.value, \.lap.id) }
            guard !shared.isEmpty else { continue }
            let changed = dirty(repo)
            for (path, edits) in shared where changed.contains(path) {
                let ordered = edits.sorted { $0.date < $1.date }
                let ids = ordered.map { resolve($0.lap) }
                var names: [String: String] = [:]
                for edit in ordered { names[resolve(edit.lap)] = edit.lap.kind.displayName }
                found.append(AgentOverlap(file: path, agents: Array(NSOrderedSet(array: ids)) as? [String] ?? ids,
                                          date: ordered.last?.date ?? now, latest: ids.last, observed: true, names: names))
            }
        }
        return found.sorted { $0.date > $1.date }
    }

    /// Absolute paths of changed files in the repo containing `path`.
    static func gitDirty(_ path: String) -> Set<String> {
        let top = ReworkReader.git(path, ["rev-parse", "--show-toplevel"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !top.isEmpty else { return [] }
        let status = ReworkReader.git(top, ["status", "--porcelain", "--untracked-files=all"])
        var result = Set<String>()
        for line in status.split(separator: "\n") where line.count > 3 {
            var name = String(line.dropFirst(3))
            if let arrow = name.range(of: " -> ") { name = String(name[arrow.upperBound...]) }
            if name.hasPrefix("\""), name.hasSuffix("\"") { name = String(name.dropFirst().dropLast()) }
            result.insert((top as NSString).appendingPathComponent(name))
        }
        return result
    }

    private static func hasDistinctIDs<T>(_ items: [T], _ id: (T) -> String) -> Bool {
        guard let first = items.first else { return false }
        let firstID = id(first)
        return items.dropFirst().contains { id($0) != firstID }
    }
}
