import Darwin
import Foundation

/// Which file a recorded path meant, checked again later so a different
/// file that has since taken the path is never used in its place.
///
/// Recorded as `v2:<volume UUID>:<file number>`. Both survive a restart and
/// a remount of the volume, and a Finder rename or a move within the volume
/// keeps them. The older form (`fileResourceIdentifier`, 16 bytes: the file
/// number then a volume number that changes on every mount, so a restart
/// made every saved file look replaced) is still read, by its file number
/// alone; nothing writes it except on a volume without a UUID.
///
/// Limit: a file number names one file, not a document. An editor that
/// saves by writing a new file and swapping it in gives the document a new
/// number, so an edited document reads as a different file. Callers fail
/// closed on that rather than guess.
enum FileIdentity {
    private static let prefix = "v2:"
    private static let keys: Set<URLResourceKey> = [.fileIdentifierKey, .volumeUUIDStringKey]

    /// The identity to record for the file at `url`; nil when it can't be
    /// read (gone, no access).
    static func current(for url: URL) -> String? {
        guard let values = try? fresh(url).resourceValues(forKeys: keys), let number = values.fileIdentifier else {
            return nil
        }
        if let volume = values.volumeUUIDString, !volume.isEmpty {
            return prefix + volume + ":" + String(number)
        }
        return legacy(for: url)
    }

    /// The older 16-byte form, as `ShelfTrayStore` recorded it before v2.
    static func legacy(for url: URL) -> String? {
        guard let values = try? fresh(url).resourceValues(forKeys: [.fileResourceIdentifierKey]),
              let identifier = values.fileResourceIdentifier as? NSData else { return nil }
        return identifier.base64EncodedString()
    }

    /// Whether the file at `url` is the recorded one. Nil when the current
    /// file's identity can't be read; callers that act on the file treat
    /// that as "no". An unrecognised record never matches.
    static func matches(_ recorded: String, _ url: URL) -> Bool? {
        guard let values = try? fresh(url).resourceValues(forKeys: keys), let number = values.fileIdentifier else {
            return nil
        }
        if recorded.hasPrefix(prefix) {
            let parts = recorded.dropFirst(prefix.count).split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, let recordedNumber = UInt64(parts[1]) else { return false }
            guard let volume = values.volumeUUIDString, !volume.isEmpty else { return nil }
            return String(parts[0]) == volume && recordedNumber == number
        }
        guard let recordedNumber = legacyFileNumber(recorded) else { return false }
        return recordedNumber == number
    }

    /// True only for a v2 `<volume UUID>:<file number>` record whose volume
    /// and file number can both be verified.
    static func isStable(_ recorded: String) -> Bool {
        guard recorded.hasPrefix(prefix) else { return false }
        let parts = recorded.dropFirst(prefix.count).split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && UInt64(parts[1]) != nil
    }

    /// The file number inside an older 16-byte record (little-endian).
    static func legacyFileNumber(_ recorded: String) -> UInt64? {
        guard let data = Data(base64Encoded: recorded), data.count == 16 else { return nil }
        return data.prefix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }


    /// Resolves the current path of an already-open descriptor on the same volume.
    static func currentPath(ofInode inode: UInt64, onVolumeOf probePath: String) -> String? {
        var probe = URL(fileURLWithPath: probePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: probe.path), probe.path != "/" {
            probe.deleteLastPathComponent()
        }
        var volume = statfs()
        guard statfs(probe.path, &volume) == 0 else { return nil }
        var fsid = volume.f_fsid
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fsgetpath(&buffer, buffer.count, &fsid, inode) >= 0 else { return nil }
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    /// Resolves the current path for a recorded identity on the captured volume.
    static func currentPath(for recorded: String, onVolumeOf probePath: String) -> String? {
        guard let fileNumber = stableFileNumber(of: recorded) else { return nil }
        return currentPath(ofInode: fileNumber, onVolumeOf: probePath)
    }

    /// File number stable enough to hand to fsgetpath, when the format records one.
    static func stableFileNumber(of recorded: String) -> UInt64? {
        if recorded.hasPrefix(prefix) {
            let parts = recorded.dropFirst(prefix.count).split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            return UInt64(parts[1])
        }
        return legacyFileNumber(recorded)
    }

    /// A URL with nothing cached. A URL keeps the resource values it has
    /// read, so one held across a move or replacement would describe the
    /// file that used to be there.
    private static func fresh(_ url: URL) -> URL {
        var fresh = URL(fileURLWithPath: url.path)
        fresh.removeAllCachedResourceValues()
        return fresh
    }

    /// True for a record in the older form, which a verified file upgrades.
    static func isLegacy(_ recorded: String) -> Bool { !recorded.hasPrefix(prefix) }
}
