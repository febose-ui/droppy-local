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

        enum CodingKeys: String, CodingKey { case id, path, added, source, copyFailed, pinned, folderID, fileID, bookmark, inode, outputSignet, preparedCopy }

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

    @Published var items: [Item] = []
    /// Folder groups, newest first. `id` is what items store; `path` only
    /// drives the pin affordance and is never needed to read old data.
    @Published var folders: [Folder] = []
    /// On-disk folder paths whose contents stay in the tray through prune.
    @Published var pinnedFolders: [String] = []
    /// True while the last manual clear can still be undone.
    @Published var canUndoClear = false

    /// Per-slot "clear after drop": a delivered drag empties this slot.
    /// Default off, stored beside this store's own items key. The backing value
    /// is set directly on load so upgrading never writes the key back.
    @Published var clearAfterDropValue = false

    /// Rows whose evidence no longer matches, refreshed only by explicit use
    /// (the Basket opening or a re-review), never by polling. Drag/share/open
    /// consult this set synchronously; the bounded reads happen off-main in
    /// the refresh itself.
    @Published var staleEvidence: Set<UUID> = []

    var clearAfterDrop: Bool {
        get { clearAfterDropValue }
        set {
            clearAfterDropValue = newValue
            defaults.set(newValue, forKey: clearAfterDropKey)
        }
    }

    let defaults: UserDefaults
    var defaultsDomain: UserDefaults { defaults }
    let key: String
    /// The old island tray's list. The Tray page is gone and nothing reads it
    /// any more — kept only as the default `key` and so old data can be swept.
    nonisolated static let mainTrayKey = "shelf.tray.v1"
    static let retentionKey = "settings.shelf.retention"
    /// A second store can never grow this one past this many entries.
    nonisolated static let syncLimit = 200

    static func pinnedFoldersKey(forStore key: String) -> String { key + ".pinnedFolders" }
    static func foldersKey(forStore key: String) -> String { key + ".folders" }

    var pinnedFoldersKey: String { Self.pinnedFoldersKey(forStore: key) }
    var foldersKey: String { Self.foldersKey(forStore: key) }
    var clearAfterDropKey: String { key + ".clearAfterDrop" }

    var startupSweep: Task<Void, Never>?
    var clearUndoItems: [Item] = []
    var clearUndoFolders: [Folder] = []
    var clearUndoTimer: Timer?
    let copiesFolder: URL
    var copyGeneration = UUID()
    let copyFiles: @Sendable ([URL], URL, Date) async -> [Item]
    /// Records what lets a direct reference be found after a move.
    /// Injectable so tests can stand in for entries saved before moves were
    /// tracked.
    let moveTracker: MoveTracker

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
    static func defaultCopiesFolder(for defaults: UserDefaults, named name: String) -> URL {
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





}
