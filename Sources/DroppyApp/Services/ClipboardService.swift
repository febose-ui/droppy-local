import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// File identity and existence reads used by Clips availability checks.
/// Production reads disk through `FileIdentity` and `FileManager`; tests
/// inject a deterministic slow or controllable double without touching a real
/// remote share.
struct ClipFileProbe: Sendable {
    var matchesIdentity: @Sendable (String, URL) -> Bool?
    var fileExists: @Sendable (String) -> Bool
    var isDirectory: @Sendable (String) -> Bool

    init(
        matchesIdentity: @escaping @Sendable (String, URL) -> Bool?,
        fileExists: @escaping @Sendable (String) -> Bool,
        isDirectory: @escaping @Sendable (String) -> Bool = { ClipFileProbe.liveIsDirectory($0) }
    ) {
        self.matchesIdentity = matchesIdentity
        self.fileExists = fileExists
        self.isDirectory = isDirectory
    }

    static func liveIsDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    static let live = ClipFileProbe(
        matchesIdentity: { FileIdentity.matches($0, $1) },
        fileExists: { FileManager.default.fileExists(atPath: $0) },
        isDirectory: { liveIsDirectory($0) }
    )
}

public enum ClipboardItemType: String, Codable, CaseIterable, Sendable {
    case all
    case images
    case files
    case code
}

public struct ClipboardItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let type: ClipboardItemType
    public let text: String
    public let detail: String?
    public let date: Date
    public var isStarred: Bool
    public var isPinned: Bool
    public var previewBase64: String?
    /// Sanitized RTF for a rich copy. `text` remains the plain-text fallback,
    /// so entries saved before this field existed still load and paste.
    public var richRTFBase64: String?
    /// The app it was copied in, when that's known.
    public var sourceBundleID: String?
    /// A label of the user's, from the row's context menu.
    public var tag: String?
    /// All URLs in a Finder copy, unique and in order. Absent in older saved
    /// entries and single files; `text` is then the only path.
    public let filePaths: [String]?
    public var fileURLs: [URL] {
        guard type == .files || type == .images else { return [] }
        return (filePaths ?? [text]).map { URL(fileURLWithPath: $0) }
    }
    /// Which file each `fileURLs` entry was when it was copied or added
    /// (`FileIdentity`), in the same order. Set only when every one could be
    /// read. Absent on older entries, copied-image data, screenshots and
    /// imports, which keep the plain does-the-path-exist check; a file
    /// already at a historical path is never taken as proof of identity.
    public let fileIDs: [String]?

    /// The clip's files, only while every path still holds the file that
    /// was copied; nil otherwise, and for clips that aren't files. With
    /// recorded identities a moved, deleted or replaced member fails the
    /// whole clip, so a group is never half-offered or offered with a
    /// stand-in. An identity that can't be read counts as a failure.
    public var verifiedFileURLs: [URL]? {
        verifiedFileURLs(using: .live)
    }

    nonisolated func verifiedFileURLs(using probe: ClipFileProbe) -> [URL]? {
        let urls = fileURLs
        guard !urls.isEmpty else { return nil }
        guard let fileIDs else {
            return urls.allSatisfy { probe.fileExists($0.path) } ? urls : nil
        }
        guard fileIDs.count == urls.count else { return nil }
        for (url, id) in zip(urls, fileIDs) where probe.matchesIdentity(id, url) != true { return nil }
        return urls
    }

    /// Identities for `paths`, or nil unless every one could be read.
    nonisolated static func identities(of paths: [String]) -> [String]? {
        let ids = paths.compactMap { FileIdentity.current(for: URL(fileURLWithPath: $0)) }
        return ids.isEmpty || ids.count != paths.count ? nil : ids
    }

    func hasSameContent(as other: ClipboardItem) -> Bool {
        type == other.type && text == other.text && filePaths == other.filePaths
    }

    /// Unique paths in their original order, or nil unless there are at least
    /// two. A single file is never a group, so it stores nil like older entries.
    nonisolated static func groupPaths(_ paths: [String]?) -> [String]? {
        guard let paths else { return nil }
        var seen = Set<String>()
        let unique = paths.filter { seen.insert($0).inserted }
        return unique.count > 1 ? unique : nil
    }

    /// Files and images keep their path in `text`; show just the name.
    public var previewText: String {
        switch type {
        case .files, .images:
            if fileURLs.count > 1 { return "\(fileURLs.count) files" }
            return detail == ClipboardService.copiedImageDetail ? "Image" : (text as NSString).lastPathComponent
        default: return text
        }
    }

    /// Plain text is stored as `.all`, which is also the "everything" filter.
    public var typeLabel: String {
        switch type {
        case .all: "Text"
        case .images: "Image"
        case .files: "File"
        case .code: "Code"
        }
    }
    public var timeFormatted: String {
        date.formatted(date: .omitted, time: .shortened)
    }

    public init(
        id: UUID = UUID(),
        type: ClipboardItemType,
        text: String,
        detail: String? = nil,
        date: Date = Date(),
        isStarred: Bool = false,
        isPinned: Bool = false,
        previewBase64: String? = nil,
        richRTFBase64: String? = nil,
        sourceBundleID: String? = nil,
        tag: String? = nil,
        filePaths: [String]? = nil,
        fileIDs: [String]? = nil
    ) {
        self.id = id
        self.type = type
        self.text = text
        self.detail = detail
        self.date = date
        self.isStarred = isStarred
        self.isPinned = isPinned
        self.previewBase64 = previewBase64
        self.richRTFBase64 = richRTFBase64
        self.sourceBundleID = sourceBundleID
        self.tag = tag
        self.filePaths = Self.groupPaths(filePaths)
        self.fileIDs = fileIDs
    }
}

