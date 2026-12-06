import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Immediate, type-based file icons for Clips cards.
///
/// Resolves a `UTType` purely from the filename extension and asks
/// `NSWorkspace.shared.icon(for:)` on the main actor, never calling
/// `NSWorkspace.shared.icon(forFile:)` on the clip's path. That keeps card
/// render, scroll, and search free of path-based disk/share lookups, never
/// reads custom icons from pending or replaced files, and avoids off-main
/// AppKit usage.
@MainActor
enum ClipFileIcon {
    static let maxCachedTypes = 64
    private static var cache: [String: NSImage] = [:]
    private static var cacheOrder: [String] = []

    /// Pure extension-to-UTType lookup; never touches the filesystem.
    static func contentType(forPath path: String) -> UTType {
        let ext = (path as NSString).pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !ext.isEmpty, let type = UTType(filenameExtension: ext), !type.isDynamic {
            return type
        }
        return .data
    }

    static func icon(forPath path: String) -> NSImage {
        let type = contentType(forPath: path)
        let key = type.identifier
        if let cached = cache[key] { return cached }
        let image = NSWorkspace.shared.icon(for: type)
        if cacheOrder.count >= maxCachedTypes {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        cache[key] = image
        cacheOrder.append(key)
        return image
    }

    static var cachedTypeCount: Int { cache.count }

    static func resetCacheForTesting() {
        cache.removeAll()
        cacheOrder.removeAll()
    }
}

/// Bounded, `@MainActor` cache for clip source-app badges (`sourceBundleID`).
///
/// - Deduplicates both installed apps (`.found`) and missing/unknown bundle IDs
///   (`.missing`) so repeated clips from the same app, scrolling, and search
///   re-renders don't hammer `NSWorkspace.urlForApplication` / `icon(forFile:)`.
/// - Stays strictly on `@MainActor` (no off-main AppKit calls).
/// - Capacity is bounded (`maxEntries`, LRU eviction) with separate short TTLs
///   for hits (`hitTTL`) and missing apps (`missTTL`).
/// - While the Clips view is mounted (`startObserving`/`stopObserving`),
///   `NSWorkspace.didLaunchApplicationNotification` invalidates a newly launched
///   app's cached entry immediately and `didMountNotification` clears cached
///   misses; observers are torn down on disappear and `deinit`.
@MainActor
final class ClipSourceIconCache: ObservableObject {
    @Published private(set) var revision: UInt64 = 0

    private enum Value {
        case found(NSImage)
        case missing
    }

    private struct Entry {
        var value: Value
        var resolvedAt: Date
        var lastAccess: UInt64
    }

    private let resolver: @MainActor (String) -> NSImage?
    private let maxEntries: Int
    private let hitTTL: TimeInterval
    private let missTTL: TimeInterval
    private let now: () -> Date
    private let notificationCenter: NotificationCenter?

    private var entries: [String: Entry] = [:]
    private var accessCounter: UInt64 = 0
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(
        resolver: @escaping @MainActor (String) -> NSImage? = ClipSourceIconCache.liveResolve,
        maxEntries: Int = 64,
        hitTTL: TimeInterval = 300,
        missTTL: TimeInterval = 30,
        now: @escaping () -> Date = Date.init,
        notificationCenter: NotificationCenter? = NSWorkspace.shared.notificationCenter
    ) {
        self.resolver = resolver
        self.maxEntries = max(1, maxEntries)
        self.hitTTL = hitTTL
        self.missTTL = missTTL
        self.now = now
        self.notificationCenter = notificationCenter
    }

    deinit {
        if let center = notificationCenter {
            for token in observers { center.removeObserver(token) }
        }
        observers.removeAll()
    }

    static func liveResolve(_ bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    var cachedCount: Int { entries.count }
    var isObservingWorkspace: Bool { !observers.isEmpty }

    /// Resolves and caches the app badge for `bundleID` on `@MainActor`.
    /// Never mutates `@Published` state so it is safe to call from SwiftUI body.
    func icon(forBundleID rawID: String?) -> NSImage? {
        guard let rawID else { return nil }
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }

        let timestamp = now()
        if var existing = entries[id] {
            let ttl: TimeInterval
            switch existing.value {
            case .found: ttl = hitTTL
            case .missing: ttl = missTTL
            }
            if timestamp.timeIntervalSince(existing.resolvedAt) < ttl {
                accessCounter &+= 1
                existing.lastAccess = accessCounter
                entries[id] = existing
                if case .found(let image) = existing.value { return image }
                return nil
            }
        }

        let resolved = resolver(id)
        accessCounter &+= 1
        entries[id] = Entry(
            value: resolved.map(Value.found) ?? .missing,
            resolvedAt: timestamp,
            lastAccess: accessCounter
        )
        evictIfNeeded()
        return resolved
    }

