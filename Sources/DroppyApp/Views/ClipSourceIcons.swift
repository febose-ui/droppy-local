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
