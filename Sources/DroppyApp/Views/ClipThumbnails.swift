import AppKit

/// Bounded thumbnail cache for Clips. Full image files stay on disk; only
/// display-sized bitmaps are retained, deduplicated by path and file stamp.
actor ClipThumbnailStore {
    static let shared = ClipThumbnailStore()

    static let maximumBytes = 12 * 1024 * 1024
    static let maximumEntries = 48

    private struct Key: Hashable {
        let path: String
        let size: Int64
        let modified: TimeInterval
    }

    private struct Entry {
        let art: ClipArtwork.Art
        let bytes: Int
        var access: UInt64
    }

    private var entries: [Key: Entry] = [:]
    private var inFlight: [Key: Task<ClipArtwork.Art, Never>] = [:]
    private var accessCounter: UInt64 = 0
    private var bytes = 0
    private var completedLoads = 0

    func load(path: String) async -> ClipArtwork.Art {
        guard !path.isEmpty else { return ClipArtwork.Art(image: nil, pixelSize: nil) }
        let stamp = await Task.detached(priority: .utility) {
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            return (
                size: (attributes?[.size] as? NSNumber)?.int64Value ?? -1,
                modified: (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            )
        }.value
        let key = Key(path: path, size: stamp.size, modified: stamp.modified)
        accessCounter &+= 1
        if var entry = entries[key] {
            entry.access = accessCounter
            entries[key] = entry
            return entry.art
        }
        if let task = inFlight[key] { return await task.value }

        let task = Task.detached(priority: .utility) { await ClipArtwork.load(path: path) }
        inFlight[key] = task
        let art = await task.value
        inFlight.removeValue(forKey: key)
        completedLoads += 1
        guard art.image != nil else { return art }

        let artBytes = Self.decodedBytes(art.image)
        entries[key] = Entry(art: art, bytes: artBytes, access: accessCounter)
        bytes += artBytes
        evictIfNeeded()
        return art
    }

    private func evictIfNeeded() {
        while bytes > Self.maximumBytes || entries.count > Self.maximumEntries,
              let victim = entries.min(by: { $0.value.access < $1.value.access })?.key,
              let entry = entries.removeValue(forKey: victim) {
            bytes -= entry.bytes
        }
    }

    private static func decodedBytes(_ image: NSImage?) -> Int {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        return cg.bytesPerRow * cg.height
    }

    func statistics() -> (entries: Int, bytes: Int, completedLoads: Int) {
        (entries.count, bytes, completedLoads)
    }

    func resetForTesting() {
        entries.removeAll()
        inFlight.removeAll()
        bytes = 0
        completedLoads = 0
    }
}