@MainActor
public final class ClipboardService: ObservableObject {
    public static let shared = ClipboardService()

    @Published public private(set) var items: [ClipboardItem] = []
    @Published public var searchQuery: String = ""
    @Published public var selectedFilter: ClipboardItemType = .all
    @Published public var isPaused: Bool = false
    /// Both mirror the explicit owner choice in Settings; neither is on by default.
    @Published public private(set) var isEncryptionEnabled = false
    /// True only when an encrypted payload cannot be opened with the current
    /// key. The history stays empty in that state rather than showing guesses.
    @Published public private(set) var historyUnavailable = false
    /// A short-lived undo window after Clear all. Owned image files are kept
    /// until the window expires so undo can restore image clips faithfully.
    @Published public private(set) var canUndoClear = false

    private var lastChangeCount: Int = 0
    private var pollTicker: BackgroundTicker?
    private let pasteboard: NSPasteboard
    private let defaults: UserDefaults
    private let storageKey = "droppy.clipboard.v1"
    /// A separate key keeps the migration reversible: plaintext is never
    /// overwritten in place before a verified ciphertext has been written.
    private static let encryptedStorageKey = "droppy.clipboard.v1.encrypted"
    /// Raw constant defined here so Settings needs no registry edit.
    nonisolated public static let encryptionEnabledKey = ClipboardEncryption.enabledKey
    private var encryption: ClipboardEncryption?
    static let maximumItems = 50
    /// Settings row: total stored text + copied-image bytes, in whole MB.
    /// Independent of the entry-count limit and the age retention. 0 = no cap.
    /// Nonisolated like `copiedImageDetail`: the SettingsKey registry aliases
    /// it from a nonisolated context.
    nonisolated static let sizeCapKey = "settings.clipboard.sizeCapMB"
    static let defaultSizeCapMB = 50
    nonisolated public static let copiedImageDetail = "Copied image"
    public static let tags = ["Work", "School", "Personal"]
    private let captureReader = ClipboardCaptureReader()
    private var imageSweep: Task<Void, Never>?
    private var captureGeneration: UInt64 = 0
    /// Retention is wall-clock based, so clips can age out while the app is idle
    /// and no pasteboard change arrives to trigger `pruneExpired`. Check when the
    /// history is about to be shown, but only occasionally (no idle timer).
    private var lastRetentionDisplayCheck: Date = .distantPast
    private static let retentionDisplayCheckInterval: TimeInterval = 60
    private struct PendingRemoval {
        let text: String
        let type: ClipboardItemType
        let filePaths: [String]?
        let date: Date
    }
    private var pendingRemovals: [PendingRemoval] = []
    private(set) var pendingCaptures = 0
    private let imagesFolder: URL
    private var clearUndoSnapshot: [ClipboardItem] = []
    private var clearUndoTimer: Timer?
    let fileProbe: ClipFileProbe

