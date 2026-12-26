import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

extension ShelfTrayStore {
    nonisolated static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? url.hasDirectoryPath
    }

    /// Hidden names and downloads still in progress stay out, with the same
    /// suffix filter the tracked-folder watcher uses.
    static func settledFiles(in folder: URL) -> [URL] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") && TrackedFolders.isSettled($0) }
        return names.sorted().map { folder.appendingPathComponent($0) }.filter { !isDirectory($0) }
    }

    nonisolated static func copyFiles(_ fresh: [URL], to folder: URL, now: Date) async -> [Item] {
        await StructuredOffMain.immediate(priority: .utility) {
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
        }
    }

    /// The file's identity (`FileIdentity`): stable across renames and
    /// moves on the volume, restarts and remounts. Nil when the file can't
    /// be stat'd (already gone, no access).
    nonisolated static func fileIdentifier(for url: URL) -> String? {
        FileIdentity.current(for: url)
    }

    /// The identity entries recorded before `FileIdentity` v2. Its volume
    /// half changes on every mount; kept for tests of saved entries.
    nonisolated static func legacyResourceIdentifier(for url: URL) -> String? {
        FileIdentity.legacy(for: url)
    }

    /// A bookmark to the file, as Finder aliases use. Nil when the file
    /// can't be bookmarked (gone, no access).
    nonisolated static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    nonisolated static func inode(for url: URL) -> UInt64? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return UInt64(info.st_ino)
    }

    /// Where an inode lives now on the volume that holds `path` (or its
    /// nearest existing ancestor). `fsgetpath` maps volume + inode to a path
    /// without opening the file, so no folder-access prompt is involved.
    nonisolated static func currentPath(ofInode inode: UInt64, onVolumeOf path: String) -> String? {
        var probe = URL(fileURLWithPath: path).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: probe.path), probe.path != "/" {
            probe.deleteLastPathComponent()
        }
        var volume = statfs()
        guard statfs(probe.path, &volume) == 0 else { return nil }
        var fsid = volume.f_fsid
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fsgetpath(&buffer, buffer.count, &fsid, inode) >= 0 else { return nil }
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    /// Where a renamed or moved file lives now. A rename is found by
    /// scanning the recorded parent directory; a move to another folder on
    /// the same volume by resolving the entry's bookmark, and — when that
    /// lands on a different file now at the old path — by the recorded
    /// inode. Every candidate must carry the recorded identity, must not be
    /// the entry's own path or one another entry already holds (compared
    /// after resolving symlinks, since lookups return /private/var forms),
    /// and must not be a folder. A file in a Trash is never reclaimed
    /// automatically: putting it there was a decision, and Locate File can
    /// still bring a pinned entry back.
    nonisolated static func relocatedPath(for item: Item, occupiedPaths: Set<String>) -> String? {
        guard let fileID = item.fileID else { return nil }
        func real(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        let own = real(item.path)
        let taken = Set(occupiedPaths.map(real))
        func accepts(_ candidate: URL) -> Bool {
            let path = real(candidate.standardizedFileURL.path)
            return path != own && !taken.contains(path) && !isInTrash(path)
                && !isDirectory(candidate) && FileIdentity.matches(fileID, URL(fileURLWithPath: path)) == true
        }
        let parent = URL(fileURLWithPath: item.path).deletingLastPathComponent()
        if let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) {
            for name in names {
                let candidate = parent.appendingPathComponent(name)
                if accepts(candidate) { return candidate.path }
            }
        }
        if let bookmark = item.bookmark {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                       relativeTo: nil, bookmarkDataIsStale: &stale),
               resolved.isFileURL, accepts(resolved) {
                return resolved.standardizedFileURL.path
            }
        }
        if let inode = item.inode, let found = currentPath(ofInode: inode, onVolumeOf: item.path),
           accepts(URL(fileURLWithPath: found)) {
            return found
        }
        return nil
    }

    /// Inside a user or volume Trash folder.
    nonisolated static func isInTrash(_ path: String) -> Bool {
        let components = URL(fileURLWithPath: path).pathComponents
        return components.contains(".Trash") || components.contains(".Trashes")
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
}
