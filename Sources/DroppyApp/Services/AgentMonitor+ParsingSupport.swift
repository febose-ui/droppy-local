import Darwin
import Foundation

extension AgentActivityReader {
    // MARK: Shared

    static func finalizeSteps(_ newestFirst: [(ReplayStep.Kind, String, Date?)]) -> [ReplayStep] {
        newestFirst.reversed().enumerated().map { index, item in
            ReplayStep(id: index + 1, kind: item.0, text: item.1, date: item.2 ?? .distantPast)
        }
    }

    /// Collapses markdown clutter and whitespace into one readable, redacted reply line.
    static let codeFenceRegex = try! NSRegularExpression(pattern: #"```[\s\S]*?```"#)
    static let markdownNoiseRegex = try! NSRegularExpression(pattern: #"[`*_#>]"#)
    static let whitespaceRegex = try! NSRegularExpression(pattern: #"\s+"#)
    static let xmlTagRegex = try! NSRegularExpression(pattern: #"<([A-Za-z_][\w-]*)[^>]*>[\s\S]*?</\1>"#)
    static let imageAttachmentRegex = try! NSRegularExpression(pattern: #"\[(Attached image|Image)[^\]]*\]"#)

    static func replacing(_ regex: NSRegularExpression, in text: String, with replacement: String) -> String {
        let nsRange = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: replacement)
    }

    static func cleanReply(_ raw: String, limit: Int = 180) -> String? {
        let noFences = replacing(codeFenceRegex, in: raw, with: " ")
        let stripped = cleanPrompt(noFences) ?? ""
        let noMarkdown = replacing(markdownNoiseRegex, in: stripped, with: "")
        let trimmed = replacing(whitespaceRegex, in: noMarkdown, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let redacted = SecretRedactor.redact(trimmed)
        if redacted.count <= limit { return redacted }
        return String(redacted.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Parsed only when the file has changed, since a transcript can be tens of megabytes.
    func digest(of file: URL, using parse: ([Data]) -> Digest) -> Digest {
        guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return Digest()
        }
        if let cached = cache[file], cached.modified == modified {
            // A hit still counts as read by this pass, or an unchanged but live
            // session would be pruned as if it had gone away.
            cache[file] = (modified, cached.digest, cacheGeneration)
            return cached.digest
        }
        let result = parse(Self.tailLines(of: file))
        cache[file] = (modified, result, cacheGeneration)
        return result
    }

    /// Drops digests this scan pass did not read. Called at the end of every
    /// `sessions()` pass; entries are only ever a cache over files on disk.
    func pruneTranscriptCache() {
        guard !cache.isEmpty else { return }
        cache = cache.filter { $0.value.generation == cacheGeneration }
    }

    static func tailLines(of file: URL) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let offset = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd() else { return [] }
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true).map { Data($0) }
        // The first line of a partial read starts mid-record.
        if offset > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    static func json(_ line: Data) -> [String: Any]? {
        guard line.count <= longestLine else { return nil }
        return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    /// Drops the tags and attachment notes tools add around what the person typed.
    static func cleanPrompt(_ raw: String) -> String? {
        let noTags = replacing(xmlTagRegex, in: raw, with: " ")
        let noImages = replacing(imageAttachmentRegex, in: noTags, with: " ")
        let cleaned = replacing(whitespaceRegex, in: noImages, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func projectName(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        return url.deletingLastPathComponent().lastPathComponent == "scratch" ? "Scratch" : url.lastPathComponent
    }

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return FastISO8601.parse(text)
    }

}
