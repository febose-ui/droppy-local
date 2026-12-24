import Darwin
import Foundation

/// One lyrics result kept on disk so the next play of the same song does not
/// have to hit lrclib.net again. Only the song, the artist and the two raw
/// lyric strings are stored — nothing about the user or the listening history
/// beyond the bounded set of recent songs.
struct LyricsCacheEntry: Codable, Equatable, Sendable {
    let track: String
    let artist: String
    let syncedLyrics: String?
    let plainLyrics: String?
    let savedAt: Date
}

/// A small, bounded, on-disk cache of the last fetched lyrics. Every method
/// that touches the filesystem is synchronous and must be called off the main
/// thread; the `Async` wrappers do exactly that. Tests inject a temporary
/// directory, so no live Application Support path is ever written here.
enum LyricsCacheStore {
    static let defaultLimit = 50
    static let maxEntryBytes = 2 * 1024 * 1024
    static let folderName = "LyricsCache"

    /// Application Support/<bundle id>/LyricsCache, honouring isolated reviews.
    static func defaultDirectory(applicationSupport: URL = AppRuntime.applicationSupport) -> URL {
        applicationSupport
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.febose.droppy", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// A stable, filesystem-safe file name: FNV-1a 64-bit of artist + track.
    /// No path components from the song text can reach the filesystem.
    static func key(track: String, artist: String) -> String {
        let text = "\(artist)\u{1F}\(track)"
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }

    static func fileURL(in directory: URL, key: String) -> URL {
        directory.appendingPathComponent("\(key).json", isDirectory: false)
    }

    /// Oldest files to remove to get back under `limit`. Pure so eviction order
    /// is testable without writing anything.
    static func evictable(_ files: [(url: URL, modified: Date)], limit: Int) -> [URL] {
        guard limit >= 0, files.count > limit else { return [] }
        return files.sorted { $0.modified < $1.modified }
            .prefix(files.count - limit)
            .map(\.url)
    }

    // MARK: - Synchronous filesystem work (call off the main thread)

    static func load(key: String, directory: URL) -> LyricsCacheEntry? {
        guard !key.isEmpty, !key.contains("/"), !key.contains("\0") else { return nil }
        let file = fileURL(in: directory, key: key)
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              st.st_size <= maxEntryBytes else { return nil }
        let expected = Int(st.st_size)
        guard let data = try? handle.read(upToCount: expected + 1),
              data.count == expected,
              let entry = try? JSONDecoder().decode(LyricsCacheEntry.self, from: data) else { return nil }
        return entry
    }

    @discardableResult
    static func save(_ entry: LyricsCacheEntry, key: String, directory: URL, limit: Int = defaultLimit) -> Bool {
        let fileManager = FileManager.default
        guard (try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])) != nil else { return false }
        guard let data = try? JSONEncoder().encode(entry) else { return false }
        let file = fileURL(in: directory, key: key)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return false }
        chmod(file.path, 0o600)

        var files: [(url: URL, modified: Date)] = []
        let contents = (try? fileManager.contentsOfDirectory(at: directory,
                                                             includingPropertiesForKeys: [.contentModificationDateKey],
                                                             options: .skipsHiddenFiles)) ?? []
        for url in contents where url.pathExtension == "json" {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? Date.distantPast
            files.append((url, modified))
        }
        for stale in evictable(files, limit: limit) { try? fileManager.removeItem(at: stale) }
        return true
    }

    // MARK: - Main-thread-safe wrappers

    static func loadAsync(key: String, directory: URL) async -> LyricsCacheEntry? {
        await StructuredOffMain.immediate(priority: .utility) { load(key: key, directory: directory) }
    }

    static func saveAsync(_ entry: LyricsCacheEntry, key: String, directory: URL, limit: Int = defaultLimit) async {
        await StructuredOffMain.immediate(priority: .utility) {
            _ = save(entry, key: key, directory: directory, limit: limit)
        }
    }
}
