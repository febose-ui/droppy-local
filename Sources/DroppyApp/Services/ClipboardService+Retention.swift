import AppKit
import CoreFoundation
import Darwin
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    /// Drops clips older than the Settings window's "Keep entries for". Pinned
    /// clips always stay.
    func pruneExpired(now: Date = Date()) {
        let age: TimeInterval
        switch defaults.string(forKey: SettingsKey.keepEntriesFor) {
        case "1 day": age = 86400
        case "1 week": age = 7 * 86400
        case "1 month": age = 30 * 86400
        default: return
        }
        // Fast-path reject before allocating a full `kept` array when nothing
        // has expired (the common case on every capture and display pass).
        guard items.contains(where: { !$0.isPinned && now.timeIntervalSince($0.date) >= age }) else { return }
        var kept: [ClipboardItem] = []
        kept.reserveCapacity(items.count)
        var dropped: [ClipboardItem] = []
        for item in items {
            if item.isPinned || now.timeIntervalSince(item.date) < age {
                kept.append(item)
            } else {
                dropped.append(item)
            }
        }
        guard !dropped.isEmpty else { return }
        dropped.forEach(deleteOwnImage)
        items = kept
        saveItems()
    }

    /// Called when the history is read for display. Age-based retention can
    /// elapse during a long idle with no copy, so prune here rather than leaving
    /// expired clips visible until the next pasteboard change. The check itself
    /// is cheap; the actual prune hops back to this actor on the next turn so it
    /// never mutates `@Published` state in the middle of a SwiftUI body.
    func pruneExpiredForDisplay(now: Date = Date()) {
        guard now.timeIntervalSince(lastRetentionDisplayCheck) >= Self.retentionDisplayCheckInterval else { return }
        lastRetentionDisplayCheck = now
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pruneExpired(now: now)
            // The size cap rides the same rate-limited display pass — no new
            // timer, and it never mutates @Published inside a SwiftUI body.
            // It must keep the capture path's newcomer protection: the most
            // recent clip is never evicted here, even when it alone is larger
            // than the cap. Without this, opening Clips immediately deleted the
            // oversized clip `recordCapture` had deliberately just kept.
            self.enforceSizeCap(protecting: Self.newestIDs(self.items))
        }
    }

    /// The newest arrival(s) at display time — the equivalent of the newcomer
    /// a capture or import protects. Every clip in an imported batch shares a
    /// date, so protect all of them, not just whichever happens to sort first.
    static func newestIDs(_ items: [ClipboardItem]) -> Set<UUID> {
        guard let newest = items.map(\.date).max() else { return [] }
        return Set(items.filter { $0.date == newest }.map(\.id))
    }

    /// The Settings window's limit, or the built-in default when unset.
    var historyLimit: Int {
        if defaults.bool(forKey: SettingsKey.noEntryLimit) { return Self.absoluteMaximumItems }
        let stored = defaults.integer(forKey: SettingsKey.historyLimit)
        return min(stored > 0 ? stored : Self.maximumItems, Self.absoluteMaximumItems)
    }

    /// Caps history length without ever dropping a pinned clip or a batch that
    /// has just been added. Imports are appended behind the current history, so
    /// they sit at the tail — exactly where this trims. Without `protecting`, a
    /// full history discarded the whole import (including a sync merge) as soon
    /// as it arrived, while the older clips it was meant to replace stayed.
    func trim(protecting: Set<UUID> = []) {
        // Evict oldest-first by capture date (earliest array offset breaks
        // ties) without mutating pinned clips or the newly arrived batch.
        let excess = items.count - historyLimit
        guard excess > 0 else { return }
        if excess == 1 {
            var oldestIndex: Int?
            for index in items.indices {
                let item = items[index]
                guard !item.isPinned && !protecting.contains(item.id) else { continue }
                if let best = oldestIndex {
                    if item.date < items[best].date { oldestIndex = index }
                } else {
                    oldestIndex = index
                }
            }
            if let victimIndex = oldestIndex {
                deleteOwnImage(items.remove(at: victimIndex))
            }
            return
        }
        let candidates = items.enumerated()
            .filter { !$0.element.isPinned && !protecting.contains($0.element.id) }
            .sorted { lhs, rhs in
                lhs.element.date == rhs.element.date ? lhs.offset < rhs.offset : lhs.element.date < rhs.element.date
            }
        let dropCount = min(excess, candidates.count)
        guard dropCount > 0 else { return }
        var evictedIDs: Set<UUID> = []
        evictedIDs.reserveCapacity(dropCount)
        for idx in 0..<dropCount {
            let victim = candidates[idx].element
            deleteOwnImage(victim)
            evictedIDs.insert(victim.id)
        }
        items.removeAll { evictedIDs.contains($0.id) }
    }

    /// The size cap in whole MB the Settings row stores, or the built-in
    /// default when unset. 0 means the cap is off. Kept internal so tests can
    /// assert the value this service actually reads.
    var sizeCapMB: Int {
        let raw = defaults.object(forKey: Self.sizeCapKey)
        let mb: Int
        if raw == nil { mb = Self.defaultSizeCapMB }
        else if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { mb = number.intValue }
        else { mb = Self.defaultSizeCapMB }
        return max(0, mb)
    }

    var sizeCapBytes: Int64? {
        let mb = sizeCapMB
        let effective = mb > 0 ? min(mb, Self.absoluteMaximumSizeCapMB) : Self.absoluteMaximumSizeCapMB
        return Int64(effective) * 1024 * 1024
    }

    /// The URL of an image file this service wrote into ClipImages. A clip of
    /// the user's own file (an added/dropped image) is never "ours" and its
    /// bytes are not part of our footprint, so the guard matches `deleteOwnImage`.
    func ownImageURL(_ item: ClipboardItem) -> URL? {
        guard item.detail == Self.copiedImageDetail else { return nil }
        let url = URL(fileURLWithPath: item.text)
        guard url.deletingLastPathComponent().standardizedFileURL == standardizedImagesFolderURL else { return nil }
        return url
    }

    /// Stored bytes for one clip: every persisted string payload plus the
    /// cached image file when it has one. Rich text and preview data are
    /// base64 in memory and in the saved history JSON, so counting only the
    /// plain-text fallback let a long session multiply its real footprint
    /// while appearing to fit the cap. A missing image file counts as 0.
    func storedFootprint(_ item: ClipboardItem) -> Int64 {
        var bytes = Int64(item.text.utf8.count)
        if let detail = item.detail { bytes += Int64(detail.utf8.count) }
        if let preview = item.previewBase64 { bytes += Int64(preview.utf8.count) }
        if let rtf = item.richRTFBase64 { bytes += Int64(rtf.utf8.count) }
        if let source = item.sourceBundleID { bytes += Int64(source.utf8.count) }
        if let tag = item.tag { bytes += Int64(tag.utf8.count) }
        if let filePaths = item.filePaths {
            for payload in filePaths { bytes += Int64(payload.utf8.count) }
        }
        if let fileIDs = item.fileIDs {
            for payload in fileIDs { bytes += Int64(payload.utf8.count) }
        }
        if let url = ownImageURL(item) {
            var info = stat()
            if stat(url.path, &info) == 0, info.st_size > 0 {
                bytes += Int64(info.st_size)
            }
        }
        return bytes
    }

    /// Evicts the oldest unpinned clips until the stored footprint fits the
    /// cap. `protecting` is the clip just captured: its own arrival must never
    /// evict it, even if it alone is larger than the cap. The age retention and
    /// the entry-count limit stay independent — this only looks at bytes.
    func enforceSizeCap(protecting: Set<UUID> = [], saveOnEvict: Bool = true) {
        guard let capBytes = sizeCapBytes else { return }
        // Fast pass: sum footprints with zero heap allocations. Only allocate
        // and sort eviction candidates in the rare case the cap is exceeded.
        var total: Int64 = 0
        for item in items {
            total += storedFootprint(item)
        }
        guard total > capBytes else { return }

        var evictable: [(offset: Int, item: ClipboardItem, footprint: Int64)] = []
        evictable.reserveCapacity(items.count)
        for (offset, item) in items.enumerated() where !item.isPinned && !protecting.contains(item.id) {
            evictable.append((offset, item, storedFootprint(item)))
        }
        guard !evictable.isEmpty else { return }

        // Oldest first by capture date; the original index breaks ties so the
        // order is deterministic. Pinned clips and the protected newcomer(s)
        // are exempt and are never even considered.
        evictable.sort { lhs, rhs in
            lhs.item.date == rhs.item.date ? lhs.offset < rhs.offset : lhs.item.date < rhs.item.date
        }

        var evictedIDs: Set<UUID> = []
        for entry in evictable {
            guard total > capBytes else { break }
            total -= entry.footprint
            deleteOwnImage(entry.item) // cached image goes with its clip
            evictedIDs.insert(entry.item.id)
        }
        guard !evictedIDs.isEmpty else { return }
        items.removeAll { evictedIDs.contains($0.id) }
        if saveOnEvict { saveItems() }
    }

    public func toggleStar(_ item: ClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isStarred.toggle()
        saveItems()
    }

    public func togglePin(_ item: ClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isPinned.toggle()
        saveItems()
    }

    public func removeItem(_ item: ClipboardItem) {
        if pendingCaptures > 0 { pendingRemovals.append(PendingRemoval(text: item.text, type: item.type, filePaths: item.filePaths, date: Date())) }
        items.removeAll { $0.id == item.id }
        deleteOwnImage(item)
        let paths = Set(item.fileURLs.map(\.path))
        if !paths.isEmpty { Task { await ClipThumbnailStore.shared.forget(paths: paths) } }
        saveItems()
    }

    /// Clears history but keeps pinned clips. For a short window the removed
    /// entries can be restored; their owned images are deleted only after that
    /// window expires, not at the moment the list disappears.
    public func clearAll() {
        captureGeneration &+= 1
        pendingRemovals.removeAll()
        clearUndoTimer?.invalidate()
        clearUndoSnapshot = items
        canUndoClear = items.contains { !$0.isPinned }
        let removedPaths = Set(items.filter { !$0.isPinned }.flatMap { $0.fileURLs.map(\.path) })
        items.removeAll { !$0.isPinned }
        if !removedPaths.isEmpty { Task { await ClipThumbnailStore.shared.forget(paths: removedPaths) } }
        saveItems()
        guard canUndoClear else { return }
        let timer = Timer(timeInterval: 20, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.expireClearUndo() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.clipboard.clear-undo")
        clearUndoTimer = timer
    }

    /// Restores the last cleared history. Clips added after the clear stay in
    /// front of the restored snapshot rather than being lost.
    public func undoClear() {
        guard canUndoClear else { return }
        let oldIDs = Set(clearUndoSnapshot.map(\.id))
        let additions = items.filter { !oldIDs.contains($0.id) }
        items = additions + clearUndoSnapshot
        clearUndoSnapshot = []
        canUndoClear = false
        clearUndoTimer?.invalidate()
        clearUndoTimer = nil
        saveItems()
    }

    func expireClearUndo() {
        let current = Set(items.map(\.id))
        clearUndoSnapshot.filter { !current.contains($0.id) }.forEach(deleteOwnImage)
        clearUndoSnapshot = []
        canUndoClear = false
        clearUndoTimer = nil
        sweepImages()
    }

    /// False when nothing was written: a file clip that isn't verified.
    @discardableResult
    public func copyToClipboard(_ item: ClipboardItem) -> Bool {
        // A missing group member must not silently replace the clipboard with
        // a subset of the original copy, and a file clip with a recorded
        // identity never puts a replacement (or its path) there instead.
        if item.fileURLs.count > 1 || item.fileIDs != nil, isMissing(item) { return false }
        pasteboard.clearContents()
        let isFile = item.type == .files || item.type == .images
        if item.fileURLs.count > 1 {
            pasteboard.writeObjects(item.fileURLs as [NSURL])
        } else if isFile, FileManager.default.fileExists(atPath: item.text) {
            let url = URL(fileURLWithPath: item.text)
            if item.type == .images, let image = NSImage(contentsOf: url) {
                pasteboard.writeObjects([url as NSURL, image])
            } else {
                pasteboard.writeObjects([url as NSURL])
            }
        } else if let rich = RichTextClipboard.attributedString(fromRTFBase64: item.richRTFBase64),
                  let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length),
                                           documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            // Formatting survives, and the plain text is written too so other
            // apps still get a useful fallback.
            pasteboard.setData(rtf, forType: .rtf)
            pasteboard.setString(item.text, forType: .string)
        } else {
            pasteboard.setString(item.text, forType: .string)
        }
        lastChangeCount = pasteboard.changeCount
        // Copying again moves the clip to the top, like a fresh copy would.
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items.insert(touched(items.remove(at: index)), at: 0)
            saveItems()
        }
        return true
    }

    func touched(_ item: ClipboardItem, date: Date = Date()) -> ClipboardItem {
        ClipboardItem(id: item.id, type: item.type, text: item.text, detail: item.detail,
                      date: date, isStarred: item.isStarred, isPinned: item.isPinned,
                      previewBase64: item.previewBase64, richRTFBase64: item.richRTFBase64,
                      sourceBundleID: item.sourceBundleID, tag: item.tag, filePaths: item.filePaths,
                      fileIDs: item.fileIDs)
    }

    /// The item with the identities of its latest capture.
    static func with(_ fileIDs: [String]?, _ item: ClipboardItem) -> ClipboardItem {
        ClipboardItem(id: item.id, type: item.type, text: item.text, detail: item.detail,
                      date: item.date, isStarred: item.isStarred, isPinned: item.isPinned,
                      previewBase64: item.previewBase64, richRTFBase64: item.richRTFBase64,
                      sourceBundleID: item.sourceBundleID, tag: item.tag, filePaths: item.filePaths,
                      fileIDs: fileIDs)
    }

    /// Only files this service wrote; a clip of the user's own file is theirs.
    func deleteOwnImage(_ item: ClipboardItem) {
        guard ownImageURL(item) != nil else { return }
        try? FileManager.default.removeItem(atPath: item.text)
    }

    func sweepImages() {
        let folder = imagesFolder
        let inUse = Set(items.map(\.text))
        let reader = captureReader
        let generation = captureGeneration
        imageSweep = Task { await reader.sweep(folder: folder, inUse: inUse, generation: generation) }
    }

    /// Copies made in an app on the Clipboard pane's Excluded apps list.
}
