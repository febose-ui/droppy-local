import Foundation

/// "Sync clipboard history": each Mac writes its own text clips to a file in
/// iCloud Drive and reads the others'. One file per Mac, so two Macs never
/// write the same file. Files, images and anything the history skipped
/// (passwords, transient copies) never leave this Mac. Off unless switched on.
@MainActor
final class ClipboardSync {
    static let shared = ClipboardSync()

    /// A new key: the old "settings.clipboard.sync" switch did nothing and was
    /// on by default, so a saved value from it must not start uploading.
    nonisolated static let enabledKey = "settings.clipboard.icloudSync"
    private static let machineKey = "clipboard.sync.machineID"
    private static let mergedKey = "clipboard.sync.merged"
    static let maximumShared = 200

    struct SharedClip: Codable, Equatable, Sendable {
        var text: String
        var date: Date
    }

    let folder: URL
    private let defaults: UserDefaults
    private var ticker: BackgroundTicker?
    private var writeWork: DispatchWorkItem?
    private var itemsObserver: Any?
    private let storage: any ClipboardSyncStorage
    private var writeTask: Task<Void, Never>?
    private var mergeTask: Task<Void, Never>?
    private var epoch = UUID()

    init(folder: URL = AppRuntime.home
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Droppy Local/Clipboard", isDirectory: true),
         defaults: UserDefaults = .droppy,
         storage: any ClipboardSyncStorage = ClipboardSyncFileStorage()) {
        self.folder = folder
        self.defaults = defaults
        self.storage = storage
    }

    deinit {
        writeWork?.cancel()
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
            writeWork?.cancel()
            writeWork = nil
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
        writeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.writeOwn(clipboard.items) }
        }
        writeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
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
        let task = Task {
            guard !Task.isCancelled else { return }
            await storage.write(clips, to: url)
        }
        writeTask = task
        return task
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
        let epoch = epoch
        let storage = storage
        let task = Task { [weak self] in
            let (incoming, updated) = await storage.read(in: folder, excluding: own, mergedUpTo: merged)
            guard !Task.isCancelled else { return }
            self?.finishMerge(incoming, updated, epoch: epoch, into: clipboard)
        }
        mergeTask = task
        return task
    }

    private func finishMerge(_ incoming: [SharedClip], _ merged: [String: Double], epoch: UUID, into clipboard: ClipboardService) {
        guard isEnabled, epoch == self.epoch else { return }
        mergeTask = nil
        let previous = defaults.dictionary(forKey: Self.mergedKey) as? [String: Double] ?? [:]
        var updated = previous
        for (file, date) in merged { updated[file] = max(updated[file] ?? 0, date) }
        // Merges run every minute; an unchanged watermark must not rewrite the preference file.
        if updated != previous { defaults.set(updated, forKey: Self.mergedKey) }
        guard !incoming.isEmpty else { return }
        clipboard.importTexts(incoming.sorted { $0.date > $1.date }.map(\.text), detail: "From another Mac")
    }

    nonisolated static func readOthers(in folder: URL, excluding own: String, mergedUpTo merged: [String: Double]) -> ([SharedClip], [String: Double]) {
        var merged = merged
        var incoming: [SharedClip] = []
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" && file.lastPathComponent != own {
            guard let data = try? Data(contentsOf: file),
                  let clips = try? JSONDecoder().decode([SharedClip].self, from: data) else { continue }
            let since = merged[file.lastPathComponent] ?? 0
            incoming += clips.filter { $0.date.timeIntervalSince1970 > since }
            if let newest = clips.map(\.date.timeIntervalSince1970).max() {
                merged[file.lastPathComponent] = max(since, newest)
            }
        }
        return (incoming, merged)
    }
}


/// The same worker handles reads and writes; synchronous file operations never
/// overlap or run on the UI executor. Cancellation prevents queued operations.
protocol ClipboardSyncStorage: Sendable {
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) async
    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double]) async -> ([ClipboardSync.SharedClip], [String: Double])
}

actor ClipboardSyncFileStorage: ClipboardSyncStorage {
    func write(_ clips: [ClipboardSync.SharedClip], to url: URL) {
        guard !Task.isCancelled, let data = try? JSONEncoder().encode(clips) else { return }
        guard !Task.isCancelled else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !Task.isCancelled else { return }
        try? data.write(to: url, options: .atomic)
    }

    func read(in folder: URL, excluding own: String, mergedUpTo: [String: Double]) -> ([ClipboardSync.SharedClip], [String: Double]) {
        guard !Task.isCancelled else { return ([], mergedUpTo) }
        return ClipboardSync.readOthers(in: folder, excluding: own, mergedUpTo: mergedUpTo)
    }
}
