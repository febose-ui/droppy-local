import Foundation
import os
import SQLite3

/// Notes on disk: `~/.notchagent/notes.db`, next to the agents' data, readable
/// only by this user (folder 0700, files 0600). One row per note: a few columns
/// to sort and query by, and the whole note as JSON so new fields need no
/// schema change. Loading is synchronous (the page needs it at launch);
/// writes go to a serial queue and only touch rows that changed.
final class NotesDatabase: @unchecked Sendable {
    static var defaultURL: URL { AppRuntime.home.appendingPathComponent(".notchagent/notes.db") }
    static let legacyKey = "islandNotes.v1"
    static let importedMarker = "imported.islandNotes.v1"

    let url: URL
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "local.febose.droppy.notes", qos: .utility)
    /// What each row holds now, so a save writes only the differences.
    private var saved: [UUID: Data] = [:]

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    /// The real app's database, or nil in review and isolated runs.
    static func production() -> NotesDatabase? {
        AppRuntime.isIsolated ? nil : NotesDatabase(url: defaultURL)
    }

    init?(url: URL) {
        self.url = url
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        db = handle
        sqlite3_busy_timeout(handle, 2000)
        guard exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS notes(
          id TEXT PRIMARY KEY, sort_index REAL NOT NULL DEFAULT 0, created_at REAL, due_at REAL,
          completed_at REAL, is_completed INTEGER NOT NULL DEFAULT 0, data TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        """) else {
            sqlite3_close(handle)
            db = nil
            return nil
        }
        for suffix in ["", "-wal", "-shm"] { chmod(url.path + suffix, 0o600) }
    }

    deinit {
        // No queue.sync: a queued write block retains `self`, so deinit can
        // only fire once every queued write has already finished. When the
        // last reference was such a block, deinit runs on this very queue and
        // libdispatch crashes on the self-sync (dispatch_sync onto a serial
        // queue the current thread already owns).
        if let db { sqlite3_close(db) }
    }

    // MARK: Reading

    /// Every note, in saved order. A row that doesn't decode is skipped here
    /// but stays in the file untouched.
    func loadAll() -> [IslandNote] {
        queue.sync {
            var notes: [IslandNote] = []
            let decoder = JSONDecoder()
            query("SELECT id, data FROM notes ORDER BY sort_index, created_at") { statement in
                guard let id = Self.text(statement, 0).flatMap(UUID.init(uuidString:)),
                      let json = Self.text(statement, 1), let data = json.data(using: .utf8) else { return }
                if let note = try? decoder.decode(IslandNote.self, from: data) {
                    notes.append(note)
                    saved[id] = data
                }
            }
            return notes
        }
    }

    func meta(_ key: String) -> String? {
        queue.sync {
            var value: String?
            query("SELECT value FROM meta WHERE key = ?", bind: [key]) { value = Self.text($0, 0) }
            return value
        }
    }

    // MARK: Writing

    /// Writes the differences from the last save; the list's order becomes `sort_index` order.
    func save(_ notes: [IslandNote]) {
        queue.async { self.write(notes, meta: nil) }
    }

    /// Waits for queued writes, for quitting and tests.
    func flush() { queue.sync {} }

    /// Upserts changed notes and deletes missing ones in one transaction.
    @discardableResult
    private func write(_ notes: [IslandNote], meta: (String, String)?) -> Bool {
        var next: [UUID: Data] = [:]
        var changed: [IslandNote] = []
        for note in notes {
            let data: Data
            if let encoded = try? Self.encoder.encode(note) {
                data = encoded
            } else if let previous = saved[note.id] {
                // A value that can't be encoded (a non-finite sortIndex, for
                // instance) must not look like a deletion: keep the last good
                // bytes until the note is repaired.
                next[note.id] = previous
                continue
            } else {
                continue
            }
            next[note.id] = data
            if saved[note.id] != data { changed.append(note) }
        }
        let removed = saved.keys.filter { next[$0] == nil }
        guard !changed.isEmpty || !removed.isEmpty || meta != nil else { return true }
        guard exec("BEGIN IMMEDIATE") else { return false }
        var ok = true
        for note in changed {
            guard let data = next[note.id] else { continue }
            ok = ok && run("""
            INSERT INTO notes(id, sort_index, created_at, due_at, completed_at, is_completed, data) VALUES(?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET sort_index = excluded.sort_index, created_at = excluded.created_at, due_at = excluded.due_at,
              completed_at = excluded.completed_at, is_completed = excluded.is_completed, data = excluded.data
            """, bind: [note.id.uuidString, note.sortIndex, note.createdAt.timeIntervalSince1970, note.dueAt?.timeIntervalSince1970,
                        note.completedAt?.timeIntervalSince1970, note.isCompleted ? 1 : 0, String(decoding: data, as: UTF8.self)])
        }
        for id in removed { ok = ok && run("DELETE FROM notes WHERE id = ?", bind: [id.uuidString]) }
        if let meta { ok = ok && run("INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)", bind: [meta.0, meta.1]) }
        guard ok, exec("COMMIT") else {
            exec("ROLLBACK")
            return false
        }
        saved = next
        return true
    }

    // MARK: Import

    enum ImportResult: Equatable {
        case alreadyImported
        case nothingToImport
        case imported(count: Int, backup: URL?)
        case failed

        var importedCount: Int? {
            if case .imported(let count, _) = self { return count }
            return nil
        }
    }

    /// Brings `islandNotes.v1` in once. The old value is copied to a backup
    /// file beside the database and left in preferences as well; notes already
    /// in the database are kept, and the marker is written in the same
    /// transaction as the notes, so a failure just tries again next launch.
    @discardableResult
    func importLegacy(from defaults: UserDefaults, now: Date = Date()) -> ImportResult {
        if meta(Self.importedMarker) != nil { return .alreadyImported }
        let stamp = Self.isoStamp(from: now)
        guard let data = defaults.data(forKey: Self.legacyKey), !data.isEmpty else {
            return queue.sync { write(currentNotes(), meta: (Self.importedMarker, stamp)) } ? .nothingToImport : .failed
        }
        let backup = writeBackup(data, now: now)
        let legacy = Self.decodeLegacy(data, now: now)
        return queue.sync {
            var merged = currentNotes()
            let known = Set(merged.map(\.id))
            merged += legacy.filter { !known.contains($0.id) }
            return write(merged, meta: (Self.importedMarker, stamp)) ? .imported(count: legacy.count, backup: backup) : .failed
        }
    }

    /// Old notes one by one, so a damaged entry can't take the rest with it.
    /// An entry that won't decode still keeps its text if it has any.
    static func decodeLegacy(_ data: Data, now: Date) -> [IslandNote] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        var seen = Set<UUID>()
        return array.enumerated().compactMap { offset, element -> IslandNote? in
            var note: IslandNote
            // `data(withJSONObject:)` raises (not throws) on a bare number or string.
            if JSONSerialization.isValidJSONObject(element), let item = try? JSONSerialization.data(withJSONObject: element),
               let decoded = try? JSONDecoder().decode(IslandNote.self, from: item), !decoded.text.isEmpty {
                note = decoded
            } else if let object = element as? [String: Any], let text = object["text"] as? String, !text.isEmpty {
                note = IslandNote(text: text)
            } else {
                return nil
            }
            // A duplicate legacy id must not overwrite a different note on import.
            if !seen.insert(note.id).inserted {
                note.id = UUID()
                seen.insert(note.id)
            }
            note.sortIndex = Double(offset)
            // Keep the old list's order for notes that never had a creation time.
            if note.createdAt == Date(timeIntervalSinceReferenceDate: 0) {
                note.createdAt = now.addingTimeInterval(Double(offset - array.count))
            }
            return note
        }
    }

    private static let backupDateFormatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()

    private static func isoStamp(from date: Date) -> String {
        date.ISO8601Format()
    }

    private func writeBackup(_ data: Data, now: Date) -> URL? {
        let folder = url.deletingLastPathComponent()
        let stamp = Self.backupDateFormatterLock.withLock { $0.string(from: now) }
        let file = folder.appendingPathComponent("notes-v1-backup-\(stamp).json")
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return nil }
        return file
    }

    /// The rows as notes, on the queue.
    private func currentNotes() -> [IslandNote] {
        var notes: [IslandNote] = []
        let decoder = JSONDecoder()
        query("SELECT data FROM notes ORDER BY sort_index, created_at") { statement in
            if let json = Self.text(statement, 0), let data = json.data(using: .utf8),
               let note = try? decoder.decode(IslandNote.self, from: data) { notes.append(note) }
        }
        return notes
    }

    // MARK: SQLite

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func prepare(_ sql: String, bind values: [Any?]) -> OpaquePointer? {
        guard let db else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as String: sqlite3_bind_text(statement, index, value, -1, transient)
            case let value as Double: sqlite3_bind_double(statement, index, value)
            case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
            default: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    private func run(_ sql: String, bind values: [Any?]) -> Bool {
        guard let statement = prepare(sql, bind: values) else { return false }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_DONE
    }

    private func query(_ sql: String, bind values: [Any?] = [], row: (OpaquePointer) -> Void) {
        guard let statement = prepare(sql, bind: values) else { return }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    }

    private static func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }
}