    /// Attaches workspace launch/mount observers while Clips is visible so a
    /// newly installed/reinstalled app replaces a cached miss immediately.
    func startObserving() {
        guard observers.isEmpty, let center = notificationCenter else { return }
        let launchToken = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier ?? (note.userInfo?["bundleID"] as? String)
            guard let bundleID, !bundleID.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.invalidate(bundleID: bundleID)
            }
        }
        let mountToken = center.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.invalidateMissing()
            }
        }
        observers = [launchToken, mountToken]
    }

    func stopObserving() {
        guard !observers.isEmpty else { return }
        if let center = notificationCenter {
            for token in observers { center.removeObserver(token) }
        }
        observers.removeAll()
    }

    /// Evicts one bundle ID and notifies SwiftUI only if it was cached.
    func invalidate(bundleID: String) {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entries.removeValue(forKey: id) != nil else { return }
        revision &+= 1
    }

    /// Evicts cached negative lookups (e.g. after a volume mount).
    func invalidateMissing() {
        var removed = false
        for (key, entry) in entries {
            if case .missing = entry.value {
                entries.removeValue(forKey: key)
                removed = true
            }
        }
        if removed { revision &+= 1 }
    }

    func invalidateAll() {
        guard !entries.isEmpty else { return }
        entries.removeAll()
        revision &+= 1
    }

    private func evictIfNeeded() {
        while entries.count > maxEntries,
              let oldest = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key {
            entries.removeValue(forKey: oldest)
        }
    }
}

/// Passive UI availability state for a clip's backing file(s).
/// Drives card/row/menu presentation only; cached or pending state MUST NEVER
/// authorize Copy, drag, Quick Look, Share, or Save to Notes (those always
/// re-verify live on disk at action time).
enum ClipFileAvailability: Equatable, Sendable {
    /// Background identity check has not finished yet; UI stays neutral rather
    /// than falsely marking the clip Missing.
    case pending
    /// Last passive off-main-actor check succeeded (or the clip has no files).
    case available
    /// Last passive off-main-actor check found a missing, moved, or replaced file.
    case missing
}

/// Captures one clip's exact file-identity snapshot so a fresh capture at the
/// same path (which keeps the clip's UUID while updating `fileIDs`/`date`)
/// never hits a stale cache entry or accepts a late result from the old check.
struct ClipAvailabilityKey: Hashable, Sendable {
    let id: UUID
    let type: ClipboardItemType
    let text: String
    let filePaths: [String]?
    let fileIDs: [String]?
    let date: Date

    init(_ item: ClipboardItem) {
        self.id = item.id
        self.type = item.type
        self.text = item.text
        self.filePaths = item.filePaths
        self.fileIDs = item.fileIDs
        self.date = item.date
    }
}

/// Bounded, off-main-actor passive availability checker and cache for Clips.
///
/// - `status(for:)` is a pure O(1) memory lookup with zero disk I/O.
/// - File identity checks run on a bounded background `OperationQueue` so
///   slow filesystems never block the main thread or starve Swift's
///   cooperative thread pool.
/// - In-flight work is deduplicated per `ClipAvailabilityKey` and guarded by a
///   monotonic generation token plus a live history check, so late or
///   out-of-order completions after scroll, view reuse, removal, or fresh
///   capture at the same path cannot land on the wrong clip or overwrite newer
///   state.
@MainActor
final class ClipAvailabilityStore: ObservableObject {
    @Published private(set) var revision: UInt64 = 0

    private struct CacheEntry {
        var status: ClipFileAvailability
        var isDirectory: Bool
        var checkedAt: Date
        var lastAccess: UInt64
    }

    private final class InFlight {
        let generation: UInt64
        let operation: BlockOperation
        var activeWaiterIDs: Set<UUID> = []
        var waiters: [(UUID, CheckedContinuation<Void, Never>)] = []

        init(generation: UInt64, operation: BlockOperation) {
            self.generation = generation
            self.operation = operation
        }

        func resume(waiterID: UUID) {
            guard let idx = waiters.firstIndex(where: { $0.0 == waiterID }) else { return }
            let (_, cont) = waiters.remove(at: idx)
            cont.resume()
        }

        func resumeAll() {
            let pending = waiters
            waiters.removeAll()
            pending.forEach { $0.1.resume() }
        }
    }

    private let probe: ClipFileProbe
    private let maxEntries: Int
    private let ttl: TimeInterval
    private let now: () -> Date
    private let currentItems: (() -> [ClipboardItem])?
    private let queue: OperationQueue

