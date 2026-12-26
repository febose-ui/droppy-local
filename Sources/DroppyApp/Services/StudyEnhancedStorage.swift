import Darwin
import Foundation
import SQLite3

/// Read-only access to the school app's (StudyEnhanced's) WebKit local storage:
/// the timetable and the study decks. Droppy never writes to another app's data,
/// so every query opens the database read-only directly through libsqlite3.
enum StudyEnhancedStorage {
    private static let queryTimeoutNanos: UInt64 = 4_000_000_000
    /// The local-storage databases for StudyEnhanced's app bundles.
    static func databasePaths() -> [String] {
        let base = AppRuntime.home
            .appendingPathComponent("Library/WebKit")
        let roots = [
            base.appendingPathComponent("local.ops.studyenhanced/WebsiteData/Default"),
            base.appendingPathComponent("local.studyenhanced.app/WebsiteData/Default"),
        ]

        var paths: [String] = []
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator where url.lastPathComponent == "localstorage.sqlite3" {
                paths.append(url.path)
            }
        }
        return paths
    }

    /// Every value whose key matches a SQL LIKE pattern, decoded from WebKit's
    /// UTF-16 blobs.
    static func values(matching pattern: String, paths: [String]) -> [String: String] {
        readValues(matching: pattern, paths: paths).values
    }

    /// The same read, also reporting whether every database could be read.
    /// A failed sqlite3 run (a locked or damaged file) is not an empty store,
    /// and callers that cache the result must tell the two apart.
    static func readValues(matching pattern: String, paths: [String]) -> (values: [String: String], ok: Bool) {
        guard !pattern.contains("'"), !pattern.contains(";") else { return ([:], false) }
        var values: [String: String] = [:]
        var ok = true
        for path in paths where !path.isEmpty {
            let (rows, success) = query(pattern: pattern, path: path)
            if !success { ok = false }
            for (key, value) in rows { values[key] = value }
        }
        return (values, ok)
    }

    /// Reads the raw value bytes for one exact `ItemTable` key using read-only
    /// `libsqlite3` (never spawning `/usr/bin/sqlite3`). Returns `(nil, true)`
    /// when the database opened cleanly and the key is absent, or `(nil, false)`
    /// on open/query/timeout failure so callers keep their last good cache.
    static func readRawValue(forKey key: String, path: String) -> (data: Data?, ok: Bool) {
        let escaped = SQLiteJSON.uriEscapedPath(path)
        let primary = runRawQuery(uri: "file:\(escaped)?mode=ro", key: key)
        if primary.ok || primary.timedOut { return (primary.data, primary.ok) }
        let fallback = runRawQuery(uri: "file:\(escaped)?mode=ro&immutable=1", key: key)
        return (fallback.data, fallback.ok)
    }

    /// WebKit stores strings as UTF-16, so a NUL in the first bytes is the tell.
    static func text(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if data.count > 1, data[data.startIndex + 1] == 0 {
            return String(data: data, encoding: .utf16LittleEndian)
        }
        return String(data: data, encoding: .utf8)
    }

    private static func query(pattern: String, path: String) -> ([String: String], Bool) {
        let escaped = SQLiteJSON.uriEscapedPath(path)
        let primary = runQuery(uri: "file:\(escaped)?mode=ro", pattern: pattern)
        if primary.ok || primary.timedOut { return (primary.values, primary.ok) }
        let fallback = runQuery(uri: "file:\(escaped)?mode=ro&immutable=1", pattern: pattern)
        return (fallback.values, fallback.ok)
    }

    private static func runQuery(uri: String, pattern: String) -> (values: [String: String], ok: Bool, timedOut: Bool) {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let db = handle else {
            if let handle { sqlite3_close(handle) }
            return ([:], false, false)
        }
        sqlite3_busy_timeout(db, 1000)
        var deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &+ queryTimeoutNanos
        return withUnsafeMutablePointer(to: &deadline) { deadlinePtr in
            sqlite3_progress_handler(db, 10_000, { ctx in
                guard let ctx else { return 0 }
                let limit = ctx.assumingMemoryBound(to: UInt64.self).pointee
                return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= limit ? 1 : 0
            }, deadlinePtr)
            defer {
                sqlite3_progress_handler(db, 0, nil, nil)
                sqlite3_close(db)
            }

            let sql = "SELECT key, value FROM ItemTable WHERE value IS NOT NULL AND key LIKE ? LIMIT 500;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
                if let statement { sqlite3_finalize(statement) }
                let timedOut = sqlite3_errcode(db) == SQLITE_INTERRUPT
                return ([:], false, timedOut)
            }
            defer { sqlite3_finalize(stmt) }

            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt, 1, pattern, -1, transient) == SQLITE_OK else {
                return ([:], false, false)
            }

            var values: [String: String] = [:]
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    guard let key = decodeColumn(stmt, index: 0),
                          let value = decodeColumn(stmt, index: 1) else { continue }
                    values[key] = value
                } else if rc == SQLITE_DONE {
                    return (values, true, false)
                } else {
                    return ([:], false, rc == SQLITE_INTERRUPT)
                }
            }
        }
    }

    private static func runRawQuery(uri: String, key: String) -> (data: Data?, ok: Bool, timedOut: Bool) {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let db = handle else {
            if let handle { sqlite3_close(handle) }
            return (nil, false, false)
        }
        sqlite3_busy_timeout(db, 1000)
        var deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &+ queryTimeoutNanos
        return withUnsafeMutablePointer(to: &deadline) { deadlinePtr in
            sqlite3_progress_handler(db, 10_000, { ctx in
                guard let ctx else { return 0 }
                let limit = ctx.assumingMemoryBound(to: UInt64.self).pointee
                return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= limit ? 1 : 0
            }, deadlinePtr)
            defer {
                sqlite3_progress_handler(db, 0, nil, nil)
                sqlite3_close(db)
            }

            let sql = "SELECT value FROM ItemTable WHERE key = ? LIMIT 1;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
                if let statement { sqlite3_finalize(statement) }
                let timedOut = sqlite3_errcode(db) == SQLITE_INTERRUPT
                return (nil, false, timedOut)
            }
            defer { sqlite3_finalize(stmt) }

            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt, 1, key, -1, transient) == SQLITE_OK else {
                return (nil, false, false)
            }

            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                switch sqlite3_column_type(stmt, 0) {
                case SQLITE_BLOB:
                    guard let ptr = sqlite3_column_blob(stmt, 0) else { return (nil, true, false) }
                    let length = Int(sqlite3_column_bytes(stmt, 0))
                    return (length > 0 ? Data(bytes: ptr, count: length) : nil, true, false)
                case SQLITE_TEXT:
                    guard let ptr = sqlite3_column_text(stmt, 0) else { return (nil, true, false) }
                    let length = Int(sqlite3_column_bytes(stmt, 0))
                    return (length > 0 ? Data(bytes: ptr, count: length) : nil, true, false)
                default:
                    return (nil, true, false)
                }
            } else if rc == SQLITE_DONE {
                return (nil, true, false)
            } else {
                return (nil, false, rc == SQLITE_INTERRUPT)
            }
        }
    }

    private static func decodeColumn(_ stmt: OpaquePointer, index: Int32) -> String? {
        switch sqlite3_column_type(stmt, index) {
        case SQLITE_TEXT:
            guard let ptr = sqlite3_column_text(stmt, index) else { return nil }
            let length = Int(sqlite3_column_bytes(stmt, index))
            let buffer = UnsafeBufferPointer(start: ptr, count: max(0, length))
            return String(decoding: buffer, as: UTF8.self)
        case SQLITE_BLOB:
            guard let ptr = sqlite3_column_blob(stmt, index) else { return nil }
            let length = Int(sqlite3_column_bytes(stmt, index))
            return text(from: Data(bytes: ptr, count: max(0, length)))
        default:
            return nil
        }
    }
}

extension Data {
    init?(hexString: String) {
        let clean = hexString.filter { $0.isHexDigit }
        guard !clean.isEmpty, clean.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self = Data(bytes)
    }
}
