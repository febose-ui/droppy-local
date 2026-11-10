import Foundation
import XCTest

/// Throwaway preference domains for tests. Every domain made here is emptied
/// and its plist file deleted when the test finishes, so runs leave nothing in
/// ~/Library/Preferences.
enum TestDefaults {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: Set<String> = []

    static func make(_ name: String = "DroppyTests.\(UUID().uuidString)") -> (name: String, defaults: UserDefaults) {
        lock.lock(); made.insert(name); lock.unlock()
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (name, defaults)
    }

    /// Called from tearDown.
    static func removeAll() {
        lock.lock(); let names = made; made.removeAll(); lock.unlock()
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        for name in names {
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
            UserDefaults().removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(name).plist"))
        }
    }
}