    private var entries: [ClipAvailabilityKey: CacheEntry] = [:]
    private var inFlight: [ClipAvailabilityKey: InFlight] = [:]
    private var accessCounter: UInt64 = 0
    private var nextGeneration: UInt64 = 0

    init(
        probe: ClipFileProbe = .live,
        maxEntries: Int = 128,
        ttl: TimeInterval = 15,
        maxConcurrentChecks: Int = 4,
        now: @escaping () -> Date = Date.init,
        currentItems: (() -> [ClipboardItem])? = nil
    ) {
        self.probe = probe
        self.maxEntries = max(1, maxEntries)
        self.ttl = ttl
        self.now = now
        self.currentItems = currentItems
        let q = OperationQueue()
        q.name = "droppy.clips.availability"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = max(1, maxConcurrentChecks)
        self.queue = q
    }

    deinit {
        queue.cancelAllOperations()
    }

    /// Pure in-memory read for SwiftUI body construction. Never touches disk
    /// and never mutates `@Published` state.
    func status(for item: ClipboardItem) -> ClipFileAvailability {
        guard !item.fileURLs.isEmpty else { return .available }
        return entries[ClipAvailabilityKey(item)]?.status ?? .pending
    }

    /// Whether a single-file clip was verified as a directory by the off-main
    /// passive check. False while pending, missing, or for multi-file groups,
    /// so `cardFooter` never stats the path on the main thread and never labels
    /// an impostor directory at a replaced path as "Folder".
    func isDirectory(for item: ClipboardItem) -> Bool {
        guard item.fileURLs.count == 1 else { return false }
        guard let entry = entries[ClipAvailabilityKey(item)], entry.status == .available else { return false }
        return entry.isDirectory
    }

    var cachedCount: Int { entries.count }
    var inFlightCount: Int { inFlight.count }

