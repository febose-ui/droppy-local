import Combine
import Foundation

/// "Sync clipboard history": each Mac writes its own text clips to a file in
/// iCloud Drive and reads the others'. One file per Mac, so two Macs never
/// write the same file. Files, images and anything the history skipped
/// (passwords, transient copies) never leave this Mac. Off unless switched on.
@MainActor
final class ClipboardSync: ObservableObject {
    static let shared = ClipboardSync()

    /// A new key: the old "settings.clipboard.sync" switch did nothing and was
    /// on by default, so a saved value from it must not start uploading.
    nonisolated static let enabledKey = "settings.clipboard.icloudSync"
    private static let machineKey = "clipboard.sync.machineID"
    private static let mergedKey = "clipboard.sync.merged"
    /// A timestamp watermark alone hides a genuinely new clip whose date is
    /// older than everything seen so far (a clock step or a rewritten file).
    /// Each peer file also keeps the identities already imported from it.
    private static let seenKey = "clipboard.sync.seen"
    nonisolated static let maximumShared = 200

    struct SharedClip: Codable, Equatable, Sendable {
        var text: String
        var date: Date
    }

    let folder: URL
    private let defaults: UserDefaults
    private var ticker: BackgroundTicker?
    private var writeDebounceTask: Task<Void, Never>?
    private var itemsObserver: Any?
    private let storage: any ClipboardSyncStorage
    private var writeTask: Task<Void, Never>?
    private var mergeTask: Task<Void, Never>?
    private var epoch = UUID()

    /// Why this Mac's last sync write failed, nil when it succeeded. A
    /// persistently failing sync (iCloud Drive off, full disk) must be
    /// visible in Settings, not vanish into `try?`.
    @Published private(set) var writeProblem: String?

    init(folder: URL = AppRuntime.home
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Droppy Local/Clipboard", isDirectory: true),
         defaults: UserDefaults = .droppy,
         storage: any ClipboardSyncStorage = ClipboardSyncFileStorage()) {
        self.folder = folder
        self.defaults = defaults
        self.storage = storage
    }

    deinit {
        writeDebounceTask?.cancel()
        writeTask?.cancel()
        mergeTask?.cancel()
    }

