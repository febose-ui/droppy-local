import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Files parked in the shelf, kept by path until their retention runs out.
@MainActor
final class ShelfTrayStore: ObservableObject {
    /// Where the prepared copy lives: `copiesFolder/<directory>/<fileName>`.
    /// Only names are stored — the copies folder itself is store config. The
    /// signet is the evidence the copy matched when preparation committed.
    struct PreparedDragCopy: Codable, Equatable, Sendable {
        var directory: String
        var fileName: String
        var signet: DropRecipeOutputSignet
        var preparedAt: Date
    }

    struct Item: Identifiable, Codable, Equatable, Sendable {
        var id = UUID()
        var path: String
        var added = Date()
        /// The original, when `path` is a private copy (Protect originals).
        var source: String?
        /// Protect originals was on but the private copy could not be made.
        /// `path` stays on the original so the file is shown instead of vanishing.
        var copyFailed = false
        /// A pinned item outlives retention, together with its private copy.
        var pinned = false
        /// Set when the file arrived as part of a dropped folder.
        var folderID: String?
        /// The file's volume+ID identity, captured at drop time. A Finder
        /// rename keeps it, so `prune` can relink the entry instead of
        /// dropping it as missing. Absent on entries saved before this field.
        var fileID: String?
        /// A standard macOS bookmark to the file, captured with `fileID`. It
        /// follows a Finder move to another folder on the same volume, so a
        /// moved file is found again instead of going missing; whatever it
        /// resolves to must still match `fileID`. Absent on older entries
        /// until a launch backfills it from a verified file.
        var bookmark: Data?
        /// The file's inode, captured with `fileID`. A bookmark resolves by
        /// path first, so when a different file now sits at the old path it
        /// finds that one; the inode still finds the moved original on the
        /// same volume (`fsgetpath`, which never opens the file).
        var inode: UInt64?
        /// Bounded content evidence captured when the file parked through the
        /// reviewed Recent → Basket flow. Absent on every older or ordinarily
        /// dropped entry: those rows are legacy references and nothing about
        /// their content is claimed. Never a whole-file digest — the capture
        /// reads at most 128 KiB per file, so a middle-of-huge-file edit that
        /// also preserves size and mtime is honestly out of scope.
        var outputSignet: DropRecipeOutputSignet?
        /// An explicit, user-requested private copy of the exact verified
        /// bytes, prepared for dragging. When set, the drag hands THIS copy —
        /// never the live reference — so a post-preparation edit cannot leak
        /// into the receiver. Cleared by re-review (the evidence it matched is
        /// gone) or explicit reset; never by automatic means.
        var preparedCopy: PreparedDragCopy?

        var url: URL { URL(fileURLWithPath: path) }
        var name: String { url.lastPathComponent }
        /// A direct reference points at the user's file; a private copy
        /// (`source` set) is managed by the store and never repointed.
        var isDirectReference: Bool { source == nil }

        /// True while the recorded path does not resolve to *this* file.
        /// Managed copies count as missing too — they just are not relink
        /// candidates. A direct reference with a recorded identity, pinned
        /// or not, is stricter: a different file now sitting at the old path
        /// is a replacement, not this entry, so open/drag/Quick Look/Share
        /// stay off (pinned rows also get Locate File). Managed copies and
        /// entries saved before identities were recorded keep plain
        /// path-existence semantics.
        func isMissing(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
            guard fileExists(path) else { return true }
            guard isDirectReference, let fileID else { return false }
            return FileIdentity.matches(fileID, url) != true
        }

        init(id: UUID = UUID(), path: String, added: Date = Date(), source: String? = nil, copyFailed: Bool = false,
             pinned: Bool = false, folderID: String? = nil, fileID: String? = nil, bookmark: Data? = nil,
             inode: UInt64? = nil, outputSignet: DropRecipeOutputSignet? = nil,
             preparedCopy: PreparedDragCopy? = nil) {
            self.id = id
            self.path = path
            self.added = added
            self.source = source
            self.copyFailed = copyFailed
            self.pinned = pinned
            self.folderID = folderID
            self.fileID = fileID
            self.bookmark = bookmark
            self.inode = inode
            self.outputSignet = outputSignet
            self.preparedCopy = preparedCopy
        }

