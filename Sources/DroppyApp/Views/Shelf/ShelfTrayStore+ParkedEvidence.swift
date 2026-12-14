import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

extension ShelfTrayStore {
    /// How a parked row's content compares with the evidence captured when it
    /// parked through the reviewed flow. `.legacy` covers every row without
    /// evidence — nothing is claimed about it either way.
    enum ParkedEvidence: Equatable {
        case ready
        case changed
        case missing
        case legacy
    }


    /// One bounded pass over the rows that carry evidence, storing the ids of
    /// rows whose content no longer matches what was reviewed. Rows without
    /// evidence are untouched — a legacy reference is never promoted, never
    /// condemned. Missing rows surface through the existing Missing path, so
    /// they are not double-reported here. Runs on explicit use only.
    func refreshParkedEvidence() async {
        let rows = items.filter { $0.outputSignet != nil }
        guard !rows.isEmpty else {
            if !staleEvidence.isEmpty { staleEvidence = [] }
            return
        }
        let stale = await StructuredOffMain.immediate(priority: .utility) {
            var found: Set<UUID> = []
            for row in rows {
                if Task.isCancelled { return found }
                if Self.evaluateParkedEvidenceSync(for: row) == .changed { found.insert(row.id) }
            }
            return found
        }
        guard !Task.isCancelled else { return }
        staleEvidence = stale
    }

    /// The single conservative size class supported for drag preparation:
    /// 32 MiB. Larger rows are refused honestly — no partial support.
    static let preparedDragCopyMaximumBytes: UInt64 = 32 * 1024 * 1024

    enum PrepareDragCopyOutcome: Equatable {
        case prepared
        case notEligible
        case tooLarge
        case stale
        case missing
        case cancelled
        case copyFailed
    }

    /// Explicit, opt-in preparation of a private copy holding the exact
    /// verified bytes of one reviewed row. Everything runs off-main; the
    /// commit is one small main-actor item update. Fail-closed at every step:
    /// the source is re-verified (identity + bounded evidence) immediately
    /// before AND after the copy — a change during preparation discards the
    /// uncommitted partial copy and reports stale. Cancellation discards the
    /// partial copy the same way. A committed copy is NEVER deleted here:
    /// macOS may still be reading it after a drop, so superseded copies are
    /// only unlisted and reclaimed by the next launch's established orphan
    /// sweep — the same lifecycle as Protect-originals copies.
    ///
    /// Eligibility is deliberately narrow: evidence-bearing direct references
    /// only. Legacy rows, managed copies and missing/replaced rows can never
    /// become verified through this path.
    @discardableResult
    func prepareDragCopy(id: UUID) async -> PrepareDragCopyOutcome {
        guard let row = items.first(where: { $0.id == id }),
              row.isDirectReference, row.outputSignet != nil else { return .notEligible }
        guard !row.isMissing() else { return .missing }
        let sourceURL = row.url
        guard let evidence = row.outputSignet else { return .notEligible }
        guard evidence.size <= Self.preparedDragCopyMaximumBytes else { return .tooLarge }

        let folder = copiesFolder
        let directoryName = UUID().uuidString
        let fileName = row.name
        let outcome: PrepareDragCopyOutcome = await StructuredOffMain.immediate(priority: .userInitiated) {
            // Re-verify the source immediately before copying.
            guard let before = DropRecipeOutputSignet.capture(for: sourceURL), before == evidence else {
                return .stale
            }
            let directory = folder.appendingPathComponent(directoryName, isDirectory: true)
            let target = directory.appendingPathComponent(fileName)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let input = try FileHandle(forReadingFrom: sourceURL)
                defer { try? input.close() }
                FileManager.default.createFile(atPath: target.path, contents: nil)
                let output = try FileHandle(forWritingTo: target)
                defer { try? output.close() }
                while true {
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: directory)
                        return .cancelled
                    }
                    let chunk = try input.read(upToCount: 256 * 1024)
                    guard let chunk, !chunk.isEmpty else { break }
                    try output.write(contentsOf: chunk)
                }
                // The copy carries the source's modification date, both so the
                // integrity check below compares the same evidence and because
                // the receiver deserves the original's timestamps.
                if let mtime = try FileManager.default.attributesOfItem(atPath: sourceURL.path)[.modificationDate] as? Date {
                    try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: target.path)
                }
            } catch {
                try? FileManager.default.removeItem(at: directory)
                return .copyFailed
            }
            // Fail closed: a source mutation during the copy discards it.
            guard let after = DropRecipeOutputSignet.capture(for: sourceURL), after == evidence else {
                try? FileManager.default.removeItem(at: directory)
                return .stale
            }
            // Copy integrity is a CONTENT check — size and bounded digest.
            // The modification timestamp is metadata: the copy keeps the
            // source's for the receiver's sake, but nanosecond precision does
            // not survive the filesystem round-trip, so it is honestly
            // excluded here. The committed signet remains the source evidence.
            guard let copySignet = DropRecipeOutputSignet.capture(for: target),
                  copySignet.size == evidence.size,
                  copySignet.sampleDigest == evidence.sampleDigest else {
                try? FileManager.default.removeItem(at: directory)
                return .copyFailed
            }
            return .prepared
        }

        guard outcome == .prepared else { return outcome }
        // Commit only if the row is still present with the same evidence — a
        // concurrent re-review or removal must not be overwritten.
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].outputSignet == evidence else {
            // The copy was never committed, so no drag can hold it: safe to remove.
            try? FileManager.default.removeItem(at: copiesFolder.appendingPathComponent(directoryName, isDirectory: true))
            return .stale
        }
        items[index].preparedCopy = PreparedDragCopy(
            directory: directoryName, fileName: fileName, signet: evidence, preparedAt: Date()
        )
        save()
        return .prepared
    }

    /// Explicit reset back to live-reference dragging. The copy is only
    /// unlisted — NEVER deleted here — because macOS may still be reading it
    /// after a drop; the launch-time orphan sweep reclaims it.
    func clearPreparedDragCopy(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].preparedCopy = nil
        save()
    }

    /// Resolves a committed prepared copy, if the bytes are still on disk.
    /// This inspects only the app-owned copy — never the source.
    func preparedCopyURL(for item: Item) -> URL? {
        guard let prepared = item.preparedCopy else { return nil }
        let url = copiesFolder
            .appendingPathComponent(prepared.directory, isDirectory: true)
            .appendingPathComponent(prepared.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Records the outcome of an action-time preflight: a verified row leaves
    /// the stale set, a drifted row joins it. Only evidence-bearing rows are
    /// ever marked — legacy rows are untouched either way.
    func markParkedEvidence(id: UUID, stale: Bool) {
        if stale { staleEvidence.insert(id) } else { staleEvidence.remove(id) }
    }

    /// Explicit re-review of one chosen row: its current content becomes the
    /// parked evidence, honestly and only for that row. A row that can no
    /// longer be read keeps its old evidence and stays stale — nothing is
    /// silently cleared.
    @discardableResult
    func reReviewParked(id: UUID) async -> Bool {
        guard let row = items.first(where: { $0.id == id }), row.outputSignet != nil else { return false }
        let captured = await StructuredOffMain.immediate(priority: .userInitiated) {
            DropRecipeOutputSignet.capture(for: row.url)
        }
        guard let fresh = captured else { return false }
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].outputSignet = fresh
        // The prepared copy matched the OLD evidence: it no longer represents
        // what the user just re-reviewed, so it is unlisted (never deleted —
        // a drag may still be reading it; the sweep reclaims it).
        items[index].preparedCopy = nil
        staleEvidence.remove(id)
        save()
        return true
    }

}