    /// Markers password managers and other apps put on copies that must not be
    /// recorded (http://nspasteboard.org).
    private static let passwordTypes: [NSPasteboard.PasteboardType] = [
        .init("org.nspasteboard.ConcealedType"),
        .init("com.agilebits.onepassword"),
    ]
    private static let transientTypes: [NSPasteboard.PasteboardType] = [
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

    public var filteredItems: [ClipboardItem] {
        pruneExpiredForDisplay()
        var result = items
        if selectedFilter != .all {
            result = result.filter { $0.type == selectedFilter }
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            result = result.filter {
                Self.searchText($0.text, contains: q)
                    || ($0.filePaths?.contains { Self.searchText($0, contains: q) } ?? false)
                    || ($0.detail.map { Self.searchText($0, contains: q) } ?? false)
                    || ($0.tag.map { Self.searchText($0, contains: q) } ?? false)
            }
        }
        return Self.ordered(result, pinnedFirst: defaults.string(forKey: "settings.clipboard.pinnedOrder") != "After favorites")
    }

    nonisolated private static let posixSearchLocale = Locale(identifier: "en_US_POSIX")

    nonisolated static func searchText(_ text: String, contains query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                   locale: posixSearchLocale) != nil
    }

    /// Pinned and favorite clips lead, otherwise newest first, as they arrive.
    static func ordered(_ items: [ClipboardItem], pinnedFirst: Bool) -> [ClipboardItem] {
        var both: [ClipboardItem] = []
        var pinned: [ClipboardItem] = []
        var starred: [ClipboardItem] = []
        var regular: [ClipboardItem] = []
        for item in items {
            if item.isPinned, item.isStarred {
                both.append(item)
            } else if item.isPinned {
                pinned.append(item)
            } else if item.isStarred {
                starred.append(item)
            } else {
                regular.append(item)
            }
        }
        return pinnedFirst ? (both + pinned + starred + regular) : (both + starred + pinned + regular)
    }