        private enum CodingKeys: String, CodingKey { case id, path, added, source, copyFailed, pinned, folderID, fileID, bookmark, inode, outputSignet, preparedCopy }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            path = try c.decode(String.self, forKey: .path)
            added = try c.decodeIfPresent(Date.self, forKey: .added) ?? Date()
            source = try c.decodeIfPresent(String.self, forKey: .source)
            copyFailed = try c.decodeIfPresent(Bool.self, forKey: .copyFailed) ?? false
            // Old trays predate these two fields; absence means "not grouped,
            // not pinned", so an upgrade never empties anyone's tray.
            pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
            folderID = try c.decodeIfPresent(String.self, forKey: .folderID)
            fileID = try c.decodeIfPresent(String.self, forKey: .fileID)
            bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
            inode = try c.decodeIfPresent(UInt64.self, forKey: .inode)
            // Entries parked before evidence existed decode with none: they
            // stay legacy references and are never treated as verified.
            outputSignet = try c.decodeIfPresent(DropRecipeOutputSignet.self, forKey: .outputSignet)
            preparedCopy = try c.decodeIfPresent(PreparedDragCopy.self, forKey: .preparedCopy)
        }
    }

    /// A named group of files that arrived from one folder.
    struct Folder: Identifiable, Codable, Equatable {
        var id: String
        var name: String
        var path: String
    }

    @Published private(set) var items: [Item] = []
    /// Folder groups, newest first. `id` is what items store; `path` only
    /// drives the pin affordance and is never needed to read old data.
    @Published private(set) var folders: [Folder] = []
    /// On-disk folder paths whose contents stay in the tray through prune.
    @Published private(set) var pinnedFolders: [String] = []
    /// True while the last manual clear can still be undone.
    @Published private(set) var canUndoClear = false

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
    var defaultsDomain: UserDefaults { defaults }
    private let key: String
    /// The old island tray's list. The Tray page is gone and nothing reads it
    /// any more — kept only as the default `key` and so old data can be swept.
    nonisolated static let mainTrayKey = "shelf.tray.v1"
    static let retentionKey = "settings.shelf.retention"
    /// A second store can never grow this one past this many entries.
    nonisolated static let syncLimit = 200

    static func pinnedFoldersKey(forStore key: String) -> String { key + ".pinnedFolders" }
    static func foldersKey(forStore key: String) -> String { key + ".folders" }

    private var pinnedFoldersKey: String { Self.pinnedFoldersKey(forStore: key) }
    private var foldersKey: String { Self.foldersKey(forStore: key) }
    private var clearAfterDropKey: String { key + ".clearAfterDrop" }

    private var startupSweep: Task<Void, Never>?
    private var clearUndoItems: [Item] = []
    private var clearUndoFolders: [Folder] = []
    private var clearUndoTimer: Timer?
    private let copiesFolder: URL
    private var copyGeneration = UUID()
    private let copyFiles: @Sendable ([URL], URL, Date) async -> [Item]
    /// Records what lets a direct reference be found after a move.
    /// Injectable so tests can stand in for entries saved before moves were
    /// tracked.
    private let moveTracker: MoveTracker

    struct MoveTracker: Sendable {
        let mark: @Sendable (URL) -> (bookmark: Data?, inode: UInt64?)
        static let live = MoveTracker { (ShelfTrayStore.bookmark(for: $0), ShelfTrayStore.inode(for: $0)) }
        /// Entries saved before moves were tracked.
        static let none = MoveTracker { _ in (nil, nil) }
    }

    init(defaults: UserDefaults = .droppy, copiesFolder: URL? = nil, key: String = ShelfTrayStore.mainTrayKey, copiesFolderName: String = "TrayCopies",
         copyFiles: @escaping @Sendable ([URL], URL, Date) async -> [Item] = { await ShelfTrayStore.copyFiles($0, to: $1, now: $2) },
         moveTracker: MoveTracker = .live) {
        self.copyFiles = copyFiles
        self.moveTracker = moveTracker
        self.defaults = defaults
        self.key = key
        self.copiesFolder = copiesFolder ?? Self.defaultCopiesFolder(for: defaults, named: copiesFolderName)
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([Item].self, from: data) {
            items = saved
        }
        if let data = defaults.data(forKey: pinnedFoldersKey),
           let saved = try? JSONDecoder().decode([String].self, from: data) {
            pinnedFolders = saved
        }
        if let data = defaults.data(forKey: foldersKey),
           let saved = try? JSONDecoder().decode([Folder].self, from: data) {
            folders = saved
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

    private func addFiles(_ urls: [URL], now: Date, folderID: String? = nil, pinned: Bool = false) {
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

    /// How a parked row's content compares with the evidence captured when it
    /// parked through the reviewed flow. `.legacy` covers every row without
    /// evidence — nothing is claimed about it either way.
    enum ParkedEvidence: Equatable {
        case ready
        case changed
        case missing
        case legacy
    }

    /// Rows whose evidence no longer matches, refreshed only by explicit use
    /// (the Basket opening or a re-review), never by polling. Drag/share/open
    /// consult this set synchronously; the bounded reads happen off-main in
    /// the refresh itself.
    @Published private(set) var staleEvidence: Set<UUID> = []

    /// Bounded off-main comparison of one row's current content against its
    /// parked evidence. No evidence means legacy: not ready, not stale.
    nonisolated private static func evaluateParkedEvidenceSync(for item: Item) -> ParkedEvidence {
        guard FileManager.default.fileExists(atPath: item.path) else { return .missing }
        if item.isDirectReference, let fileID = item.fileID,
           FileIdentity.matches(fileID, item.url) != true { return .missing }
        guard let evidence = item.outputSignet else { return .legacy }
        guard let current = DropRecipeOutputSignet.capture(for: item.url) else { return .missing }
        return current == evidence ? .ready : .changed
    }

    nonisolated static func evaluateParkedEvidence(for item: Item) async -> ParkedEvidence {
        await Task.detached(priority: .userInitiated) {
            evaluateParkedEvidenceSync(for: item)
        }.value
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
        let stale = await Task.detached(priority: .utility) {
            var found: Set<UUID> = []
            for row in rows {
                if Task.isCancelled { return found }
                if Self.evaluateParkedEvidenceSync(for: row) == .changed { found.insert(row.id) }
            }
            return found
        }.value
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
        let outcome: PrepareDragCopyOutcome = await Task.detached(priority: .userInitiated) {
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
        }.value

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
        let captured = await Task.detached(priority: .userInitiated) {
            DropRecipeOutputSignet.capture(for: row.url)
        }.value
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

    /// A directory drop registers a pinned folder and lists its settled files.
    /// The directory itself is never a tray item.
    private func addFolder(_ folder: URL, now: Date) {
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

    nonisolated private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? url.hasDirectoryPath
    }

    /// Hidden names and downloads still in progress stay out, with the same
    /// suffix filter the tracked-folder watcher uses.
    private static func settledFiles(in folder: URL) -> [URL] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") && TrackedFolders.isSettled($0) }
        return names.sorted().map { folder.appendingPathComponent($0) }.filter { !isDirectory($0) }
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
        let placeholders = failed.map {
            Item(path: $0.path, added: now, copyFailed: true, pinned: pinned, folderID: folderID,
                 fileID: Self.fileIdentifier(for: $0), bookmark: moveTracker.mark($0).bookmark,
                 inode: moveTracker.mark($0).inode)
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

    @discardableResult
    private func insert(_ new: [Item]) -> [Item] {
        var known = knownSources
        let fresh = new.filter { known.insert($0.source ?? $0.path).inserted }
        guard !fresh.isEmpty else { return [] }
        items.insert(contentsOf: fresh, at: 0)
        save()
        return fresh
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
        clear(deleteCopies: true)
    }

    /// `deleteCopies: false` keeps private copies on disk for the receiving
    /// app to read; the next launch's orphan sweep reclaims them.
    private func clear(deleteCopies: Bool) {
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

    private func expireClearUndo() {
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

    private func isInsideCopiesFolder(_ url: URL) -> Bool {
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

    private func deleteCopy(of item: Item) {
        guard item.source != nil,
              let directory = Self.ownedCopyDirectory(for: item.url, in: copiesFolder) else { return }
        try? FileManager.default.removeItem(at: directory)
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
        return String(cString: buffer)
    }

    /// Store the move-tracking marks for the file now at `url`.
    private func track(_ index: Int, at url: URL) {
        let mark = moveTracker.mark(url)
        items[index].bookmark = mark.bookmark ?? items[index].bookmark
        items[index].inode = mark.inode ?? items[index].inode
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

    func waitForStartupSweep() async {
        await startupSweep?.value
    }

    private func sweepOrphanedCopies() {
        let folder = copiesFolder
        let managed = items.filter { $0.source != nil }.map { $0.url.deletingLastPathComponent().lastPathComponent }
        let prepared = items.compactMap { $0.preparedCopy?.directory }
        let inUse = Set(managed + prepared)
        let launchedAt = Date()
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

    /// Makes a folder identity from a name. No IO: callers keep the value and
    /// save it with the tray.
    static func newFolder(name: String, path: String? = nil) -> Folder {
        Folder(id: "folder-\(UUID().uuidString)", name: name, path: path ?? name)
    }

    /// Pure: items in any of `ids`, distinct by path and in store order.
    nonisolated static func gather(ids: Set<String>, from items: [Item], into result: inout [Item]) {
        var seen = Set(result.map(\.path))
        for item in items where item.folderID.map({ ids.contains($0) }) ?? false {
            guard seen.insert(item.path).inserted else { continue }
            result.append(item)
        }
    }

    func gather(ids: Set<String>, into result: inout [Item]) {
        Self.gather(ids: ids, from: items, into: &result)
    }

    /// Pure: the members of one folder, distinct by path.
    nonisolated static func members(inFolder id: String, from items: [Item]) -> [Item] {
        var result: [Item] = []
        gather(ids: [id], from: items, into: &result)
        return result
    }

    func items(inFolder id: String) -> [Item] { Self.members(inFolder: id, from: items) }

    /// Pure: drops these folder headers and clears `folderID` on their items.
    /// Source files are not touched.
    @discardableResult
    static func removeFolder(_ id: String, folders: inout [Folder], from items: inout [Item]) -> [Item] {
        let removed = members(inFolder: id, from: items)
        folders.removeAll { $0.id == id }
        items.removeAll { $0.folderID == id }
        return removed
    }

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

    // MARK: - Optional floating-tray sync

    /// Bounded union: primary entries keep their order, a duplicate identity
    /// keeps the pin from either side. `source` (the original behind a private
    /// copy) is the identity, so a copied and a direct entry of one file stay
    /// a single entry.
    static func union(_ primary: [Item], _ secondary: [Item], limit: Int = ShelfTrayStore.syncLimit) -> [Item] {
        var result: [Item] = []
        var indexByKey: [String: Int] = [:]
        for item in primary + secondary {
            let identity = item.source ?? item.path
            if let index = indexByKey[identity] {
                if item.pinned && !result[index].pinned { result[index].pinned = true }
                continue
            }
            indexByKey[identity] = result.count
            result.append(item)
        }
        return Array(result.prefix(max(0, limit)))
    }

    static func unionPaths(_ primary: [String], _ secondary: [String], limit: Int = ShelfTrayStore.syncLimit) -> [String] {
        var seen = Set<String>()
        return (primary + secondary).filter { seen.insert($0).inserted }.prefix(max(0, limit)).map { $0 }
    }

    static func unionFolders(_ primary: [Folder], _ secondary: [Folder], limit: Int = ShelfTrayStore.syncLimit) -> [Folder] {
        var ids = Set<String>()
        var paths = Set<String>()
        return (primary + secondary)
            .filter { ids.insert($0.id).inserted && paths.insert($0.path).inserted }
            .prefix(max(0, limit)).map { $0 }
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

    private func save() {
        persist(items, forKey: key)
    }

    private func saveFolders() {
        persist(folders, forKey: foldersKey)
    }

    private func savePinnedFolders() {
        persist(pinnedFolders, forKey: pinnedFoldersKey)
    }

    private func persist(_ value: some Encodable, forKey ownKey: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: ownKey)
    }

}

/// The tray surface's folder layout: a section per folder with its members,
/// then the loose files. Pure so the view and its tests share the grouping.
enum TrayFolderGrouping {
    struct Section: Identifiable, Equatable {
        /// `nil` marks the loose-files section, which always renders last.
        let folder: ShelfTrayStore.Folder?
        let items: [ShelfTrayStore.Item]
        var id: String { folder?.id ?? "loose" }
    }

    static func sections(folders: [ShelfTrayStore.Folder], items: [ShelfTrayStore.Item]) -> [Section] {
        var result: [Section] = []
        for folder in folders {
            let members = ShelfTrayStore.members(inFolder: folder.id, from: items)
            // An emptied group leaves no header to drop onto; the folder row
            // itself stays in `folders` until it is removed or gains members.
            guard !members.isEmpty else { continue }
            result.append(Section(folder: folder, items: members))
        }
        let grouped = Set(folders.map(\.id))
        let loose = items.filter { $0.folderID.map { !grouped.contains($0) } ?? true }
        if !loose.isEmpty { result.append(Section(folder: nil, items: loose)) }
        return result
    }
}
