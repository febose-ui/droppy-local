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

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Droppy Local/Clipboard", isDirectory: true),
         defaults: UserDefaults = .standard) {
        self.folder = folder
        self.defaults = defaults
    }

    var isEnabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? false }

    /// This Mac's file name: a random ID kept in preferences, not the host name.
    var machineID: String {
        if let id = defaults.string(forKey: Self.machineKey) { return id }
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
        } else if !isEnabled, let ticker {
            ticker.cancel()
            self.ticker = nil
            itemsObserver = nil
            writeWork?.cancel()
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

    func writeOwn(_ items: [ClipboardItem]) {
        let clips = Self.shareable(items)
        let url = folder.appendingPathComponent("\(machineID).json")
        let folder = self.folder
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(clips) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Adds clips other Macs saved since they were last merged here, so a clip
    /// deleted on this Mac is not brought back by a later read. The files are
    /// read in the background: iCloud may have to download them first.
    func mergeOthers(into clipboard: ClipboardService) {
        let own = "\(machineID).json"
        let folder = self.folder
        let merged = defaults.dictionary(forKey: Self.mergedKey) as? [String: Double] ?? [:]
        Task.detached(priority: .utility) { [weak self] in
            let (incoming, updated) = Self.readOthers(in: folder, excluding: own, mergedUpTo: merged)
            await self?.finishMerge(incoming, updated, into: clipboard)
        }
    }

    private func finishMerge(_ incoming: [SharedClip], _ merged: [String: Double], into clipboard: ClipboardService) {
        defaults.set(merged, forKey: Self.mergedKey)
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