    public func setTag(_ tag: String?, on item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].tag = tag
        saveItems()
    }

    public func count(for type: ClipboardItemType) -> Int {
        if type == .all { return items.count }
        return items.reduce(0) { $0 + ($1.type == type ? 1 : 0) }
    }

    public func addItem(_ item: ClipboardItem) {
        // Re-adding a saved clip moves it to the top but keeps its pin, favorite and tag.
        let kept = items.first { $0.hasSameContent(as: item) }
        items.removeAll { $0.hasSameContent(as: item) }
        var stored = item
        if let kept {
            stored.isPinned = kept.isPinned
            stored.isStarred = kept.isStarred
            stored.tag = kept.tag
        }
        items.insert(stored, at: 0)
        trim()
        enforceSizeCap(protecting: [stored.id])
        saveItems()
    }

    /// Adds files picked or dropped on Clips. They land at the top in the order
    /// given, and work even while copy tracking is paused. Images are told apart
    /// by type from the name, so no file is read on the main actor.
    public func addFiles(_ urls: [URL]) {
        var seen = Set<URL>()
        let unique = urls.filter { $0.isFileURL && seen.insert($0).inserted }
        for url in unique.reversed() {
            let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
            addItem(ClipboardItem(type: isImage ? .images : .files, text: url.path, detail: "Added file",
                                  fileIDs: ClipboardItem.identities(of: [url.path])))
        }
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

    private func isInsideImagesFolder(_ url: URL) -> Bool {
        let roots = [imagesFolder.standardizedFileURL.path,
                     imagesFolder.resolvingSymlinksInPath().standardizedFileURL.path]
        let paths = [url.standardizedFileURL.path,
                     url.resolvingSymlinksInPath().standardizedFileURL.path]
        return roots.contains { root in
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return paths.contains { $0.hasPrefix(prefix) }
        }
    }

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
    private func pruneExpiredForDisplay(now: Date = Date()) {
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
    private static func newestIDs(_ items: [ClipboardItem]) -> Set<UUID> {
        guard let newest = items.map(\.date).max() else { return [] }
        return Set(items.filter { $0.date == newest }.map(\.id))
    }

    /// The Settings window's limit, or the built-in default when unset.
    private var historyLimit: Int {
        if defaults.bool(forKey: SettingsKey.noEntryLimit) { return .max }
        let stored = defaults.integer(forKey: SettingsKey.historyLimit)
        return stored > 0 ? stored : Self.maximumItems
    }

    /// Caps history length without ever dropping a pinned clip or a batch that
    /// has just been added. Imports are appended behind the current history, so
    /// they sit at the tail — exactly where this trims. Without `protecting`, a
    /// full history discarded the whole import (including a sync merge) as soon
    /// as it arrived, while the older clips it was meant to replace stayed.
    private func trim(protecting: Set<UUID> = []) {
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
        else if let number = raw as? NSNumber { mb = number.intValue }
        else { mb = Self.defaultSizeCapMB }
        return max(0, mb)
    }

    private var sizeCapBytes: Int64? {
        let mb = sizeCapMB
        guard mb > 0 else { return nil }
        return Int64(mb) * 1024 * 1024
    }

    /// The URL of an image file this service wrote into ClipImages. A clip of
    /// the user's own file (an added/dropped image) is never "ours" and its
    /// bytes are not part of our footprint, so the guard matches `deleteOwnImage`.
    private func ownImageURL(_ item: ClipboardItem) -> URL? {
        guard item.detail == Self.copiedImageDetail,
              URL(fileURLWithPath: item.text).deletingLastPathComponent().standardizedFileURL == imagesFolder.standardizedFileURL
        else { return nil }
        return URL(fileURLWithPath: item.text)
    }

    /// Stored bytes for one clip: its text (UTF-8) plus the cached image file
    /// when it has one. A missing image file counts as 0, like the audit says.
    private func storedFootprint(_ item: ClipboardItem) -> Int64 {
        var bytes = Int64(item.text.utf8.count)
        if let url = ownImageURL(item),
           let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? NSNumber {
            bytes += size.int64Value
        }
        return bytes
    }

    /// Evicts the oldest unpinned clips until the stored footprint fits the
    /// cap. `protecting` is the clip just captured: its own arrival must never
    /// evict it, even if it alone is larger than the cap. The age retention and
    /// the entry-count limit stay independent — this only looks at bytes.
    private func enforceSizeCap(protecting: Set<UUID> = []) {
        guard let capBytes = sizeCapBytes else { return } // 0 = no cap
        var total: Int64 = 0
        var evictable: [(offset: Int, item: ClipboardItem, footprint: Int64)] = []
        evictable.reserveCapacity(items.count)
        for (offset, item) in items.enumerated() {
            let footprint = storedFootprint(item)
            total += footprint
            if !item.isPinned && !protecting.contains(item.id) {
                evictable.append((offset, item, footprint))
            }
        }
        guard total > capBytes else { return }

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
        saveItems()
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
        items.removeAll { !$0.isPinned }
        saveItems()
        guard canUndoClear else { return }
        let timer = Timer(timeInterval: 20, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.expireClearUndo() }
        }
        RunLoop.main.add(timer, forMode: .common)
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

    private func expireClearUndo() {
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

    private func touched(_ item: ClipboardItem, date: Date = Date()) -> ClipboardItem {
        ClipboardItem(id: item.id, type: item.type, text: item.text, detail: item.detail,
                      date: date, isStarred: item.isStarred, isPinned: item.isPinned,
                      previewBase64: item.previewBase64, richRTFBase64: item.richRTFBase64,
                      sourceBundleID: item.sourceBundleID, tag: item.tag, filePaths: item.filePaths,
                      fileIDs: item.fileIDs)
    }

    /// The item with the identities of its latest capture.
    private static func with(_ fileIDs: [String]?, _ item: ClipboardItem) -> ClipboardItem {
        ClipboardItem(id: item.id, type: item.type, text: item.text, detail: item.detail,
                      date: item.date, isStarred: item.isStarred, isPinned: item.isPinned,
                      previewBase64: item.previewBase64, richRTFBase64: item.richRTFBase64,
                      sourceBundleID: item.sourceBundleID, tag: item.tag, filePaths: item.filePaths,
                      fileIDs: fileIDs)
    }

    /// Only files this service wrote; a clip of the user's own file is theirs.
    private func deleteOwnImage(_ item: ClipboardItem) {
        guard ownImageURL(item) != nil else { return }
        try? FileManager.default.removeItem(atPath: item.text)
    }

    private func sweepImages() {
        let folder = imagesFolder
        let inUse = Set(items.map(\.text))
        let reader = captureReader
        let generation = captureGeneration
        imageSweep = Task { await reader.sweep(folder: folder, inUse: inUse, generation: generation) }
    }

    /// Copies made in an app on the Clipboard pane's Excluded apps list.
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
        if defaults.object(forKey: "settings.clipboard.skipPasswords") as? Bool ?? true {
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
        if let existingIdx = items.firstIndex(where: { $0.hasSameContent(as: newItem) }) {
            // "Reject duplicates" leaves the saved entry where it is, but a
            // fresh copy of a file says which file the path holds now.
            if defaults.bool(forKey: SettingsKey.rejectDuplicates) {
                if items[existingIdx].fileIDs != newItem.fileIDs {
                    items[existingIdx] = Self.with(newItem.fileIDs, items[existingIdx])
                    saveItems()
                }
                return
            }
            let previous = items.remove(at: existingIdx)
            var again = Self.with(newItem.fileIDs, touched(previous, date: max(previous.date, newItem.date)))
            if defaults.bool(forKey: "settings.clipboard.copyFavorite") { again.isStarred = true }
            items.insert(again, at: 0)
            protectedID = again.id
        } else {
            items.insert(newItem, at: 0)
            protectedID = newItem.id
        }
        items.sort { $0.date > $1.date }
        trim()
        enforceSizeCap(protecting: [protectedID])
        saveItems()
    }

    private func loadItems() {
        let stored: Data?
        if isEncryptionEnabled, let encryption {
            if let cipher = defaults.data(forKey: Self.encryptedStorageKey) {
                do { stored = try encryption.decrypt(cipher) }
                catch {
                    // A lost or changed key must not produce made-up clips.
                    historyUnavailable = true
                    stored = nil
                }
            } else {
                // The owner switched encryption on but the one-time migration
                // has not run yet: the plaintext is still the source of truth.
                stored = defaults.data(forKey: storageKey)
            }
        } else if defaults.data(forKey: Self.encryptedStorageKey) != nil {
            historyUnavailable = true
            stored = nil
        } else {
            stored = defaults.data(forKey: storageKey)
        }
        guard let stored, let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: stored) else {
            return
        }
        // Earlier builds seeded these three demo clips on first launch, each
        // with its own detail. Match the exact seeded (detail, text) pair so a
        // genuine copy, import or sync of the same string is kept — the old
        // text-only match silently deleted those on every launch and on the
        // next save.
        let demoClips: Set<String> = [
            "Terminal command|git checkout -b feature/droppy-island",
            "Design link|https://droppy.design/island-spec.pdf",
            "Study notes|Physics Chapter 4: Electric Potential and Capacitance",
        ]
        self.items = decoded.filter { item in
            guard !item.isPinned else { return true }
            return !demoClips.contains("\(item.detail ?? "")|\(item.text)")
        }
    }

    private func saveItems() {
        // An undecryptable history is never overwritten by an empty rewrite.
        if !isEncryptionEnabled, historyUnavailable,
           defaults.data(forKey: Self.encryptedStorageKey) != nil { return }
        guard let data = try? JSONEncoder().encode(items) else { return }
        if isEncryptionEnabled, let encryption {
            guard let cipher = try? encryption.encrypt(data) else { return }
            defaults.set(cipher, forKey: Self.encryptedStorageKey)
            defaults.removeObject(forKey: storageKey)
        } else {
            defaults.set(data, forKey: storageKey)
            defaults.removeObject(forKey: Self.encryptedStorageKey)
        }
    }

    /// The explicit Settings action that switches encryption. Migrates the
    /// current history once in either direction; returns a message to show if
    /// the change could not be completed. Nothing enables itself.
    @discardableResult
    func setEncryptionEnabled(_ enabled: Bool) -> String? {
        if enabled == isEncryptionEnabled {
            if enabled, historyUnavailable, defaults.data(forKey: Self.encryptedStorageKey) != nil {
                return "Saved history can’t be decrypted with the available Keychain key. It was left untouched."
            }
            defaults.set(enabled, forKey: Self.encryptionEnabledKey)
            return nil
        }
        if enabled {
            let crypto: ClipboardEncryption
            if let existing = encryption { crypto = existing }
            else {
                do { crypto = try ClipboardEncryption.loadOrCreateKey() }
                catch { return "The encryption key couldn’t be stored in the Keychain." }
            }
            // A saved ciphertext we could not open earlier may now be readable
            // (the Keychain key was restored). Recover it before any rewrite;
            // never replace an undecryptable history with an empty one.
            if historyUnavailable, let cipher = defaults.data(forKey: Self.encryptedStorageKey) {
                guard let plain = try? crypto.decrypt(cipher),
                      let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: plain) else {
                    return "Saved history can’t be decrypted with the available Keychain key. It was left untouched."
                }
                items = decoded
                historyUnavailable = false
            }
            guard let plain = try? JSONEncoder().encode(items),
                  let cipher = try? crypto.encrypt(plain) else {
                return "The saved history couldn’t be encrypted. Nothing was changed."
            }
            defaults.set(cipher, forKey: Self.encryptedStorageKey)
            defaults.removeObject(forKey: storageKey)
            encryption = crypto
            isEncryptionEnabled = true
            historyUnavailable = false
            defaults.set(true, forKey: Self.encryptionEnabledKey)
            return nil
        }
        // Disabling writes the same history back as plaintext, once.
        guard let crypto = encryption else {
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            isEncryptionEnabled = false
            historyUnavailable = defaults.data(forKey: Self.encryptedStorageKey) != nil
            return historyUnavailable ? "The Keychain key isn’t available, so the encrypted history was left untouched." : nil
        }
        guard let cipher = defaults.data(forKey: Self.encryptedStorageKey) else {
            encryption = nil
            isEncryptionEnabled = false
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            return nil
        }
        do {
            let plain = try crypto.decrypt(cipher)
            defaults.set(plain, forKey: storageKey)
            defaults.removeObject(forKey: Self.encryptedStorageKey)
            encryption = nil
            isEncryptionEnabled = false
            historyUnavailable = false
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            return nil
        } catch {
            defaults.set(false, forKey: Self.encryptionEnabledKey)
            isEncryptionEnabled = false
            historyUnavailable = true
            return "The saved history couldn’t be decrypted. It was left encrypted, not replaced."
        }
    }
}

