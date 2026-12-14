import Foundation

/// Folders whose work is never tracked: no laps, no rows, no overlaps.
enum LapPrivacy {
    static let key = "privacy.hiddenFolders.v1"

    static func hiddenFolders(in defaults: UserDefaults = .droppy) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    static func setHiddenFolders(_ folders: [String], in defaults: UserDefaults = .droppy) {
        defaults.set(Array(Set(folders)).sorted(), forKey: key)
    }

    static func isHidden(_ path: String, hidden: [String]) -> Bool {
        let standard = (path as NSString).standardizingPath
        return hidden.contains { folder in
            let base = (folder as NSString).standardizingPath
            return standard == base || standard.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }
    }
}

/// Claude Code's config folders: `~/.claude`, plus the separate ones T3 Code
/// gives the sessions it runs (`~/.claude-t3/<profile>`).
enum ClaudeRoots {
    static func all(home: URL) -> [URL] {
        var roots = [home.appendingPathComponent(".claude")]
        let t3 = home.appendingPathComponent(".claude-t3")
        let profiles = (try? FileManager.default.contentsOfDirectory(at: t3, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        roots += profiles.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("projects").path) }
            .sorted { $0.path < $1.path }
        return roots
    }
}