    /// Schedules a passive off-main-actor check for `item` if needed and waits
    /// for it to finish (or cancels it if the caller's SwiftUI `.task` cancels
    /// on scroll-out or key change).
    func checkIfNeeded(for item: ClipboardItem) async {
        guard !item.fileURLs.isEmpty else { return }
        let key = ClipAvailabilityKey(item)
        guard let generation = startOrJoin(for: item, key: key) else { return }
        let waiterID = UUID()
        inFlight[key]?.activeWaiterIDs.insert(waiterID)
        await withTaskCancellationHandler {
            await waitForCompletion(key: key, generation: generation, waiterID: waiterID)
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(waiterID, for: key, generation: generation)
            }
        }
    }

    /// Starts a passive check if not freshly cached or already in flight.
    /// Returns true if a new background operation was queued.
    @discardableResult
    func scheduleCheckIfNeeded(for item: ClipboardItem) -> Bool {
        guard !item.fileURLs.isEmpty else { return false }
        let key = ClipAvailabilityKey(item)
        if hasFreshEntry(for: key) || inFlight[key] != nil { return false }
        _ = startCheck(for: item, key: key)
        return true
    }

    /// Forces a new passive check for `item`, invalidating any earlier
    /// in-flight generation for the same key so a slow older result completing
    /// later cannot overwrite the newer one.
    func refresh(for item: ClipboardItem) {
        guard !item.fileURLs.isEmpty else { return }
        let key = ClipAvailabilityKey(item)
        if let existing = inFlight.removeValue(forKey: key) {
            existing.operation.cancel()
            existing.resumeAll()
        }
        _ = startCheck(for: item, key: key)
    }

    /// Drops cached entries and cancels in-flight checks for clips that are no
    /// longer present in `items` (including older `fileIDs` of a clip freshly
    /// recaptured at the same path).
    func reconcile(with items: [ClipboardItem]) {
        let activeKeys = Set(items.lazy.filter { !$0.fileURLs.isEmpty }.map(ClipAvailabilityKey.init))
        var changed = false
        for (key, running) in inFlight where !activeKeys.contains(key) {
            running.operation.cancel()
            inFlight.removeValue(forKey: key)
            running.resumeAll()
        }
        for key in Array(entries.keys) where !activeKeys.contains(key) {
            entries.removeValue(forKey: key)
            changed = true
        }
        if changed { revision &+= 1 }
    }

    /// Reflects a point-of-use verification failure (Copy, drag, Quick Look,
    /// Share) immediately in passive UI state without waiting for TTL expiry.
    func markMissingIfCurrent(_ item: ClipboardItem) {
        guard !item.fileURLs.isEmpty else { return }
        let key = ClipAvailabilityKey(item)
        guard isCurrent(key) else { return }
        if let existing = inFlight.removeValue(forKey: key) {
            existing.operation.cancel()
            existing.resumeAll()
        }
        store(.missing, isDirectory: false, for: key)
    }

    func cancelAll() {
        let active = Array(inFlight.values)
        inFlight.removeAll()
        for running in active {
            running.operation.cancel()
            running.resumeAll()
        }
        queue.cancelAllOperations()
    }

    // MARK: - Internals

    private func hasFreshEntry(for key: ClipAvailabilityKey) -> Bool {
        guard var entry = entries[key], now().timeIntervalSince(entry.checkedAt) < ttl else { return false }
        accessCounter &+= 1
        entry.lastAccess = accessCounter
        entries[key] = entry
        return true
    }

    private func startOrJoin(for item: ClipboardItem, key: ClipAvailabilityKey) -> UInt64? {
        if hasFreshEntry(for: key) { return nil }
        if let existing = inFlight[key] { return existing.generation }
        return startCheck(for: item, key: key)
    }

    private func startCheck(for item: ClipboardItem, key: ClipAvailabilityKey) -> UInt64 {
        nextGeneration &+= 1
        let generation = nextGeneration
        let probe = self.probe
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard let op, !op.isCancelled else { return }
            let isAvailable = item.verifiedFileURLs(using: probe) != nil
            let isDir = isAvailable && item.fileURLs.count == 1 && probe.isDirectory(item.text)
            guard !op.isCancelled else { return }
            Task { @MainActor [weak self] in
                self?.finishCheck(key: key, generation: generation,
                                  status: isAvailable ? .available : .missing,
                                  isDirectory: isDir)
            }
        }
        inFlight[key] = InFlight(generation: generation, operation: op)
        queue.addOperation(op)
        return generation
    }

    private func waitForCompletion(key: ClipAvailabilityKey, generation: UInt64, waiterID: UUID) async {
        guard !Task.isCancelled,
              let active = inFlight[key],
              active.generation == generation else {
            cancelWaiter(waiterID, for: key, generation: generation)
            return
        }
        await withCheckedContinuation { continuation in
            guard let active = inFlight[key], active.generation == generation else {
                continuation.resume()
                return
            }
            active.waiters.append((waiterID, continuation))
        }
    }

    private func cancelWaiter(_ waiterID: UUID, for key: ClipAvailabilityKey, generation: UInt64) {
        guard let active = inFlight[key], active.generation == generation else { return }
        guard active.activeWaiterIDs.remove(waiterID) != nil else { return }
        active.resume(waiterID: waiterID)
        if active.activeWaiterIDs.isEmpty {
            inFlight.removeValue(forKey: key)
            active.operation.cancel()
            active.resumeAll()
        }
    }

    private func finishCheck(key: ClipAvailabilityKey, generation: UInt64, status: ClipFileAvailability, isDirectory: Bool) {
        guard let active = inFlight[key], active.generation == generation else { return }
        inFlight.removeValue(forKey: key)
        active.resumeAll()
        guard isCurrent(key) else { return }
        store(status, isDirectory: isDirectory, for: key)
    }

    private func isCurrent(_ key: ClipAvailabilityKey) -> Bool {
        guard let currentItems else { return true }
        return currentItems().contains { ClipAvailabilityKey($0) == key }
    }

    private func store(_ status: ClipFileAvailability, isDirectory: Bool, for key: ClipAvailabilityKey) {
        let previous = entries[key]
        accessCounter &+= 1
        entries[key] = CacheEntry(status: status, isDirectory: isDirectory, checkedAt: now(), lastAccess: accessCounter)
        evictIfNeeded()
        if previous?.status != status || previous?.isDirectory != isDirectory {
            revision &+= 1
        }
    }

    private func evictIfNeeded() {
        while entries.count > maxEntries,
              let oldest = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key {
            entries.removeValue(forKey: oldest)
        }
    }
}

/// Memoizes whether AirDrop is available on this Mac for passive `clipMenu`
/// construction (evaluated at most once per Clips mount, only if a file/image
/// clip renders, without passing unverified URLs) and bridges the point-of-use
/// `NearbyShare.share` handoff so tests can inject deterministic refusal/retry.
@MainActor
final class ClipNearbyCapability {
    private let check: @MainActor () -> Bool
    private let performShare: @MainActor ([URL]) -> Bool
    private var cached: Bool?

    init(
        check: @escaping @MainActor () -> Bool = { NearbyShare.isAvailable },
        perform: @escaping @MainActor ([URL]) -> Bool = { NearbyShare.share($0) }
    ) {
        self.check = check
        self.performShare = perform
    }

    var isAvailable: Bool {
        if let cached { return cached }
        let value = check()
        cached = value
        return value
    }

    func share(_ urls: [URL]) -> Bool {
        performShare(urls)
    }
}
