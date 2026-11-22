import AppKit
import Foundation

/// Directory enumeration and permission-sensitive opens stay off the UI actor.
@MainActor
final class TrackedFolders {
    static let shared = TrackedFolders()
    /// Off by default: settled files also park in the Basket, in addition to
    /// Clips. Read here and shown as a switch in the Shelf settings pane.
    static let trayDestinationKey = "settings.general.trackedFoldersToTray"

    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var known: [String: Set<String>] = [:]
    private var generations: [String: UUID] = [:]
    private var refreshing: Set<String> = []
    private var dirty: Set<String> = []
    private let defaults: UserDefaults
    private let onFiles: @MainActor ([URL]) -> Void
    private let onTrayFiles: @MainActor ([URL]) -> Void
    var watchedPaths: Set<String> { Set(sources.keys) }

    /// `onFiles` stays the last parameter so existing trailing-closure callers
    /// keep binding to it; the new Basket destination is opt-in and labelled,
    /// and writes into the same domain the switch is read from.
    init(defaults: UserDefaults = .droppy,
         onTrayFiles: (@MainActor ([URL]) -> Void)? = nil,
         onFiles: @escaping @MainActor ([URL]) -> Void = { ClipboardService.shared.addFiles($0) }) {
        self.defaults = defaults
        self.onFiles = onFiles
        self.onTrayFiles = onTrayFiles ?? { _ = BasketDelivery.add($0, defaults: defaults) }
    }

    func applySettings() {
        let wanted = defaults.bool(forKey: "settings.general.trackedFolders")
            ? Set(SettingsKey.bundleIDs(SettingsKey.trackedFolderList, defaults: defaults)) : []
        for path in Array(generations.keys) where !wanted.contains(path) { cancel(path) }
        for path in wanted where generations[path] == nil { watch(path) }
    }

    func stop() { for path in Array(generations.keys) { cancel(path) } }

    private func cancel(_ path: String) {
        generations[path] = nil
        sources.removeValue(forKey: path)?.cancel()
        known[path] = nil
        refreshing.remove(path)
        dirty.remove(path)
    }

    private func watch(_ path: String) {
        let generation = UUID()
        generations[path] = generation
        Task.detached(priority: .utility) { [weak self] in
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { await self?.cancelFailedOpen(path, generation: generation); return }
            let names = Self.listing(of: path)
            guard let self else { close(descriptor); return }
            await self.begin(path, descriptor: descriptor, names: names, generation: generation)
        }
    }

    private func cancelFailedOpen(_ path: String, generation: UUID) {
        if generations[path] == generation { cancel(path) }
    }

    private func begin(_ path: String, descriptor: Int32, names: Set<String>, generation: UUID) {
        guard generations[path] == generation else { close(descriptor); return }
        known[path] = names
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                guard self?.generations[path] == generation else { return }
                self?.folderChanged(path, generation: generation)
            }
        }
        source.setCancelHandler { close(descriptor) }
        sources[path] = source
        source.resume()
        folderChanged(path, generation: generation)
    }

    nonisolated private static func listing(of path: String) -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") && isSettled($0) })
    }

    /// Browsers and Office write a file under a temporary name and rename it
    /// when done (Chrome `.crdownload`, Safari `.download`, Firefox `.part`;
    /// Word and Excel keep `~$` lock files). Reporting the temporary name adds
    /// a partial item, then a second one for the finished file.
    nonisolated static func isSettled(_ name: String) -> Bool {
        if name.hasPrefix("~") { return false }
        let inProgress = [".crdownload", ".download", ".part"]
        return !inProgress.contains { name.lowercased().hasSuffix($0) }
    }

    private func folderChanged(_ path: String, generation: UUID) {
        guard !refreshing.contains(path) else { dirty.insert(path); return }
        refreshing.insert(path)
        Task.detached(priority: .utility) { [weak self] in
            let names = Self.listing(of: path)
            await self?.finish(path, names: names, generation: generation)
        }
    }

    private func finish(_ path: String, names: Set<String>, generation: UUID) {
        guard generations[path] == generation else { return }
        refreshing.remove(path)
        let fresh = names.subtracting(known[path] ?? [])
        known[path] = names
        if !fresh.isEmpty {
            let urls = fresh.sorted().map { URL(fileURLWithPath: path).appendingPathComponent($0) }
            onFiles(urls)
            if defaults.bool(forKey: Self.trayDestinationKey) { onTrayFiles(urls) }
        }
        if dirty.remove(path) != nil { folderChanged(path, generation: generation) }
    }
}
