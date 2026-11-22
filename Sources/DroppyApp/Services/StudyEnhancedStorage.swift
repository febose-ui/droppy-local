import Foundation

/// Read-only access to the school app's (StudyEnhanced's) WebKit local storage:
/// the timetable and the study decks. Droppy never writes to another app's data,
/// so every query opens the database read-only.
enum StudyEnhancedStorage {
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
    /// UTF-16 blobs. Keys and values are selected as hex so the pipe can't be
    /// confused by the "|" StudyEnhanced puts in its keys.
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

    /// WebKit stores strings as UTF-16, so a NUL in the first bytes is the tell.
    static func text(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if data.count > 1, data[data.startIndex + 1] == 0 {
            return String(data: data, encoding: .utf16LittleEndian)
        }
        return String(data: data, encoding: .utf8)
    }

    private static func query(pattern: String, path: String) -> ([String: String], Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [
            "-readonly",
            "-cmd", ".timeout 1000",
            path,
            """
            SELECT hex(key) || ':' || hex(value) FROM ItemTable \
            WHERE value IS NOT NULL AND key LIKE '\(pattern)' LIMIT 500;
            """,
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ([:], false)
        }
        // Drain before waiting: a hex blob can be larger than the pipe buffer.
        // And never wait on a stuck reader: .timeout covers a busy lock, but a
        // wedged sqlite3 would hang the caller's actor forever. Same guard the
        // T3 and Grok readers carry.
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: stop)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationStatus == 0,
              let dump = String(data: data, encoding: .utf8) else { return ([:], false) }

        var values: [String: String] = [:]
        for line in dump.split(separator: "\n") {
            let halves = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard halves.count == 2,
                  let keyData = Data(hexString: String(halves[0])),
                  let key = text(from: keyData),
                  let valueData = Data(hexString: String(halves[1])),
                  let value = text(from: valueData) else { continue }
            values[key] = value
        }
        return (values, true)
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
