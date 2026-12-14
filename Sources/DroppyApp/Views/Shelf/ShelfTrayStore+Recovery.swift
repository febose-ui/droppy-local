import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

extension ShelfTrayStore {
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
        clear(deleteCopies: true)
    }

    /// `deleteCopies: false` keeps private copies on disk for the receiving
    /// app to read; the next launch's orphan sweep reclaims them.
    func clear(deleteCopies: Bool) {
        copyGeneration = UUID()
        clearUndoTimer?.invalidate()
        clearUndoItems = items
        clearUndoFolders = folders
        canUndoClear = deleteCopies && !items.isEmpty
        if deleteCopies, !canUndoClear { items.forEach(deleteCopy) }
        items.removeAll()
        save()
        guard canUndoClear else { return }
        let timer = Timer(timeInterval: 20, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.expireClearUndo() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.tray.clear-undo")
        clearUndoTimer = timer
    }

    /// Restores the last manual clear. Private copies were deliberately left
    /// in place for this window; files added after the clear are kept too.
    func undoClear() {
        guard canUndoClear else { return }
        let restoredIDs = Set(clearUndoItems.map(\.id))
        items = clearUndoItems + items.filter { !restoredIDs.contains($0.id) }
        folders = clearUndoFolders
        clearUndoItems = []
        clearUndoFolders = []
        canUndoClear = false
        clearUndoTimer?.invalidate()
        clearUndoTimer = nil
        save()
    }

    func expireClearUndo() {
        let current = Set(items.map(\.id))
        clearUndoItems.filter { !current.contains($0.id) }.forEach(deleteCopy)
        clearUndoItems = []
        clearUndoFolders = []
        canUndoClear = false
        clearUndoTimer = nil
    }

    /// A drag is a real delivery only for copy or move. A cancelled drag
    /// (`.none`) or an unspecified `.generic` drop keeps the slot's files.
    static func deliveryClearsSlot(_ operation: NSDragOperation) -> Bool {
        operation.contains(.copy) || operation.contains(.move)
    }

    /// With clear-after-drop on, a copy/move the app dragged out empties this
    /// slot. Cancelled or generic drags leave everything in place. The private
    /// copies stay on disk: the destination may not have read them yet, and
    /// the next launch's orphan sweep deletes them instead.
    func clearAfterDelivery(_ operation: NSDragOperation) {
        guard clearAfterDrop, Self.deliveryClearsSlot(operation) else { return }
        clear(deleteCopies: false)
    }

    /// Manual recovery for a pinned direct reference whose file was moved
    /// out of its recorded folder: the automatic relink only scans the
    /// original parent, so a cross-folder move leaves the entry missing
    /// until the user points at the file with Locate File. Only pinned
    /// direct references qualify — unpinned missing entries are pruned and
    /// managed private copies are never repointed.
    func canRelink(_ item: Item, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        item.pinned && item.isDirectReference && item.isMissing(fileExists: fileExists)
    }

    /// Why a Locate File pick was refused. The tile maps each case to
    /// actionable localized feedback; the row itself is never touched.
    enum RelinkResult: Equatable {
        case linked
        /// Not pinned, not a direct reference, or no longer missing.
        case notEligible
        /// The picked file vanished between picking and linking.
        case vanished
        /// A directory or a path inside the managed copies folder.
        case notAFile
        /// The recorded file identity does not match the pick.
        case wrongFile
        /// The path or identity is already held by another entry.
        case alreadyInTray
        case unreadable
        case saveFailed
    }

    /// Repoints a missing pinned entry at a user-picked file, in place:
    /// id, pin, order, added date and folder membership are untouched and
    /// nothing is copied, moved or deleted.
    @discardableResult
    func relink(id: UUID, to url: URL) -> RelinkResult {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return .notEligible }
        let item = items[index]
        guard canRelink(item) else { return .notEligible }
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host) else { return .notAFile }
        let target = url.standardizedFileURL
        let path = target.path
        guard FileManager.default.fileExists(atPath: path) else { return .vanished }
        guard !isInsideCopiesFolder(target),
              (try? target.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { return .notAFile }
        guard FileManager.default.isReadableFile(atPath: path) else { return .unreadable }
        // A recorded identity must match: a Finder move keeps the file ID,
        // a different file does not. Entries saved before fileID existed
        // cannot be verified and take the user's explicit choice — every
        // other guard still applies, and the identity is filled in below.
        if let fileID = item.fileID, FileIdentity.matches(fileID, target) != true {
            ValidationRecorder.event("tray-relink-rejected", fields: ["reason": "identity"])
            return .wrongFile
        }
        let targetID = Self.fileIdentifier(for: target)
        let realPath = target.resolvingSymlinksInPath().path
        func holdsTarget(_ other: Item) -> Bool {
            let original = URL(fileURLWithPath: other.source ?? other.path)
            if original.resolvingSymlinksInPath().path == realPath { return true }
            return other.isDirectReference && targetID != nil && other.fileID == targetID
        }
        let sameSlot = items.contains { $0.id != item.id && holdsTarget($0) }
        let otherSlots = (0..<BasketSlots.maximum).map(BasketSlots.storeKey(forSlot:))
        let otherSlot = otherSlots.contains(key) && otherSlots.contains { slotKey in
            guard slotKey != key,
                  let data = defaults.data(forKey: slotKey),
                  let parked = try? JSONDecoder().decode([Item].self, from: data) else { return false }
            return parked.contains(where: holdsTarget)
        }
        guard !sameSlot, !otherSlot else { return .alreadyInTray }

        let mark = moveTracker.mark(target)
        // Creating a bookmark reads the selected path again. If it moved or
        // acquired a different file during that read, leave the original row intact.
        guard FileManager.default.fileExists(atPath: path) else { return .vanished }
        if let targetID, FileIdentity.matches(targetID, target) != true { return .wrongFile }
        var updated = items
        updated[index].path = path
        updated[index].fileID = targetID ?? item.fileID
        updated[index].bookmark = mark.bookmark
        updated[index].inode = mark.inode
        updated[index].copyFailed = false
        guard let data = try? JSONEncoder().encode(updated) else { return .saveFailed }
        let original = defaults.data(forKey: key)
        defaults.set(data, forKey: key)
        guard defaults.data(forKey: key) == data else { return .saveFailed }
        guard FileManager.default.fileExists(atPath: path) else {
            defaults.set(original, forKey: key)
            return defaults.data(forKey: key) == original ? .vanished : .saveFailed
        }
        if let targetID, FileIdentity.matches(targetID, target) != true {
            defaults.set(original, forKey: key)
            return defaults.data(forKey: key) == original ? .wrongFile : .saveFailed
        }
        items = updated
        ValidationRecorder.event("tray-relinked")
        return .linked
    }

    func isInsideCopiesFolder(_ url: URL) -> Bool {
        let roots = [copiesFolder.standardizedFileURL.path,
                     copiesFolder.resolvingSymlinksInPath().standardizedFileURL.path]
        let paths = [url.standardizedFileURL.path,
                     url.resolvingSymlinksInPath().standardizedFileURL.path]
        return roots.contains { root in
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return paths.contains { $0.hasPrefix(prefix) }
        }
    }

    /// Files a "Drag all" session carries: distinct by path, still on disk,
    /// never failed-copy placeholders. Store order is kept so the drag is stable.
    func massDragURLs(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for item in items where !item.copyFailed && !item.isMissing(fileExists: fileExists) && seen.insert(item.path).inserted {
            urls.append(item.url)
        }
        return urls
    }

    func deleteCopy(of item: Item) {
        guard item.source != nil,
              let directory = Self.ownedCopyDirectory(for: item.url, in: copiesFolder) else { return }
        try? FileManager.default.removeItem(at: directory)
    }


    /// Store the move-tracking marks for the file now at `url`.
    func track(_ index: Int, at url: URL) {
        let mark = moveTracker.mark(url)
        items[index].bookmark = mark.bookmark ?? items[index].bookmark
        items[index].inode = mark.inode ?? items[index].inode
    }

    /// Action-time recovery for one entry: a direct reference whose file
    /// was renamed or moved is repointed now, identity-verified, instead of
    /// waiting for the next launch's prune. Id, pin, order, folder and
    /// added date are untouched. Returns true when the entry moved.
    @discardableResult
    func recoverMovedFile(id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let item = items[index]
        guard item.isDirectReference, !item.copyFailed, item.fileID != nil, item.isMissing() else { return false }
        let occupied = Set(items.lazy.filter { $0.id != id && FileManager.default.fileExists(atPath: $0.path) }.map(\.path))
        guard let found = Self.relocatedPath(for: item, occupiedPaths: occupied) else { return false }
        items[index].path = found
        track(index, at: URL(fileURLWithPath: found))
        ValidationRecorder.event("tray-relocated")
        save()
        return true
    }


    func waitForStartupSweep() async {
        await startupSweep?.value
    }

    func sweepOrphanedCopies() {
        let folder = copiesFolder
        let managed = items.filter { $0.source != nil }.map { $0.url.deletingLastPathComponent().lastPathComponent }
        let prepared = items.compactMap { $0.preparedCopy?.directory }
        let inUse = Set(managed + prepared)
        let launchedAt = Date()
        // Startup janitorial sweep is stored in `startupSweep`, test-awaitable, and deliberately independent of view lifetime so orphaned protected copies cannot accumulate.
        startupSweep = Task.detached(priority: .background) {
            // Names, not URLs: contentsOfDirectory may hand back entries that
            // resolve through symlinks, so each sweep target is rebuilt under
            // the configured folder before `ownedCopyDirectory` checks it.
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where !inUse.contains(name) {
                let entry = folder.appendingPathComponent(name, isDirectory: true)
                guard Self.ownedCopyDirectory(for: entry.appendingPathComponent("unused"), in: folder) != nil else { continue }
                // Skip directories created after init so a delayed sweep never races a newer copy.
                if let attrs = try? FileManager.default.attributesOfItem(atPath: entry.path),
                   let modified = attrs[.modificationDate] as? Date,
                   modified > launchedAt {
                    continue
                }
                try? FileManager.default.removeItem(at: entry)
            }
        }
    }

    // MARK: - Pins and folders

}
