import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return SettingsKey.bundleIDs(SettingsKey.excludedApps, defaults: defaults).contains(bundleID)
    }

    func checkPasteboard() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard !isPaused else { return }
        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard !isExcluded(source) else { return }
        pruneExpired()
        var skip = Set(Self.transientTypes.map(\.rawValue))
        if defaults.object(forKey: SettingsKey.clipboardSkipPasswords) as? Bool ?? true {
            skip.formUnion(Self.passwordTypes.map(\.rawValue))
        }
        let reader = captureReader
        let name = pasteboard.name.rawValue
        let folder = imagesFolder
        let generation = captureGeneration
        let date = Date()
        let sweep = imageSweep
        pendingCaptures += 1
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.pendingCaptures -= 1
                if self.pendingCaptures == 0, !self.pendingRemovals.isEmpty {
                    self.pendingRemovals.removeAll()
                    self.sweepImages()
                }
            }
            await sweep?.value
            guard self.captureGeneration == generation else { return }
            let captured = await reader.read(name: name, expectedCount: count, skipping: skip, folder: folder, generation: generation)
            guard self.captureGeneration == generation, let captured else { return }
            guard !self.pendingRemovals.contains(where: {
                $0.text == captured.text && $0.type == captured.type && $0.filePaths == captured.filePaths && date <= $0.date
            }) else { return }
            self.recordCapture(ClipboardItem(type: captured.type, text: captured.text, detail: captured.detail,
                                      date: date, richRTFBase64: captured.rtfData?.base64EncodedString(),
                                      sourceBundleID: source, filePaths: captured.filePaths,
                                      fileIDs: captured.fileIDs))
        }
    }

    func recordCapture(_ newItem: ClipboardItem) {
        let protectedID: UUID
        var next = items
        if let existingIdx = next.firstIndex(where: { $0.hasSameContent(as: newItem) }) {
            // "Reject duplicates" leaves the saved entry where it is, but a
            // fresh copy of a file says which file the path holds now.
            if defaults.bool(forKey: SettingsKey.rejectDuplicates) {
                if next[existingIdx].fileIDs != newItem.fileIDs {
                    next[existingIdx] = Self.with(newItem.fileIDs, next[existingIdx])
                    items = next
                    saveItems()
                }
                return
            }
            let previous = next.remove(at: existingIdx)
            var again = Self.with(newItem.fileIDs, touched(previous, date: max(previous.date, newItem.date)))
            if defaults.bool(forKey: SettingsKey.clipboardCopyFavorite) { again.isStarred = true }
            next.insert(again, at: 0)
            protectedID = again.id
        } else {
            next.insert(newItem, at: 0)
            protectedID = newItem.id
        }
        // Only run O(N log N) sort if dates are actually out of descending order
        // (common captures insert the newest item at index 0).
        var isDescending = true
        if next.count > 1 {
            for idx in 1..<next.count {
                if next[idx - 1].date < next[idx].date {
                    isDescending = false
                    break
                }
            }
        }
        if !isDescending {
            next.sort { $0.date > $1.date }
        }
        items = next
        trim()
        enforceSizeCap(protecting: [protectedID], saveOnEvict: false)
        saveItems()
    }

    /// Re-reads persisted history after the owner repairs or restores the
    /// Keychain key. The encrypted bytes are never rewritten by this path.
}
