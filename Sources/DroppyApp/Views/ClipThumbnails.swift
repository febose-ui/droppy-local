import AppKit

/// Bounded thumbnail cache for Clips. Full image files stay on disk; only
/// display-sized bitmaps are retained, deduplicated by path and file stamp.
actor ClipThumbnailStore {
    static let shared = ClipThumbnailStore()

    static let maximumBytes = 12 * 1024 * 1024
    static let maximumEntries = 48

    /// The file stamp a cached decode was made from. A changed size or
    /// modification date replaces the thumbnail; an unchanged one is a hit.
    private struct Stamp: Equatable {
        let size: Int64
        let modified: TimeInterval
    }

    private struct Entry {
        let art: ClipArtwork.Art
        let stamp: Stamp
        let bytes: Int
        var access: UInt64
    }

    typealias Decoder = @Sendable (String) -> ClipArtwork.Art

    private let decode: Decoder
    private var entries: [String: Entry] = [:]
    private var inFlight: [String: Task<ClipArtwork.Art, Never>] = [:]
    private var loadGenerations: [String: UInt64] = [:]
    private var accessCounter: UInt64 = 0
    private var bytes = 0
    private var completedLoads = 0
    private var statCount = 0

    init(decode: @escaping Decoder = { ClipArtwork.loadSync(path: $0) }) {
        self.decode = decode
    }

    func load(path: String) async -> ClipArtwork.Art {
        guard !path.isEmpty else { return ClipArtwork.Art(image: nil, pixelSize: nil) }
        // The stamp read is a single `stat`. It runs here rather than in a
        // detached task: a cached card used to pay a task hop (and cooperative
        // thread hand-off) before it could return art it already had, on every
        // re-render and every scroll pass. The actor's serial executor makes
        // one cheap syscall at a time, which is well below a thread hop.
        let stamp = stamp(atPath: path)
        accessCounter &+= 1
        if var entry = entries[path], entry.stamp == stamp {
            entry.access = accessCounter
            entries[path] = entry
            return entry.art
        }
        if let task = inFlight[path] { return await task.value }

        let decoder = decode
        loadGenerations[path, default: 0] &+= 1
        let generation = loadGenerations[path] ?? 0
        let task = Task {
            await StructuredOffMain.immediate(priority: .utility) { decoder(path) }
        }
        inFlight[path] = task
        let art = await task.value
        if loadGenerations[path] == generation { inFlight.removeValue(forKey: path) }
        completedLoads += 1
        guard art.image != nil else {
            if loadGenerations[path] == generation, let old = entries.removeValue(forKey: path) { bytes -= old.bytes }
            return art
        }
        guard loadGenerations[path] == generation else { return art }

        let artBytes = Self.decodedBytes(art.image)
        if let old = entries[path] { bytes -= old.bytes }
        entries[path] = Entry(art: art, stamp: stamp, bytes: artBytes, access: accessCounter)
        bytes += artBytes
        evictIfNeeded()
        return art
    }

    private func stamp(atPath path: String) -> Stamp {
        statCount += 1
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return Stamp(
            size: (attributes?[.size] as? NSNumber)?.int64Value ?? -1,
            modified: (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        )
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

    /// Drops the cached bitmaps (and their synchronous mirror) for paths that
    /// are no longer in the history — a removed clip or a cleared history.
    /// Pinned clips that stay visible keep theirs.
    func forget(paths: Set<String>) {
        guard !paths.isEmpty else { return }
        for path in paths {
            if let entry = entries.removeValue(forKey: path) { bytes -= entry.bytes }
            loadGenerations[path, default: 0] &+= 1
            inFlight.removeValue(forKey: path)?.cancel()
        }
        Task { @MainActor in ClipArtworkMemo.forget(paths: paths) }
    }

    func statistics() -> (entries: Int, bytes: Int, completedLoads: Int, statCount: Int) {
        (entries.count, bytes, completedLoads, statCount)
    }

    func resetForTesting() async {
        entries.removeAll()
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        loadGenerations.removeAll()
        bytes = 0
        completedLoads = 0
        statCount = 0
        await MainActor.run { ClipArtworkMemo.reset() }
    }
}

/// A synchronous, bounded mirror of the most recent thumbnails the store
/// returned. Actor calls are asynchronous, so a card that is recreated — a tab
/// switch back to Clips, a scroll pass returning to a row — would draw its
/// placeholder for at least one frame even when the bitmap is already decoded
/// in memory. Seeding from this map lets the first frame show the previous
/// image; the store still revalidates the file stamp and replaces it if the
/// file changed. It holds the same `NSImage` objects the store caches, never a
/// second decode, and keeps only a screenful so evicted art is released.
@MainActor
enum ClipArtworkMemo {
    static let limit = 16
    private static var order: [String] = []
    private static var arts: [String: ClipArtwork.Art] = [:]

    static func art(for path: String) -> ClipArtwork.Art? {
        arts[path]
    }

    static func remember(_ art: ClipArtwork.Art, for path: String) {
        guard art.image != nil else { return }
        if arts[path] == nil { order.append(path) }
        arts[path] = art
        while order.count > limit {
            arts.removeValue(forKey: order.removeFirst())
        }
    }

    static func reset() {
        order.removeAll()
        arts.removeAll()
    }

    static func forget(paths: Set<String>) {
        guard !paths.isEmpty else { return }
        for path in paths { arts.removeValue(forKey: path) }
        order.removeAll { paths.contains($0) }
    }

    static var count: Int { arts.count }
}
