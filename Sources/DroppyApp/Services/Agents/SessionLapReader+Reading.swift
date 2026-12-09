import Foundation

extension SessionLapReader {
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return FastISO8601.parse(text)
    }

    struct LogChunk {
        /// Newline-terminated records only. A trailing partial record is left
        /// for the next incremental read rather than being consumed half-parsed.
        let lines: [Data]
        let finalPartial: Data?
        let consumedLength: Int
        let fileLength: Int

        var includingFinalPartial: [Data] { lines + (finalPartial.map { [$0] } ?? []) }
    }

    /// Reads JSONL-looking segments from `offset` to end. Seeking before the
    /// read matters: large active logs are appended often, and an incremental
    /// refresh should only pay for their new bytes rather than mapping or
    /// copying the whole file again.
    static func lines(_ file: URL, from offset: Int = 0) -> LogChunk {
        guard offset >= 0, let handle = try? FileHandle(forReadingFrom: file) else {
            return LogChunk(lines: [], finalPartial: nil, consumedLength: 0, fileLength: 0)
        }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return LogChunk(lines: [], finalPartial: nil, consumedLength: 0, fileLength: 0) }
        let fileLength = Int(end)
        guard offset <= fileLength else {
            return LogChunk(lines: [], finalPartial: nil, consumedLength: 0, fileLength: fileLength)
        }
        handle.seek(toFileOffset: UInt64(offset))
        guard let data = try? handle.readToEnd() else {
            return LogChunk(lines: [], finalPartial: nil, consumedLength: 0, fileLength: fileLength)
        }
        let segments = data.split(separator: 10, omittingEmptySubsequences: false)
        var lines: [Data] = []
        var consumed = offset
        for segment in segments.dropLast() {
            lines.append(Data(segment))
            consumed += segment.count + 1
        }
        let finalPartial = segments.last.flatMap { $0.isEmpty ? nil : Data($0) }
        return LogChunk(lines: lines, finalPartial: finalPartial, consumedLength: consumed, fileLength: fileLength)
    }

    static func object(_ line: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    /// A prompt worth showing: not a tool echo, an injected instruction file or empty.
    static func userText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("# AGENTS.md instructions") || trimmed.hasPrefix("<environment_context") || trimmed.hasPrefix("Caveat:") { return nil }
        return AgentActivityReader.cleanPrompt(trimmed).map { String($0.prefix(400)) }
    }

    /// "# Task: Fix checkout" → "Fix checkout".
    static func title(_ raw: String) -> String {
        var text = raw.split(separator: "\n").first.map(String.init) ?? raw
        while text.hasPrefix("#") { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix("task:") { text = String(text.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
        return String(text.prefix(90))
    }

    static func claudeLap(_ file: URL, since: Date) -> Lap? {
        var state = ClaudeParserState(file: file)
        for line in lines(file).includingFinalPartial { state.consume(line) }
        return state.parsed.lap(since: since)
    }

    static func codexLap(_ file: URL, since: Date) -> Lap? {
        var state = CodexParserState(file: file)
        for line in lines(file).includingFinalPartial { state.consume(line) }
        return state.parsed.lap(since: since)
    }

}
