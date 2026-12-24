import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

extension ShelfTrayStore {
    // MARK: - Adding files

    func add(_ urls: [URL], now: Date = Date()) {
        var plain: [URL] = []
        for url in urls {
            if Self.isDirectory(url) { addFolder(url, now: now) } else { plain.append(url) }
        }
        guard !plain.isEmpty else { return }
        addFiles(plain, now: now)
    }

    /// Files dropped onto a folder's header join that group. A directory
    /// still becomes its own folder — nesting inside another is not what a
    /// drop means. A group removed between drop and load gets loose files.
    func add(_ urls: [URL], intoFolder folderID: String, now: Date = Date()) {
        var plain: [URL] = []
        for url in urls {
            if Self.isDirectory(url) { addFolder(url, now: now) } else { plain.append(url) }
        }
        guard !plain.isEmpty else { return }
        addFiles(plain, now: now, folderID: folders.contains { $0.id == folderID } ? folderID : nil)
    }

    func addFiles(_ urls: [URL], now: Date, folderID: String? = nil, pinned: Bool = false) {
        if defaults.bool(forKey: SettingsKey.protectOriginals) {
            let generation = copyGeneration
            Task {
                guard generation == copyGeneration else { return }
                await addCopies(of: urls, now: now, folderID: folderID, pinned: pinned)
            }
        } else {
            let removed = removeFailedPlaceholders(for: Set(urls.map(\.path)))
            insert(urls.map { url in
                let mark = moveTracker.mark(url)
                return Item(path: url.path, added: now, pinned: pinned, folderID: folderID,
                            fileID: Self.fileIdentifier(for: url), bookmark: mark.bookmark, inode: mark.inode)
            })
            if removed { save() }
        }
    }

    /// Adds caller-verified files as direct, identity-tracked references.
    /// Find-in-Recent outputs use this path rather than Protect Originals:
    /// the action means the durable output file itself, and a managed copy
    /// cannot carry the output's stable file identity. Input order is kept at
    /// the front of the slot; existing entries, order, pins and folders are
    /// never rewritten.
    @discardableResult
    func addIdentityTrackedDirectFiles(_ urls: [URL], now: Date = Date(),
                                       signets: [String: DropRecipeOutputSignet] = [:]) -> [Item] {
        let removed = removeFailedPlaceholders(for: Set(urls.map(\.path)))
        let inserted = insert(urls.map { url in
            let mark = moveTracker.mark(url)
            return Item(path: url.path, added: now, fileID: Self.fileIdentifier(for: url),
                        bookmark: mark.bookmark, inode: mark.inode,
                        outputSignet: signets[url.path])
        })
        if removed && inserted.isEmpty { save() }
        return inserted
    }


    /// A directory drop registers a pinned folder and lists its settled files.
    /// The directory itself is never a tray item.
    func addFolder(_ folder: URL, now: Date) {
        let info = Self.newFolder(name: folder.lastPathComponent, path: folder.standardizedFileURL.path)
        folders.removeAll { $0.path == info.path || $0.id == info.id }
        folders.insert(info, at: 0)
        saveFolders()
        if !pinnedFolders.contains(info.path) {
            pinnedFolders.insert(info.path, at: 0)
            savePinnedFolders()
        }
        let files = Self.settledFiles(in: folder)
        guard !files.isEmpty else { return }
        addFiles(files, now: now, folderID: info.id, pinned: true)
    }


    /// Copied off the main thread: a dropped folder can be large.
    func addCopies(of urls: [URL], now: Date = Date(), folderID: String? = nil, pinned: Bool = false) async {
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
        let placeholders = failed.map { url in
            let mark = moveTracker.mark(url)
            return Item(path: url.path, added: now, copyFailed: true, pinned: pinned, folderID: folderID,
                        fileID: Self.fileIdentifier(for: url), bookmark: mark.bookmark, inode: mark.inode)
        }
        let tagged = copies.map {
            Item(id: $0.id, path: $0.path, added: $0.added, source: $0.source,
                 copyFailed: $0.copyFailed, pinned: pinned, folderID: folderID)
        }
        let known = knownSources
        copies.filter { known.contains($0.source ?? $0.path) }.forEach(deleteCopy)
        insert(tagged + placeholders)
        if removed { save() }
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
            if !urls.isEmpty { DroppyHaptics.drop() }
        }
    }

    /// The same drop aimed at a folder group: its files land inside it.
    @discardableResult
    func accept(_ providers: [NSItemProvider], intoFolder folderID: String) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        ValidationRecorder.event("drop-accepted", fields: ["store": key, "providers": String(files.count), "folder": folderID])
        return files.loadFileURLs { [weak self] urls in
            for _ in urls { ValidationRecorder.event("drop-loaded") }
            self?.add(urls, intoFolder: folderID)
            if !urls.isEmpty { DroppyHaptics.drop() }
        }
    }

    /// Failed placeholders are not real entries; they leave a source retryable.
    var knownSources: Set<String> {
        Set(items.filter { !$0.copyFailed }.map { $0.source ?? $0.path })
    }

    @discardableResult
    func removeFailedPlaceholders(for paths: Set<String>) -> Bool {
        let had = items.contains { $0.copyFailed && paths.contains($0.source ?? $0.path) }
        if had {
            items.removeAll { $0.copyFailed && paths.contains($0.source ?? $0.path) }
        }
        return had
    }

    @discardableResult
    func insert(_ new: [Item]) -> [Item] {
        var known = knownSources
        let fresh = new.filter { known.insert($0.source ?? $0.path).inserted }
        guard !fresh.isEmpty else { return [] }
        items.insert(contentsOf: fresh, at: 0)
        save()
        return fresh
    }

}
