import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

extension ShelfTrayStore {
    func togglePin(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pinned.toggle()
        save()
    }

    func togglePinnedFolder(_ path: String) {
        let root = URL(fileURLWithPath: path).standardizedFileURL.path
        if let index = pinnedFolders.firstIndex(of: root) { pinnedFolders.remove(at: index) }
        else { pinnedFolders.insert(root, at: 0) }
        savePinnedFolders()
    }

    func isUnderPinnedFolder(_ path: String) -> Bool {
        let file = URL(fileURLWithPath: path).standardizedFileURL.path
        return pinnedFolders.contains { root in
            let folder = URL(fileURLWithPath: root).standardizedFileURL.path
            return file.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
        }
    }


    func gather(ids: Set<String>, into result: inout [Item]) {
        Self.gather(ids: ids, from: items, into: &result)
    }


    func items(inFolder id: String) -> [Item] { Self.members(inFolder: id, from: items) }


    func removeFolder(_ id: String) {
        var currentFolders = folders
        var currentItems = items
        let removed = Self.removeFolder(id, folders: &currentFolders, from: &currentItems)
        removed.forEach(deleteCopy)
        folders = currentFolders
        items = currentItems
        save()
        saveFolders()
    }


    func prune(now: Date = Date()) {
        var relinked = false
        // Only paths that resolve to a real file block a candidate: a stale
        // recorded path must not stop the file that actually lives there
        // from being claimed.
        var occupied = Set(items.lazy.filter {
            FileManager.default.fileExists(atPath: $0.path)
        }.map(\.path))
        for index in items.indices where items[index].fileID != nil {
            let item = items[index]
            let pathGone = !FileManager.default.fileExists(atPath: item.path)
            // Path replacement: the recorded path still resolves, but the
            // occupant is not the recorded file. Every direct reference with
            // a recorded identity is verified this way, pinned or not;
            // managed copies keep the path-existence policy.
            let replaced = !pathGone && item.isDirectReference
                && item.fileID.flatMap { FileIdentity.matches($0, item.url) } != true
            guard pathGone || replaced else { continue }
            guard let found = Self.relocatedPath(for: item, occupiedPaths: occupied) else { continue }
            occupied.remove(items[index].path)
            occupied.insert(found)
            items[index].path = found
            track(index, at: URL(fileURLWithPath: found))
            relinked = true
        }
        // Entries saved before moves were tracked get their marks from their
        // verified file, so a later move can be followed too, and an identity
        // in the older per-mount form is rewritten in the stable one. Never
        // from a replacement.
        for index in items.indices where items[index].isDirectReference && !items[index].copyFailed {
            let item = items[index]
            guard let fileID = item.fileID,
                  item.bookmark == nil || item.inode == nil || FileIdentity.isLegacy(fileID),
                  FileIdentity.matches(fileID, item.url) == true else { continue }
            if FileIdentity.isLegacy(fileID), let current = Self.fileIdentifier(for: item.url),
               !FileIdentity.isLegacy(current) {
                items[index].fileID = current
                relinked = true
            }
            guard item.bookmark == nil || item.inode == nil else { continue }
            let before = (item.bookmark, item.inode)
            track(index, at: item.url)
            if items[index].bookmark != before.0 || items[index].inode != before.1 { relinked = true }
        }
        if relinked { save() }
        let kept = items.filter { item in
            // A different file at the recorded path doesn't remove the row:
            // an editor's safe-save also gives a document a new identity, so
            // a launch can't tell a replacement from an edit. The row stays,
            // marked missing so open/drag/Quick Look/Share refuse it, and
            // leaves by the usual retention below.
            guard FileManager.default.fileExists(atPath: item.path) else {
                // A pinned direct reference stays, marked missing, until
                // Locate File reconnects it or the user removes it.
                // Unpinned entries and managed copies still leave.
                return item.pinned && item.isDirectReference
            }
            // Pinned files and files inside a pinned folder outlive retention,
            // and their private copies are left on disk as well.
            if item.pinned || isUnderPinnedFolder(item.path) { return true }
            guard let retention else { return true }
            return now.timeIntervalSince(item.added) < retention
        }
        guard kept != items else { return }
        items.filter { !kept.contains($0) }.forEach(deleteCopy)
        items = kept
        save()
    }

    func save() {
        persist(items, forKey: key)
    }

    func saveFolders() {
        persist(folders, forKey: foldersKey)
    }

    func savePinnedFolders() {
        persist(pinnedFolders, forKey: pinnedFoldersKey)
    }

    func persist(_ value: some Encodable, forKey ownKey: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: ownKey)
    }

}
