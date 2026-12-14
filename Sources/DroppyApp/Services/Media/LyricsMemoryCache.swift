import Foundation

/// Small in-memory LRU for lyrics already fetched in this session. The disk
/// cache is bounded at 50 tracks; keeping unbounded dictionaries in memory
/// beside it meant a long listening session retained every raw lyric and every
/// built line list forever. Raw text is held only until its lines are built —
/// after that the built lines answer replays on their own.
struct LyricsMemoryCache {
    struct Entry {
        var raw: LyricsService.Fetched?
        var lines: [LyricsService.Line]?
        var approximate = false
    }

    let limit: Int
    private(set) var entries: [String: Entry] = [:]
    private var order: [String] = []

    init(limit: Int = LyricsCacheStore.defaultLimit) {
        self.limit = max(1, limit)
    }

    var count: Int { entries.count }

    /// Reads are recency events: replaying an old song keeps it alive while a
    /// never-replayed song is the first to leave.
    mutating func entry(for key: String) -> Entry? {
        guard let entry = entries[key] else { return nil }
        touch(key)
        return entry
    }

    mutating func storeRaw(_ raw: LyricsService.Fetched, for key: String) {
        var entry = entries[key] ?? Entry()
        entry.raw = raw
        entries[key] = entry
        touch(key)
    }

    mutating func storeLines(_ lines: [LyricsService.Line], approximate: Bool, for key: String) {
        var entry = entries[key] ?? Entry()
        entry.lines = lines
        entry.approximate = approximate
        // The built lines make the large raw source redundant for future
        // replays. Keeping both doubled the memory cost of every cached song.
        entry.raw = nil
        entries[key] = entry
        touch(key)
    }

    mutating func removeAll() {
        entries.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > limit {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}
