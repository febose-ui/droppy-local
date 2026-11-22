import Foundation

/// Read-only importers for two clipboard apps. Nothing here walks the
/// filesystem on its own: the Settings pane hands us a file the owner picked
/// in an NSOpenPanel. Neither app's data is ever written to.
enum ClipImporters {
    enum Source: Sendable {
        case maccy
        case raycast

        var label: String {
            switch self {
            case .maccy: "Maccy"
            case .raycast: "Raycast"
            }
        }
        var detail: String { "Imported from \(label)" }
        var bundleID: String {
            switch self {
            case .maccy: "com.p0deje.Maccy"
            case .raycast: "com.raycast.macos"
            }
        }
    }

    /// Builds clips for the existing import path. Duplicate text within one
    /// export is dropped here; the service also dedupes against the history.
    static func items(from texts: [String], source: Source) -> [ClipboardItem] {
        var seen = Set<String>()
        return texts.compactMap { raw in
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, seen.insert(text).inserted else { return nil }
            let type: ClipboardItemType = text.contains("func ") || text.contains("import ") || text.contains("class ") ? .code : .all
            return ClipboardItem(type: type, text: text, detail: source.detail, sourceBundleID: source.bundleID)
        }
    }

    // MARK: - Maccy

    private static let maccyKeys = ["value", "text", "string", "content", "plainText", "body"]

    /// Maccy's history export is JSON, usually an object with an `items` array
    /// of records whose text is under `value`. Accept the common shapes.
    static func parseMaccy(_ data: Data) -> [String] {
        textValues(in: anyJSON(data), keys: maccyKeys)
    }

    // MARK: - Raycast

    private static let raycastKeys = ["text", "clipboardText", "content", "value", "string", "plainText", "body"]
    private static let raycastTables = ["clipboard_history", "clipboard", "history", "items"]
    private static let raycastColumns = ["text", "content", "value", "string", "clipboard_text"]

    /// A Raycast export can be JSON records or a CSV with a text column.
    static func parseRaycastExport(_ data: Data) -> [String] {
        let fromJSON = textValues(in: anyJSON(data), keys: raycastKeys)
        if !fromJSON.isEmpty { return fromJSON }
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return parseCSV(text)
    }

    /// Rows returned by sqlite3's `-json` mode. Unknown columns are skipped.
    static func parseRaycastRows(_ rows: [[String: Any]]) -> [String] {
        rows.compactMap { row in
            var found: String?
            for key in raycastColumns { if let value = row[key] as? String { found = value; break } }
            if found == nil { found = row.values.compactMap { $0 as? String }.first }
            let text = found?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
    }

    /// The exact argv used for a local database read. `-readonly` and a bounded
    /// timeout are always present; `runSQLite` never sees a write statement.
    static func sqliteArguments(database: URL, query: String) -> [String] {
        ["-readonly", "-cmd", ".timeout 2000", "-json", database.path, query]
    }

    /// Reads an owner-picked Raycast database. `run` is injectable so tests can
    /// assert the read-only argv and parse rows without spawning sqlite3.
    static func raycastDatabaseTexts(database: URL, run: (([String]) -> [[String: Any]]?)? = nil) -> [String] {
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        let runner = run ?? runSQLite
        for table in raycastTables {
            let query = "SELECT * FROM \(table) ORDER BY rowid DESC LIMIT 500;"
            let rows = runner(sqliteArguments(database: database, query: query)) ?? []
            let texts = parseRaycastRows(rows)
            // Keep first-seen order, drop duplicates from repeated DB rows.
            var seen: Set<String> = []
            let unique = texts.filter { seen.insert($0).inserted }
            if !unique.isEmpty { return unique }
        }
        return []
    }

    // MARK: - Plumbing

    private static func anyJSON(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data)
    }

    /// Recursively collects strings under the given keys. The search starts
    /// with known containers and then any nested object, so an export wrapper
    /// like `{"items": [...]}` works as well as a bare array.
    private static func textValues(in json: Any?, keys: [String]) -> [String] {
        guard let json else { return [] }
        if let strings = json as? [String] { return strings }
        if let object = json as? [String: Any] {
            for key in keys {
                if let value = object[key] as? String {
                    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { return [text] }
                }
            }
            for key in ["items", "history", "clips", "entries", "records", "data", "values"] {
                guard let nested = object[key] else { continue }
                let found = textValues(in: nested, keys: keys)
                if !found.isEmpty { return found }
            }
            return object.values.flatMap { textValues(in: $0, keys: keys) }
        }
        if let array = json as? [Any] { return array.flatMap { textValues(in: $0, keys: keys) } }
        return []
    }

    /// Minimal RFC 4180 reader for an export with a header row.
    private static func parseCSV(_ text: String) -> [String] {
        let records = csvRecords(in: text)
        guard let header = records.first else { return [] }
        let columns = splitCSV(header).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard let index = columns.firstIndex(where: { raycastColumns.contains($0) || $0 == "clipboardtext" }) else { return [] }
        return records.dropFirst().compactMap { record in
            let cells = splitCSV(record)
            guard index < cells.count else { return nil }
            let value = cells[index].trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    /// One element per record, split only on unquoted line breaks — a quoted
    /// field may keep its embedded newlines, so splitting the file first on
    /// "\n" would tear one clip into two. Records keep their raw text for
    /// `splitCSV`; blank physical lines between records are dropped.
    private static func csvRecords(in text: String) -> [String] {
        // A leading BOM is not whitespace, so it would otherwise poison the
        // header's first column name and the whole import came back empty.
        var normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.hasPrefix("\u{FEFF}") { normalized.removeFirst() }
        var records: [String] = []
        var record = ""
        var quoted = false
        var index = normalized.startIndex
        while index < normalized.endIndex {
            let character = normalized[index]
            if quoted {
                record.append(character)
                if character == "\"" {
                    let next = normalized.index(after: index)
                    if next < normalized.endIndex, normalized[next] == "\"" {
                        // "" is an escaped quote inside the field: still quoted.
                        record.append(normalized[next])
                        index = next
                    } else {
                        quoted = false
                    }
                }
            } else if character == "\"" {
                quoted = true
                record.append(character)
            } else if character == "\n" {
                records.append(record)
                record = ""
            } else {
                record.append(character)
            }
            index = normalized.index(after: index)
        }
        records.append(record)
        return records.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func splitCSV(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var quoted = false
        var iterator = line.makeIterator()
        while let character = iterator.next() {
            if quoted {
                if character == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { current.append("\"") }
                        else {
                            quoted = false
                            if next == "," {
                                // A comma immediately after the closing quote
                                // ends this cell, it is not part of the value.
                                cells.append(current); current = ""
                            } else { current.append(next) }
                        }
                    } else { quoted = false }
                } else { current.append(character) }
            } else if character == "\"" {
                quoted = true
            } else if character == "," {
                cells.append(current); current = ""
            } else {
                current.append(character)
            }
        }
        cells.append(current)
        return cells
    }

    private static func runSQLite(_ arguments: [String]) -> [[String: Any]]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // A healthy read takes milliseconds; never wait on a stuck one.
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationStatus == 0, !data.isEmpty else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }
}
