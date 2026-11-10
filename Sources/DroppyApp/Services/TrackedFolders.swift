import Foundation

/// General pane's Tracked folders: new files in the listed folders land in the tray.
@MainActor
final class TrackedFolders {
    static let shared = TrackedFolders()

    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var known: [String: Set<String>] = [:]

    func applySettings() {
        let wanted = SettingsKey.bool("settings.general.trackedFolders", default: false)
            ? Set(SettingsKey.bundleIDs(SettingsKey.trackedFolderList))
            : []
        for (path, source) in sources where !wanted.contains(path) {
            source.cancel()
            sources[path] = nil
            known[path] = nil
        }
        for path in wanted where sources[path] == nil {
            watch(path)
        }
    }

    /// Opened off the main thread: Desktop and Documents can wait on a
    /// permission prompt, which would otherwise freeze the island.
    private func watch(_ path: String) {
        sources[path] = nil
        Task.detached(priority: .utility) { [weak self] in
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            let names = Self.listing(of: path)
            await self?.begin(path, descriptor: descriptor, names: names)
        }
    }

    private func begin(_ path: String, descriptor: Int32, names: Set<String>) {
        known[path] = names
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.folderChanged(path) }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        sources[path] = source
    }

    nonisolated private static func listing(of path: String) -> Set<String> {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return Set(entries.filter { !$0.hasPrefix(".") })
    }

    private func folderChanged(_ path: String) {
        let names = Self.listing(of: path)
        let fresh = names.subtracting(known[path] ?? [])
        known[path] = names
        guard !fresh.isEmpty else { return }
        ShelfTrayStore.shared.add(fresh.sorted().map { URL(fileURLWithPath: path).appendingPathComponent($0) })
    }
}
