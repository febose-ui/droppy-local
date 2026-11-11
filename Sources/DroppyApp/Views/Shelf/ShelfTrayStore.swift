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

        var url: URL { URL(fileURLWithPath: path) }
        var name: String { url.lastPathComponent }
    }

    static let shared = ShelfTrayStore()

    @Published private(set) var items: [Item] = []

    private let defaults: UserDefaults
    private let key: String
    static let retentionKey = "settings.shelf.retention"

    private var startupSweep: Task<Void, Never>?
    private let copiesFolder: URL

    init(defaults: UserDefaults = .standard, copiesFolder: URL? = nil, key: String = "shelf.tray.v1", copiesFolderName: String = "TrayCopies") {
        self.defaults = defaults
        self.key = key
        self.copiesFolder = copiesFolder ?? Self.defaultCopiesFolder(for: defaults, named: copiesFolderName)
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([Item].self, from: data) {
            items = saved
        }
        prune()
        sweepOrphanedCopies()
    }

    /// Keyed like the preferences that list the copies. Launch sweeps anything
    /// unlisted, so a test run must never share a folder with the app.
    private static func defaultCopiesFolder(for defaults: UserDefaults, named name: String) -> URL {
        guard defaults === UserDefaults.standard else {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("DroppyTrayCopies-\(UUID().uuidString)", isDirectory: true)
        }
        return FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
            Task { await addCopies(of: urls, now: now) }
        } else {
            insert(urls.map { Item(path: $0.path, added: now) })
        }
    }

    /// Copied off the main thread: a dropped folder can be large.
    func addCopies(of urls: [URL], now: Date = Date()) async {
        await startupSweep?.value
        startupSweep = nil
        var sources = knownSources
        let fresh = urls.filter { $0.isFileURL && sources.insert($0.path).inserted }
        let folder = copiesFolder
        let copies: [Item] = await Task.detached(priority: .utility) {
            fresh.compactMap { url in
                let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let destination = directory.appendingPathComponent(url.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: destination)
                    return Item(path: destination.path, added: now, source: url.path)
                } catch {
                    return nil
                }
            }
        }.value
        insert(copies)
    }

    /// Reads dropped files from a drag; false when it holds none.
    @discardableResult
    func accept(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        ValidationRecorder.event("drop-accepted", fields: ["store": key, "providers": String(files.count)])
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                ValidationRecorder.event("drop-loaded")
                Task { @MainActor in self?.add([url]) }
            }
        }
        return true
    }

    private var knownSources: Set<String> {
        Set(items.map { $0.source ?? $0.path })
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
        items.forEach(deleteCopy)
        items.removeAll()
        save()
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