    var isEnabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? false }

    /// This Mac's file name: a random ID kept in preferences, not the host name.
    var machineID: String {
        if let id = defaults.string(forKey: Self.machineKey), UUID(uuidString: id) != nil { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: Self.machineKey)
        return id
    }

    /// Starts or stops with the setting; called on every settings change.
    func apply(to clipboard: ClipboardService? = nil) {
        let clipboard = clipboard ?? .shared
        if isEnabled, ticker == nil {
            itemsObserver = clipboard.$items.dropFirst().sink { [weak self] _ in self?.scheduleWrite(clipboard) }
            scheduleWrite(clipboard)
            mergeOthers(into: clipboard)
            ticker = BackgroundTicker(label: "droppy.clipboard.sync", interval: 60, leeway: 15) { [weak self] in
                Task { @MainActor in self?.mergeOthers(into: clipboard) }
            }
        } else if !isEnabled {
            epoch = UUID()
            ticker?.cancel()
            ticker = nil
            itemsObserver = nil
            writeDebounceTask?.cancel()
            writeDebounceTask = nil
            writeTask?.cancel()
            writeTask = nil
            mergeTask?.cancel()
            mergeTask = nil
        }
    }

    static func shareable(_ items: [ClipboardItem]) -> [SharedClip] {
        Array(items.filter { $0.type == .all || $0.type == .code }
            .prefix(maximumShared)
            .map { SharedClip(text: $0.text, date: $0.date) })
    }

    private func scheduleWrite(_ clipboard: ClipboardService) {
        writeDebounceTask?.cancel()
        writeDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            _ = self?.writeOwn(clipboard.items)
        }
    }

    /// New snapshots cancel queued older writes. Storage serializes the actual
    /// IO, so an older write cannot finish after a newer snapshot was written.
    @discardableResult
    func writeOwn(_ items: [ClipboardItem]) -> Task<Void, Never>? {
        guard isEnabled else { return nil }
        writeTask?.cancel()
        let clips = Self.shareable(items)
        let url = folder.appendingPathComponent("\(machineID).json")
        let storage = storage
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let ok = await storage.write(clips, to: url)
            // A cancelled write was superseded on purpose; it is not a failure.
            guard !Task.isCancelled else { return }
            self?.recordWriteResult(ok)
        }
        writeTask = task
        return task
    }

    private func recordWriteResult(_ ok: Bool) {
        let problem = ok ? nil : "Couldn’t write this Mac’s clips to iCloud Drive. Check that iCloud Drive is turned on in System Settings and has free space. Droppy keeps trying."
        if writeProblem != problem { writeProblem = problem }
    }

    /// One merge at a time. Disabling/re-enabling sync invalidates any read
    /// already underway, including its watermark update and clipboard import.
    @discardableResult
    func mergeOthers(into clipboard: ClipboardService) -> Task<Void, Never>? {
        guard isEnabled else { return nil }
        if let mergeTask { return mergeTask }
        let own = "\(machineID).json"
        let folder = self.folder
        let merged = defaults.dictionary(forKey: Self.mergedKey) as? [String: Double] ?? [:]
        let seen = defaults.dictionary(forKey: Self.seenKey) as? [String: [String]] ?? [:]
        let epoch = epoch
        let storage = storage
        let task = Task { [weak self] in
            let (incoming, updated, updatedSeen) = await storage.read(in: folder, excluding: own, mergedUpTo: merged, seenUpTo: seen)
            guard !Task.isCancelled else { return }
            self?.finishMerge(incoming, updated, updatedSeen, epoch: epoch, into: clipboard)
        }
        mergeTask = task
        return task
    }

    private func finishMerge(_ incoming: [SharedClip], _ merged: [String: Double], _ seen: [String: [String]], epoch: UUID, into clipboard: ClipboardService) {
        guard isEnabled, epoch == self.epoch else { return }
        mergeTask = nil
        let previousMerged = defaults.dictionary(forKey: Self.mergedKey) as? [String: Double] ?? [:]
        var updatedMerged = previousMerged
        for (file, date) in merged { updatedMerged[file] = max(updatedMerged[file] ?? 0, date) }
        // Merges run every minute; an unchanged watermark must not rewrite the preference file.
        if updatedMerged != previousMerged { defaults.set(updatedMerged, forKey: Self.mergedKey) }
        let previousSeen = defaults.dictionary(forKey: Self.seenKey) as? [String: [String]] ?? [:]
        if seen != previousSeen { defaults.set(seen, forKey: Self.seenKey) }
        guard !incoming.isEmpty else { return }
        clipboard.importTexts(incoming.sorted { $0.date > $1.date }.map(\.text), detail: "From another Mac")
    }

    /// Clip identity is its text plus the time it was copied, so a clip that
    /// appears later with an older date is still recognised as new.
    nonisolated static let maxPeerFileBytes = 2 * 1024 * 1024

    nonisolated private static func identity(of clip: SharedClip) -> String {
        let ms = (clip.date.timeIntervalSince1970 * 1000).rounded()
        if ms.isFinite, abs(ms) < Double(Int.max / 2) {
            return "\(Int(ms))|\(clip.text)"
        }
        return "raw:\(clip.date.timeIntervalSince1970.bitPattern)|\(clip.text)"
    }

    nonisolated static func readOthers(in folder: URL, excluding own: String, mergedUpTo merged: [String: Double],
                                       seenUpTo seen: [String: [String]]) -> ([SharedClip], [String: Double], [String: [String]]) {
        var merged = merged
        var seen = seen
        var incoming: [SharedClip] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        for file in files where file.pathExtension == "json" && file.lastPathComponent != own {
            guard let attrs = try? file.resourceValues(forKeys: Set(keys)),
                  attrs.isSymbolicLink != true,
                  attrs.isRegularFile == true,
                  (attrs.fileSize ?? 0) <= maxPeerFileBytes,
                  let data = try? Data(contentsOf: file),
                  data.count <= maxPeerFileBytes,
                  let clips = try? JSONDecoder().decode([SharedClip].self, from: data) else { continue }
            let name = file.lastPathComponent
            let known = Set(seen[name] ?? [])
            var identities: Set<String> = []
            identities.reserveCapacity(clips.count)
            for clip in clips {
                let id = identity(of: clip)
                identities.insert(id)
                if !known.contains(id) { incoming.append(clip) }
            }
            // Only identities still in the peer's file can come back, so keep exactly
            // those: a capped union could evict a clock-stepped clip and re-offer it.
            seen[name] = identities.sorted()
            // The watermark stays for older installs and diagnostics, but it no
            // longer decides what is new — the identity set does.
            if let newest = clips.map(\.date.timeIntervalSince1970).filter(\.isFinite).max() {
                merged[name] = max(merged[name] ?? 0, newest)
            }
        }
        return (incoming, merged, seen)
    }
}


/// The same worker handles reads and writes; synchronous file operations never
/// overlap or run on the UI executor. Cancellation prevents queued operations.
protocol ClipboardSyncStorage: Sendable {
    /// Whether the file was written. A failure must reach the caller so a
    /// persistently failing sync is not invisible.
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) async -> Bool
    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double],
              seenUpTo: [String: [String]]) async -> ([ClipboardSync.SharedClip], [String: Double], [String: [String]])
}

actor ClipboardSyncFileStorage: ClipboardSyncStorage {
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) -> Bool {
        guard !Task.isCancelled, let data = try? JSONEncoder().encode(clips) else { return false }
        guard !Task.isCancelled else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return false
        }
        guard !Task.isCancelled else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double],
              seenUpTo: [String: [String]]) -> ([ClipboardSync.SharedClip], [String: Double], [String: [String]]) {
        guard !Task.isCancelled else { return ([], mergedUpTo, seenUpTo) }
        return ClipboardSync.readOthers(in: folder, excluding: own, mergedUpTo: mergedUpTo, seenUpTo: seenUpTo)
    }
}
