import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension ClipboardService {
    /// A file or image clip whose file has been moved or deleted since it
    /// was added, or, when its identity was recorded, replaced by another.
    public func isMissing(_ item: ClipboardItem) -> Bool {
        !item.fileURLs.isEmpty && item.verifiedFileURLs(using: fileProbe) == nil
    }

    /// Outcome of a user-initiated Locate Original repair attempt.
    public enum LocateOriginalResult: Equatable, Sendable {
        case repaired(ClipboardItem)
        case notEligible
        case stale
        case vanished
        case unverifiable
        case wrongFile
        case duplicateDestination
    }

    /// Pure in-memory eligibility check for Locate Original (safe during SwiftUI
    /// body rendering): true only for a single-file clip (not a group, not
    /// copied-image cache data, not older path-only or legacy-ID history) that
    /// captured one stable v2 file identity.
    public func canLocateOriginal(_ item: ClipboardItem) -> Bool {
        guard item.type == .files || item.type == .images,
              item.detail != Self.copiedImageDetail,
              item.filePaths == nil,
              item.fileURLs.count == 1,
              let ids = item.fileIDs,
              ids.count == 1,
              FileIdentity.isStable(ids[0])
        else { return false }
        return true
    }

    /// Repairs a missing modern single-file clip in place when the user picks
    /// the exact moved original (matching volume UUID + file number).
    ///
    /// Preserves clip ID, timestamp, array order, pin/star/tag, source metadata,
    /// and recorded identity; never overwrites or merges another clip, never
    /// mutates the pasteboard, and persists atomically via `saveItems()`.
    @discardableResult
    func locateOriginal(id: UUID, expected: ClipAvailabilityKey? = nil, to url: URL) -> LocateOriginalResult {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return .stale }
        let live = items[index]
        if let expected,
           live.text != expected.text
            || live.filePaths != expected.filePaths
            || live.fileIDs != expected.fileIDs
            || live.date != expected.date {
            return .stale
        }
        guard canLocateOriginal(live), let recordedID = live.fileIDs?.first else { return .notEligible }
        guard isMissing(live) else { return .stale }
        guard url.isFileURL else { return .notEligible }

        let target = url.standardizedFileURL
        let targetPath = target.path
        if isInsideImagesFolder(target) { return .notEligible }
        guard fileProbe.fileExists(targetPath) else { return .vanished }

        switch fileProbe.matchesIdentity(recordedID, target) {
        case .some(true):
            break
        case .some(false):
            return .wrongFile
        case .none:
            return .unverifiable
        }

        let canonicalTarget = target.resolvingSymlinksInPath().standardizedFileURL.path
        let duplicate = items.contains { other in
            guard other.id != live.id else { return false }
            guard other.type == .files || other.type == .images else { return false }
            let otherPaths = other.filePaths ?? [other.text]
            if otherPaths.contains(where: { p in
                let u = URL(fileURLWithPath: p)
                return u.standardizedFileURL.path == targetPath
                    || u.resolvingSymlinksInPath().standardizedFileURL.path == canonicalTarget
            }) {
                return true
            }
            if let otherIDs = other.fileIDs, otherIDs.contains(recordedID) {
                return true
            }
            return false
        }
        guard !duplicate else { return .duplicateDestination }

        let repaired = ClipboardItem(
            id: live.id,
            type: live.type,
            text: targetPath,
            detail: live.detail,
            date: live.date,
            isStarred: live.isStarred,
            isPinned: live.isPinned,
            previewBase64: live.previewBase64,
            richRTFBase64: live.richRTFBase64,
            sourceBundleID: live.sourceBundleID,
            tag: live.tag,
            filePaths: live.filePaths,
            fileIDs: live.fileIDs
        )
        items[index] = repaired
        saveItems()
        return .repaired(repaired)
    }

    func isInsideImagesFolder(_ url: URL) -> Bool {
        let roots = [imagesFolder.standardizedFileURL.path,
                     imagesFolder.resolvingSymlinksInPath().standardizedFileURL.path]
        let paths = [url.standardizedFileURL.path,
                     url.resolvingSymlinksInPath().standardizedFileURL.path]
        return roots.contains { root in
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return paths.contains { $0.hasPrefix(prefix) }
        }
    }
}
