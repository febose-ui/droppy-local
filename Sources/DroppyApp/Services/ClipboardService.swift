import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSearchDocumentKey: Hashable {
    // Text, detail and filePaths are immutable for one clipboard identity;
    // the tag is the one searchable field a row edit can change.
    let id: UUID
    let tag: String?
}

@MainActor
public final class ClipboardService: ObservableObject {
    public static let shared = ClipboardService()

    @Published public internal(set) var items: [ClipboardItem] = [] {
        didSet {
            itemsRevision &+= 1
            filteredCacheItems = []
            filteredCacheIDs = []
            narrowingResult = []
            todaysFilesCacheItems = []
            todaysFilesCacheIDs = []
            // A cleared or locked history must not leave searchable text
            // alive until the next search.
            if items.isEmpty { searchDocumentCache = [] }
        }
    }
    @Published public var searchQuery: String = ""
    @Published public var selectedFilter: ClipboardItemType = .all
    @Published public var isPaused: Bool = false
    /// Both mirror the explicit owner choice in Settings; neither is on by default.
    @Published public internal(set) var isEncryptionEnabled = false
    /// True only when an encrypted payload cannot be opened with the current
    /// key. The history stays empty in that state rather than showing guesses.
    @Published public internal(set) var historyUnavailable = false
    /// A short-lived undo window after Clear all. Owned image files are kept
    /// until the window expires so undo can restore image clips faithfully.
    @Published public internal(set) var canUndoClear = false

    var lastChangeCount: Int = 0
    var pollTicker: BackgroundTicker?
    let pasteboard: NSPasteboard
    let defaults: UserDefaults
    let storageKey = "droppy.clipboard.v1"
    /// A separate key keeps the migration reversible: plaintext is never
    /// overwritten in place before a verified ciphertext has been written.
    static let encryptedStorageKey = "droppy.clipboard.v1.encrypted"
    static let corruptedStorageKey = "droppy.clipboard.v1.corrupted"
    /// Raw constant defined here so Settings needs no registry edit.
    nonisolated public static let encryptionEnabledKey = ClipboardEncryption.enabledKey
    var encryption: ClipboardEncryption?
    static let maximumItems = 50
    /// Hard memory backstop even when the owner chooses "no entry limit".
    /// Clipboard history is searchable process memory as well as persistence;
    /// unlimited truly means unbounded, so the preference means "the large
    /// backstop", never infinity.
    static let absoluteMaximumItems = 5_000
    /// Settings row: total stored text + copied-image bytes, in whole MB.
    /// Independent of the entry-count limit and the age retention. 0 = the hard safety cap.
    /// Nonisolated like `copiedImageDetail`: the SettingsKey registry aliases
    /// it from a nonisolated context.
    nonisolated static let sizeCapKey = "settings.clipboard.sizeCapMB"
    static let defaultSizeCapMB = 50
    /// Even the Settings "cap off" choice has a finite safety backstop: a
    /// clipboard with no byte ceiling is an unbounded process-lifetime cache.
    static let absoluteMaximumSizeCapMB = 1_000
    nonisolated public static let copiedImageDetail = "Copied image"
    public static let tags = ["Work", "School", "Personal"]
    let captureReader = ClipboardCaptureReader()
    var imageSweep: Task<Void, Never>?
    var captureGeneration: UInt64 = 0
    /// Retention is wall-clock based, so clips can age out while the app is idle
    /// and no pasteboard change arrives to trigger `pruneExpired`. Check when the
    /// history is about to be shown, but only occasionally (no idle timer).
    var lastRetentionDisplayCheck: Date = .distantPast
    static let retentionDisplayCheckInterval: TimeInterval = 60
    var itemsRevision: UInt64 = 0
    struct FilteredCacheKey: Equatable {
        let revision: UInt64
        let query: String
        let filter: ClipboardItemType
        let pinnedFirst: Bool
    }
    var filteredCacheKey: FilteredCacheKey?
    var filteredCacheItems: [ClipboardItem] = []
    var filteredRevision: UInt64 = 0
    /// Incremental-search state: when the query grows by typing, substring
    /// containment is monotonic, so only the survivors of the previous pass
    /// can still match. This is the previous pre-ordering result set plus the
    /// folded query and revision it was computed under.
    var narrowingRevision: UInt64 = 0
    var narrowingQuery: String = ""
    var narrowingTypeFilter: ClipboardItemType = .all
    var narrowingResult: [Int] = []
    var lastSearchCandidateCount = 0
    var filteredCacheIDs: [UUID] = []
    var filteredCacheIDsRevision: UInt64 = 0
    struct TodaysFilesCacheKey: Equatable {
        let revision: UInt64
        let startOfDay: Date
        let calendarIdentifier: Calendar.Identifier
        let timeZoneIdentifier: String
    }
    var todaysFilesCacheKey: TodaysFilesCacheKey?
    var todaysFilesCacheItems: [ClipboardItem] = []
    var todaysFilesCacheIDs: [UUID] = []
    var countCacheRevision: UInt64?
    var countCache: [ClipboardItemType: Int] = [:]
    var searchDocumentRevision: UInt64?
    struct SearchDocument {
        let key: ClipboardSearchDocumentKey
        let text: String
        let utf8: [UInt8]
        let asciiLow: UInt64
        let asciiHigh: UInt64
        let isASCII: Bool
    }
    var searchDocumentCache: [SearchDocument] = []
    struct PendingRemoval {
        let text: String
        let type: ClipboardItemType
        let filePaths: [String]?
        let date: Date
    }
    var pendingRemovals: [PendingRemoval] = []
    var pendingCaptures = 0
    let imagesFolder: URL
    let standardizedImagesFolderURL: URL
    var clearUndoSnapshot: [ClipboardItem] = []
    var clearUndoTimer: Timer?
    let fileProbe: ClipFileProbe

