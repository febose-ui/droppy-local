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
        store(.missing, for: key)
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
            guard !op.isCancelled else { return }
            Task { @MainActor [weak self] in
                self?.finishCheck(key: key, generation: generation, status: isAvailable ? .available : .missing)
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

    private func finishCheck(key: ClipAvailabilityKey, generation: UInt64, status: ClipFileAvailability) {
        guard let active = inFlight[key], active.generation == generation else { return }
        inFlight.removeValue(forKey: key)
        active.resumeAll()
        guard isCurrent(key) else { return }
        store(status, for: key)
    }

    private func isCurrent(_ key: ClipAvailabilityKey) -> Bool {
        guard let currentItems else { return true }
        return currentItems().contains { ClipAvailabilityKey($0) == key }
    }

    private func store(_ status: ClipFileAvailability, for key: ClipAvailabilityKey) {
        let previous = entries[key]?.status
        accessCounter &+= 1
        entries[key] = CacheEntry(status: status, checkedAt: now(), lastAccess: accessCounter)
        evictIfNeeded()
        if previous != status {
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