// MARK: - Import and sync

extension ClipboardService {
    /// Texts from another clipboard app's export: a JSON array of strings, or of
    /// objects carrying the text under a common key, or plain text with clips
    /// separated by blank lines. Empty entries are dropped; order is kept.
    nonisolated static func parseImport(_ data: Data) -> [String] {
        let keys = ["text", "string", "content", "value", "plainText", "body"]
        func texts(in json: Any) -> [String]? {
            if let strings = json as? [String] { return strings }
            if let objects = json as? [[String: Any]] {
                return objects.compactMap { object in keys.lazy.compactMap { object[$0] as? String }.first }
            }
            if let wrapper = json as? [String: Any] {
                for value in wrapper.values { if let found = texts(in: value), !found.isEmpty { return found } }
            }
            return nil
        }
        let raw: [String]
        if let json = try? JSONSerialization.jsonObject(with: data), let found = texts(in: json) {
            raw = found
        } else if let string = String(data: data, encoding: .utf8) {
            raw = string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        } else {
            raw = []
        }
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Adds text clips behind the current history, skipping any already saved.
    /// The new batch is kept even when the history is at its limit: older
    /// unpinned clips make room for it. Returns how many were added.
    @discardableResult
    func importTexts(_ texts: [String], detail: String = "Imported", date: Date = Date()) -> Int {
        importClips(texts.map { text in
            let type: ClipboardItemType = text.contains("func ") || text.contains("import ") || text.contains("class ") ? .code : .all
            return ClipboardItem(type: type, text: text, detail: detail, date: date)
        })
    }

    /// The same import path, for importers that already built clips with a
    /// source app and detail. Deduplication, protection and saving stay here.
    @discardableResult
    func importClips(_ clips: [ClipboardItem]) -> Int {
        // Identity here must match `hasSameContent`: a path copied as text and
        // the file at that path are different clips. Deduping on `text` alone
        // let a file clip swallow an incoming text clip of the same string.
        func identity(_ item: ClipboardItem) -> String { "\(item.type.rawValue)\u{0}\(item.text)" }
        var known = Set(items.map(identity))
        var added = 0
        var addedIDs = Set<UUID>()
        for candidate in clips where !known.contains(identity(candidate)) {
            known.insert(identity(candidate))
            items.append(candidate)
            addedIDs.insert(candidate.id)
            added += 1
        }
        guard added > 0 else { return 0 }
        // The batch being imported is never evicted by its own arrival, neither
        // by the entry-count limit nor by the byte cap.
        trim(protecting: addedIDs)
        enforceSizeCap(protecting: addedIDs)
        saveItems()
        return added
    }
}
