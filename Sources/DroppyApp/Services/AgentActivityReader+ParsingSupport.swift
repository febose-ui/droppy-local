import Foundation

extension AgentActivityReader {
    // MARK: Shared

    static func finalizeSteps(_ newestFirst: [(ReplayStep.Kind, String, Date?)]) -> [ReplayStep] {
        newestFirst.reversed().enumerated().map { index, item in
            ReplayStep(id: index + 1, kind: item.0, text: item.1, date: item.2 ?? .distantPast)
        }
    }

    /// Collapses markdown clutter and whitespace into one readable, redacted reply line.
    private static let codeFenceRegex = try! NSRegularExpression(pattern: #"```[\s\S]*?```"#)
    private static let markdownNoiseRegex = try! NSRegularExpression(pattern: #"[`*_#>]"#)
    private static let whitespaceRegex = try! NSRegularExpression(pattern: #"\s+"#)
    private static let xmlTagRegex = try! NSRegularExpression(pattern: #"<([A-Za-z_][\w-]*)[^>]*>[\s\S]*?</\1>"#)
    private static let imageAttachmentRegex = try! NSRegularExpression(pattern: #"\[(Attached image|Image)[^\]]*\]"#)

    private static func replacing(_ regex: NSRegularExpression, in text: String, with replacement: String) -> String {
        let nsRange = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: replacement)
    }

    static func cleanReply(_ raw: String, limit: Int = 180) -> String? {
        let noFences = raw.contains("```") ? replacing(codeFenceRegex, in: raw, with: " ") : raw
        let stripped = cleanPrompt(noFences) ?? ""
        let noMarkdown = stripped.contains(where: { $0 == "`" || $0 == "*" || $0 == "_" || $0 == "#" || $0 == ">" })
            ? replacing(markdownNoiseRegex, in: stripped, with: "")
            : stripped
        let trimmed = replacing(whitespaceRegex, in: noMarkdown, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let redacted = SecretRedactor.redact(trimmed)
        if redacted.count <= limit { return redacted }
        return String(redacted.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Zero-copy tail buffer: walks newline-delimited slices backwards without
    /// copying every line of a 2 MB transcript into individual heap `Data`s.
    struct TailBuffer {
        let data: Data
        let dropFirstLine: Bool

        func forEachLineReversed(_ visit: (Data.SubSequence) -> Bool) {
            guard !data.isEmpty else { return }
            let startBound: Data.Index
            if dropFirstLine, let firstNewline = data.firstIndex(of: 0x0A) {
                startBound = data.index(after: firstNewline)
            } else {
                startBound = data.startIndex
            }
            var end = data.endIndex
            while end > startBound {
                // Trim trailing newlines.
                while end > startBound, data[data.index(before: end)] == 0x0A {
                    end = data.index(before: end)
                }
                guard end > startBound else { break }
                var lineStart = end
                while lineStart > startBound {
                    let prev = data.index(before: lineStart)
                    if data[prev] == 0x0A { break }
                    lineStart = prev
                }
                let slice = data[lineStart..<end]
                if !slice.isEmpty, !visit(slice) { break }
                end = lineStart
            }
        }
    }

    /// Drops digests this scan pass did not read. Called at the end of every
    /// `sessions()` pass; entries are only ever a cache over files on disk.
    func pruneTranscriptCache() {
        guard !cache.isEmpty else { return }
        cache = cache.filter { $0.value.generation == cacheGeneration }
    }

    /// Parsed only when the file has changed, since a transcript can be tens of megabytes.
    func digest(of file: URL, knownModified: Date? = nil, using parse: (TailBuffer) -> Digest) -> Digest {
        guard let modified = knownModified ?? (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return Digest()
        }
        if let cached = cache[file], cached.modified == modified { return cached.digest }
        let result = parse(Self.tailBuffer(of: file))
        cache[file] = (modified, result, cacheGeneration)
        return result
    }

    private static func tailBuffer(of file: URL) -> TailBuffer {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return TailBuffer(data: Data(), dropFirstLine: false) }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return TailBuffer(data: Data(), dropFirstLine: false) }
        let offset = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd() else {
            return TailBuffer(data: Data(), dropFirstLine: false)
        }
        return TailBuffer(data: data, dropFirstLine: offset > 0)
    }

    static func json(_ line: Data.SubSequence) -> [String: Any]? {
        guard line.count <= longestLine else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
    }

    /// Drops the tags and attachment notes tools add around what the person typed.
    static func cleanPrompt(_ raw: String) -> String? {
        let noTags = raw.contains("<") ? replacing(xmlTagRegex, in: raw, with: " ") : raw
        let noImages = noTags.contains("[") ? replacing(imageAttachmentRegex, in: noTags, with: " ") : noTags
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
