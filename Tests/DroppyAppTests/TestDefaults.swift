import AppKit
import Foundation
import XCTest
@testable import DroppyApp

/// Throwaway preference domains for tests. They live as plists in a
/// per-run temporary folder, never ~/Library/Preferences: cfprefsd writes an
/// empty plist for a removed domain seconds later, too late for tearDown to
/// delete. Each domain is emptied in tearDown and the folder goes when the
/// test bundle finishes.
enum TestDefaults {
    @MainActor private static var pasteboards: [NSPasteboard] = []

    @MainActor static func pasteboard() -> NSPasteboard {
        let board = NSPasteboard(name: .init("DroppyTests-\(UUID().uuidString)"))
        pasteboards.append(board)
        return board
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: Set<String> = []
    nonisolated(unsafe) private static var madeThisRun: Set<String> = []
    nonisolated(unsafe) private static var observer: SweepObserver?

    /// Domains are absolute paths in a temporary folder, which CFPreferences
    /// accepts as a domain name, so cfprefsd never writes into
    /// ~/Library/Preferences for a test.
    static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("DroppyTestDefaults-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

    static func make(_ label: String = "DroppyTests.\(UUID().uuidString)") -> (name: String, defaults: UserDefaults) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = folder.appendingPathComponent(label.replacingOccurrences(of: "/", with: "-")).path
        lock.lock()
        made.insert(name)
        madeThisRun.insert(name)
        if observer == nil {
            let sweeper = SweepObserver()
            observer = sweeper
            XCTestObservationCenter.shared.addTestObserver(sweeper)
        }
        lock.unlock()
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (name, defaults)
    }

    /// Called from tearDown.
    static func removeAll() {
        lock.lock(); let names = made; made.removeAll(); lock.unlock()
        names.forEach(remove)
    }

    private static func remove(_ name: String) {
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        CFPreferencesSynchronize(name as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        try? FileManager.default.removeItem(at: plist(name))
    }

    private static func plist(_ name: String) -> URL {
        URL(fileURLWithPath: name + ".plist")
    }

    /// Once the bundle is done: give cfprefsd a moment to write, then delete
    /// whatever it wrote for this run's domains.
    fileprivate static func finalSweep() {
        onMain {
            pasteboards.forEach { $0.releaseGlobally() }
            pasteboards.removeAll()
        }
        removeAll()
        lock.lock(); let names = madeThisRun; lock.unlock()
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.3)
            for name in names { try? FileManager.default.removeItem(at: plist(name)) }
            if !names.contains(where: { FileManager.default.fileExists(atPath: plist($0).path) }) { break }
        }
        try? FileManager.default.removeItem(at: folder)
    }
}

private final class SweepObserver: NSObject, XCTestObservation {
    func testBundleDidFinish(_ testBundle: Bundle) {
        TestDefaults.finalSweep()
    }
}
