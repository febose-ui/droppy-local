import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Files parked in the shelf, kept by path until their retention runs out.
@MainActor
final class ShelfTrayStore: ObservableObject {
    struct Item: Identifiable, Codable, Equatable {
        var id = UUID()
        var path: String
        var added = Date()
        /// The original, when `path` is a private copy (Protect originals).
        var source: String?
        /// Protect originals was on but the private copy could not be made.
        /// `path` stays on the original so the file is shown instead of vanishing.
        var copyFailed = false

        var url: URL { URL(fileURLWithPath: path) }
        var name: String { url.lastPathComponent }

        init(id: UUID = UUID(), path: String, added: Date = Date(), source: String? = nil, copyFailed: Bool = false) {
            self.id = id
            self.path = path
            self.added = added
            self.source = source
            self.copyFailed = copyFailed
        }

        private enum CodingKeys: String, CodingKey { case id, path, added, source, copyFailed }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            path = try c.decode(String.self, forKey: .path)
            added = try c.decodeIfPresent(Date.self, forKey: .added) ?? Date()
            source = try c.decodeIfPresent(String.self, forKey: .source)
            copyFailed = try c.decodeIfPresent(Bool.self, forKey: .copyFailed) ?? false
        }
    }


    @Published private(set) var items: [Item] = []

    /// Per-slot "clear after drop": a delivered drag empties this slot.
    /// Default off, stored beside this store's own items key. The backing value
    /// is set directly on load so upgrading never writes the key back.
    @Published private var clearAfterDropValue = false
    var clearAfterDrop: Bool {
        get { clearAfterDropValue }
        set {
            clearAfterDropValue = newValue
            defaults.set(newValue, forKey: clearAfterDropKey)
        }
    }

    private let defaults: UserDefaults
    private let key: String
    static let retentionKey = "settings.shelf.retention"

    private var clearAfterDropKey: String { key + ".clearAfterDrop" }

    private var startupSweep: Task<Void, Never>?
    private let copiesFolder: URL
    private var copyGeneration = UUID()
    private let copyFiles: @Sendable ([URL], URL, Date) async -> [Item]

    init(defaults: UserDefaults = .droppy, copiesFolder: URL? = nil, key: String = "shelf.tray.v1", copiesFolderName: String = "TrayCopies",
         copyFiles: @escaping @Sendable ([URL], URL, Date) async -> [Item] = { await ShelfTrayStore.copyFiles($0, to: $1, now: $2) }) {
        self.copyFiles = copyFiles
        self.defaults = defaults
        self.key = key
        self.copiesFolder = copiesFolder ?? Self.defaultCopiesFolder(for: defaults, named: copiesFolderName)
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([Item].self, from: data) {
            items = saved
        }
        clearAfterDropValue = defaults.bool(forKey: clearAfterDropKey)
        prune()
        sweepOrphanedCopies()
    }

    /// Keyed like the preferences that list the copies. Launch sweeps anything
    /// unlisted, so a test run must never share a folder with the app.
    private static func defaultCopiesFolder(for defaults: UserDefaults, named name: String) -> URL {
        guard defaults === UserDefaults.droppy else {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("DroppyTrayCopies-\(UUID().uuidString)", isDirectory: true)
        }
        return AppRuntime.applicationSupport
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    /// How long a file stays, from the Shelf pane's File retention menu.
    var retention: TimeInterval? {
        switch defaults.string(forKey: Self.retentionKey) ?? "1 day" {
        case "1 hour": 3600
        case "1 week": 7 * 86400
        case "Forever": nil
        default: 86400
        }
    }

    func add(_ urls: [URL], now: Date = Date()) {
        if defaults.bool(forKey: SettingsKey.protectOriginals) {
            let generation = copyGeneration
            Task {
                guard generation == copyGeneration else { return }
                await addCopies(of: urls, now: now)
            }
        } else {
            let removed = removeFailedPlaceholders(for: Set(urls.map(\.path)))
            insert(urls.map { Item(path: $0.path, added: now) })
            if removed { save() }
        }
    }

    /// Copied off the main thread: a dropped folder can be large.
    func addCopies(of urls: [URL], now: Date = Date()) async {
        let generation = copyGeneration
        await startupSweep?.value
        startupSweep = nil
        guard generation == copyGeneration else { return }
        var sources = knownSources
        let fresh = urls.filter { $0.isFileURL && sources.insert($0.path).inserted }
        let copies = await copyFiles(fresh, copiesFolder, now)
        guard generation == copyGeneration else {
            copies.forEach(deleteCopy)
            return
        }
        // A failed copy is only a placeholder: a re-drop of the same source
        // replaces it, and it must not deduplicate the new copy away.
        let removed = removeFailedPlaceholders(for: Set(fresh.map(\.path)))
        let succeeded = Set(copies.map { $0.source ?? $0.path })
        let failed = fresh.filter { !succeeded.contains($0.path) }
        let placeholders = failed.map { Item(path: $0.path, added: now, copyFailed: true) }
        let known = knownSources
        copies.filter { known.contains($0.source ?? $0.path) }.forEach(deleteCopy)
        insert(copies + placeholders)
        if removed { save() }
    }

    nonisolated private static func copyFiles(_ fresh: [URL], to folder: URL, now: Date) async -> [Item] {
        await Task.detached(priority: .utility) {
            fresh.compactMap { url in
                let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let destination = directory.appendingPathComponent(url.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: destination)
                    return Item(path: destination.path, added: now, source: url.path)
                } catch {
                    try? FileManager.default.removeItem(at: directory)
                    return nil
                }
            }
        }.value
    }

    /// Reads dropped files from a drag; false when it holds none.
    @discardableResult
    func accept(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        ValidationRecorder.event("drop-accepted", fields: ["store": key, "providers": String(files.count)])
        return files.loadFileURLs { [weak self] urls in
            for _ in urls { ValidationRecorder.event("drop-loaded") }
            self?.add(urls)
        }
    }

    /// Failed placeholders are not real entries; they leave a source retryable.
    private var knownSources: Set<String> {
        Set(items.filter { !$0.copyFailed }.map { $0.source ?? $0.path })
    }

    @discardableResult
    private func removeFailedPlaceholders(for paths: Set<String>) -> Bool {
        let had = items.contains { $0.copyFailed && paths.contains($0.source ?? $0.path) }
        if had {
            items.removeAll { $0.copyFailed && paths.contains($0.source ?? $0.path) }
        }
        return had
    }

    private func insert(_ new: [Item]) {
        var known = knownSources
        let fresh = new.filter { known.insert($0.source ?? $0.path).inserted }
        guard !fresh.isEmpty else { return }
        items.insert(contentsOf: fresh, at: 0)
        save()
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        deleteCopy(of: item)
        save()
    }

    /// Off the list but still on disk: the app it was dropped on may not have
    /// finished reading the file. The next launch sweeps the copy up.
    func removeAfterDrag(_ item: Item) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        copyGeneration = UUID()
        items.forEach(deleteCopy)
        items.removeAll()
        save()
    }

    /// A drag is a real delivery only for copy or move. A cancelled drag
    /// (`.none`) or an unspecified `.generic` drop keeps the slot's files.
    static func deliveryClearsSlot(_ operation: NSDragOperation) -> Bool {
        operation.contains(.copy) || operation.contains(.move)
    }

    /// With clear-after-drop on, a copy/move the app dragged out empties this
    /// slot. Cancelled or generic drags leave everything in place.
    func clearAfterDelivery(_ operation: NSDragOperation) {
        guard clearAfterDrop, Self.deliveryClearsSlot(operation) else { return }
        clear()
    }

    /// Files a "Drag all" session carries: distinct by path, still on disk,
    /// never failed-copy placeholders. Store order is kept so the drag is stable.
    func massDragURLs(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for item in items where !item.copyFailed && fileExists(item.path) && seen.insert(item.path).inserted {
            urls.append(item.url)
        }
        return urls
    }

    private func deleteCopy(of item: Item) {
        guard item.source != nil,
              let directory = Self.ownedCopyDirectory(for: item.url, in: copiesFolder) else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Persisted paths are untrusted. Only direct UUID directories we own may
    /// be removed, and neither the root nor the directory may redirect IO.
    nonisolated static func ownedCopyDirectory(for file: URL, in folder: URL) -> URL? {
        let root = folder.standardizedFileURL
        let parent = file.standardizedFileURL.deletingLastPathComponent()
        guard parent.deletingLastPathComponent() == root,
              UUID(uuidString: parent.lastPathComponent) != nil,
              (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              (try? parent.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]).isSymbolicLink) == false,
              (try? parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return parent
    }

    private func sweepOrphanedCopies() {
        let folder = copiesFolder
        let inUse = Set(items.filter { $0.source != nil }.map { $0.url.deletingLastPathComponent().lastPathComponent })
        startupSweep = Task.detached(priority: .background) {
            let existing = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for entry in existing where !inUse.contains(entry.lastPathComponent) {
                guard Self.ownedCopyDirectory(for: entry.appendingPathComponent("unused"), in: folder) != nil else { continue }
                try? FileManager.default.removeItem(at: entry)
            }
        }
    }

    func prune(now: Date = Date()) {
        let kept = items.filter { item in
            guard FileManager.default.fileExists(atPath: item.path) else { return false }
            guard let retention else { return true }
            return now.timeIntervalSince(item.added) < retention
        }
        guard kept != items else { return }
        items.filter { !kept.contains($0) }.forEach(deleteCopy)
        items = kept
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}