    /// Markers password managers and other apps put on copies that must not be
    /// recorded (http://nspasteboard.org).
    static let passwordTypes: [NSPasteboard.PasteboardType] = [
        .init("org.nspasteboard.ConcealedType"),
        .init("com.agilebits.onepassword"),
    ]
    static let transientTypes: [NSPasteboard.PasteboardType] = [
        .init("org.nspasteboard.TransientType"),
        .init("org.nspasteboard.AutoGeneratedType"),
    ]

    init(startMonitoring: Bool = true, defaults: UserDefaults = .droppy, pasteboard: NSPasteboard = .droppyClipboard, imagesDirectory: URL? = nil, encryption: ClipboardEncryption? = nil, fileProbe: ClipFileProbe = .live) {
        self.pasteboard = pasteboard
        self.defaults = defaults
        self.fileProbe = fileProbe
        // Keyed like the preferences that list the images, as the tray's copies
        // are: the sweep below must never see a test run's files or vice versa.
        // Tests inject their own folder so they can give clips real image bytes.
        if let imagesDirectory {
            imagesFolder = imagesDirectory
        } else {
            imagesFolder = defaults === UserDefaults.droppy
                ? AppRuntime.applicationSupport
                    .appendingPathComponent(Bundle.main.bundleIdentifier ?? "DroppyApp", isDirectory: true)
                    .appendingPathComponent("ClipImages", isDirectory: true)
                : FileManager.default.temporaryDirectory.appendingPathComponent("DroppyClipImages-\(UUID().uuidString)", isDirectory: true)
        }
        standardizedImagesFolderURL = imagesFolder.standardizedFileURL
        // Encryption is opt-in and only ever switched by an explicit Settings
        // action. A missing/unusable Keychain key is reported, never invented.
        let enabled = defaults.bool(forKey: Self.encryptionEnabledKey)
        if let encryption {
            self.encryption = encryption
            isEncryptionEnabled = enabled
        } else if enabled {
            do {
                self.encryption = try ClipboardEncryption.loadOrCreateKey()
                isEncryptionEnabled = true
            } catch {
                self.encryption = nil
                historyUnavailable = defaults.data(forKey: Self.encryptedStorageKey) != nil
            }
        }
        loadItems()
        pruneExpired()
        lastChangeCount = pasteboard.changeCount
        if startMonitoring {
            sweepImages()
            // The change count is read in the background; the main thread only
            // wakes when something new was copied.
            let seen = TickerMemory(lastChangeCount)
            let boardName = pasteboard.name.rawValue
            pollTicker = BackgroundTicker(label: "droppy.clipboard", interval: 1.0, leeway: 0.3) { [weak self] in
                let count = NSPasteboard(name: .init(boardName)).changeCount
                guard count != seen.value else { return }
                seen.value = count
                Task { @MainActor in self?.checkPasteboard() }
            }
        }
    }

    public func addItem(_ item: ClipboardItem) {
        // Re-adding a saved clip moves it to the top but keeps its pin, favorite and tag.
        var next = items
        var kept: ClipboardItem?
        next.removeAll { existing in
            if existing.hasSameContent(as: item) {
                if kept == nil { kept = existing }
                return true
            }
            return false
        }
        var stored = item
        if let kept {
            stored.isPinned = kept.isPinned
            stored.isStarred = kept.isStarred
            stored.tag = kept.tag
        }
        next.insert(stored, at: 0)
        items = next
        trim()
        enforceSizeCap(protecting: [stored.id], saveOnEvict: false)
        saveItems()
    }

    /// Adds files picked or dropped on Clips. They land at the top in the order
    /// given, and work even while copy tracking is paused. Images are told apart
    /// by type from the name, so no file is read on the main actor.
    public func addFiles(_ urls: [URL]) {
        var seen = Set<URL>()
        let unique = urls.filter { $0.isFileURL && seen.insert($0).inserted }
        guard !unique.isEmpty else { return }
        // Single batched mutation + single encode/write instead of N full
        // history rewrites when dropping a multi-file batch.
        var next = items
        var firstAddedID: UUID?
        for url in unique.reversed() {
            let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
            var stored = ClipboardItem(
                type: isImage ? .images : .files,
                text: url.path,
                detail: "Added file",
                fileIDs: ClipboardItem.identities(of: [url.path])
            )
            var kept: ClipboardItem?
            next.removeAll { existing in
                if existing.hasSameContent(as: stored) {
                    if kept == nil { kept = existing }
                    return true
                }
                return false
            }
            if let kept {
                stored.isPinned = kept.isPinned
                stored.isStarred = kept.isStarred
                stored.tag = kept.tag
            }
            next.insert(stored, at: 0)
            firstAddedID = stored.id
        }
        items = next
        trim()
        enforceSizeCap(protecting: firstAddedID.map { [$0] } ?? [], saveOnEvict: false)
        saveItems()
    }

    /// Files dropped on Clips, the open island or the closed notch, in drop order.
    @discardableResult
    public func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        ValidationRecorder.event("drop-accepted", fields: ["store": "clips", "providers": String(files.count)])
        return files.loadFileURLs { [weak self] urls in
            for _ in urls { ValidationRecorder.event("drop-loaded") }
            self?.addFiles(urls)
            if !urls.isEmpty { DroppyHaptics.drop() }
        }
    }
}
