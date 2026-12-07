import Foundation
import os

/// Thread-safe cached ISO-8601 parser and formatter with a lock-free ASCII UTC fast path.
enum FastISO8601 {
    private struct Formatters: @unchecked Sendable {
        let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        let plain: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()
        let sqliteUTC: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return formatter
        }()
    }

    private static let lock = OSAllocatedUnfairLock(initialState: Formatters())

    static func parse(_ text: String, allowSpaceSeparator: Bool = false) -> Date? {
        if let inner = text.utf8.withContiguousStorageIfAvailable({ parseUTF8($0, allowSpaceSeparator: allowSpaceSeparator) }),
           let date = inner {
            return date
        }
        return lock.withLock { state in
            state.fractional.date(from: text) ?? state.plain.date(from: text)
        }
    }

    private static func parseUTF8(_ bytes: UnsafeBufferPointer<UInt8>, allowSpaceSeparator: Bool) -> Date? {
        // Fast path for `YYYY-MM-DD[T| ]HH:MM:SS[.f...][Z|[+-]HH:MM]`
        let count = bytes.count
        let minLength = allowSpaceSeparator ? 19 : 20
        let validSeparator = bytes.count > 10 && (bytes[10] == 0x54 || (allowSpaceSeparator && bytes[10] == 0x20))
        guard count >= minLength,
              validSeparator,
              bytes[4] == 0x2D, bytes[7] == 0x2D,
              bytes[13] == 0x3A, bytes[16] == 0x3A
        else {
            return nil
        }

        @inline(__always)
        func digit(_ index: Int) -> Int? {
            let b = bytes[index]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            return Int(b - 0x30)
        }

        guard let y0 = digit(0), let y1 = digit(1), let y2 = digit(2), let y3 = digit(3),
              let m0 = digit(5), let m1 = digit(6),
              let d0 = digit(8), let d1 = digit(9),
              let h0 = digit(11), let h1 = digit(12),
              let min0 = digit(14), let min1 = digit(15),
              let s0 = digit(17), let s1 = digit(18)
        else {
            return nil
        }

        let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
        let month = m0 * 10 + m1
        let day = d0 * 10 + d1
        let hour = h0 * 10 + h1
        let minute = min0 * 10 + min1
        let second = s0 * 10 + s1

        guard year >= 1600,
              (1...12).contains(month),
              hour <= 23, minute <= 59, second <= 59
        else {
            return nil
        }

        let maxDay: Int
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            maxDay = isLeap ? 29 : 28
        case 4, 6, 9, 11:
            maxDay = 30
        default:
            maxDay = 31
        }
        guard (1...maxDay).contains(day) else { return nil }

        var pos = 19
        var fraction = 0.0
        if pos < count, bytes[pos] == 0x2E {
            pos += 1
            let fracStart = pos
            var numerator = 0
            var scale = 1.0
            while pos < count, let d = digit(pos) {
                if pos - fracStart >= 9 { return nil }
                numerator = numerator * 10 + d
                scale *= 10.0
                pos += 1
            }
            guard pos > fracStart else { return nil }
            fraction = Double(numerator) / scale
        }

        let offsetSeconds: Int64
        if pos == count {
            guard allowSpaceSeparator else { return nil }
            offsetSeconds = 0
        } else if bytes[pos] == 0x5A, pos + 1 == count {
            offsetSeconds = 0
        } else if (bytes[pos] == 0x2B || bytes[pos] == 0x2D),
                  pos + 6 == count,
                  bytes[pos + 3] == 0x3A,
                  let oh0 = digit(pos + 1), let oh1 = digit(pos + 2),
                  let om0 = digit(pos + 4), let om1 = digit(pos + 5) {
            let offsetHour = oh0 * 10 + oh1
            let offsetMinute = om0 * 10 + om1
            guard offsetHour <= 23, offsetMinute <= 59 else { return nil }
            let sign: Int64 = bytes[pos] == 0x2D ? -1 : 1
            offsetSeconds = sign * Int64(offsetHour * 3600 + offsetMinute * 60)
        } else {
            return nil
        }

        // Howard Hinnant's proleptic Gregorian `days_from_civil` (days since 1970-01-01).
        let adjYear = year - (month <= 2 ? 1 : 0)
        let era = adjYear / 400
        let yoe = adjYear - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        let wholeSeconds = Int64(days) * 86_400 + Int64(hour * 3600 + minute * 60 + second) - offsetSeconds
        return Date(timeIntervalSince1970: Double(wholeSeconds) + fraction)
    }

    static func sqliteUTCString(from date: Date) -> String {
        lock.withLock { state in
            state.sqliteUTC.string(from: date)
        }
    }

    static func string(from date: Date, fractionalSeconds: Bool = true) -> String {
        lock.withLock { state in
            fractionalSeconds ? state.fractional.string(from: date) : state.plain.string(from: date)
        }
    }
}

/// One thing that happened in an agent session, read from its own log.
struct LogEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Something you typed. The first one starts the lap; later ones are step-ins.
        case prompt(String)
        /// A message typed into work already running. It is a step-in even when
        /// the initial prompt was automatic and therefore absent from the events.
        case steer(String)
        case ran(String, exitCode: Int?, output: String?)
        case edit([String])
        case read(String)
        /// A hosted run started here: a boundary for idle time, but not a user step-in.
        case runStart
        /// The agent was busy (a message, a search, any other tool).
        case agent
    }

    let kind: Kind
    let date: Date
}

/// Turns a session's events into a lap. Pure, so it can be tested and reused
/// for trimming and splitting.
enum LapBuilder {
    /// Gaps longer than this between agent events don't count as agent time.
    static let longestWorkingGap: TimeInterval = 300

    static func lap(id: String, kind: AgentKind, repo: String, title: String?, events: [LogEvent], source: Lap.Source, recordsSteps: Bool = true) -> Lap? {
        let events = events.sorted { $0.date < $1.date }
        guard let first = events.first, let last = events.last else { return nil }
        var agentSeconds: Double = 0
        var stepIns = 0
        var prompts = 0
        var files = Set<String>()
        var sinceCommit = Set<String>()
        var commits: [String] = []
        var steps: [Lap.Step] = []
        var edited: [String: Date] = [:]

        for (index, event) in events.enumerated() {
            if index > 0, !event.isWorkBoundary {
                agentSeconds += min(event.date.timeIntervalSince(events[index - 1].date), longestWorkingGap)
            }
            switch event.kind {
            case .prompt(let text), .steer(let text):
                let explicitSteer = event.isSteer
                prompts += 1
                if explicitSteer || prompts > 1 { stepIns += 1 }
                if recordsSteps {
                    let clean = SecretRedactor.redact(text)
                    if explicitSteer || prompts > 1 {
                        steps.append(.init(kind: .steered, text: "You: \(clean)", date: event.date))
                    } else {
                        steps.append(.init(kind: .prompt, text: "You asked: \(clean)", date: event.date))
                    }
                }
            case .ran(let command, let exitCode, let output):
                let failed = (exitCode ?? 0) != 0
                if !failed, Self.isCommit(command) {
                    commits.append(output.flatMap(Self.commitHash) ?? "")
                    if recordsSteps {
                        let count = sinceCommit.count
                        steps.append(.init(kind: .committed, text: count > 0 ? "Committed \u{00B7} \(count) file\(count == 1 ? "" : "s")" : "Committed", date: event.date))
                    }
                    sinceCommit.removeAll()
                } else if recordsSteps {
                    let shown = SecretRedactor.redact(Self.firstLine(command))
                    steps.append(.init(kind: failed ? .failed : .ran, text: failed ? "Failed: \(shown)" : "Ran \(shown)", date: event.date, exitCode: exitCode))
                }
            case .edit(let paths):
                if recordsSteps {
                    for path in paths { edited[path] = event.date }
                }
                files.formUnion(paths)
                sinceCommit.formUnion(paths)
                if recordsSteps {
                    let names = paths.map { ($0 as NSString).lastPathComponent }
                    steps.append(.init(kind: .edit, text: "Edited \(names.isEmpty ? "files" : names.prefix(3).joined(separator: ", "))", date: event.date))
                }
            case .read(let path):
                if recordsSteps {
                    steps.append(.init(kind: .read, text: "Read \((path as NSString).lastPathComponent)", date: event.date))
                }
            case .runStart, .agent:
                break
            }
        }

        return Lap(
            id: id, kind: kind, repoPath: repo,
            task: title.map(SecretRedactor.redact),
            startedAt: first.date, endedAt: last.date,
            agentSeconds: agentSeconds,
            // Logs don't say how long you spent reading or deciding: missing, not guessed.
            handsOnSeconds: nil,
            stepIns: stepIns, commits: commits, filesModified: files.count,
            steps: recordsSteps ? Array(steps.suffix(HookSession.maxSteps)) : [],
            source: source,
            editedPaths: recordsSteps ? edited : [:]
        )
    }

    private static let isCommitRegex = try! NSRegularExpression(pattern: #"(^|[;&|\s])git(\s+-C\s+\S+)?\s+commit\b"#)
    private static let commitHashRegex = try! NSRegularExpression(pattern: #"\[[^\]\s]+(?: \([^)]*\))? ([0-9a-f]{7,40})\]"#)

    static func isCommit(_ command: String) -> Bool {
        guard command.contains("git"), command.contains("commit") else { return false }
        let range = NSRange(location: 0, length: (command as NSString).length)
        return isCommitRegex.firstMatch(in: command, range: range) != nil
    }

    /// "[main 1a2b3c4] Fix checkout" → "1a2b3c4".
    static func commitHash(_ output: String) -> String? {
        guard output.contains("["), output.contains("]") else { return nil }
        let range = NSRange(location: 0, length: (output as NSString).length)
        guard let match = commitHashRegex.firstMatch(in: output, range: range),
              let hashRange = Range(match.range(at: 1), in: output) else { return nil }
        return String(output[hashRange])
    }

    static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > 160 ? String(line.prefix(160)) + "\u{2026}" : line
    }
}

private extension LogEvent {
    /// Prompts and hosted run starts end an idle gap; the work that follows
    /// them counts, but the wait before them does not.
    var isWorkBoundary: Bool {
        switch kind {
        case .prompt, .steer, .runStart: true
        default: false
        }
    }

    var isSteer: Bool {
        if case .steer = kind { return true }
        return false
    }

    var promptText: String? {
        switch kind {
        case .prompt(let text), .steer(let text): text
        default: nil
        }
    }
}

/// Reads Claude Code and Codex session logs into laps, read-only. Every
/// session becomes a lap with nothing to start: the logs are already there.
actor SessionLapReader {
    static let shared = SessionLapReader()

    private let home: URL
    private var cache: [String: CacheEntry] = [:]

    init(home: URL = AppRuntime.home) { self.home = home }

    private enum LogKind: Sendable {
        case claude, codex
    }

    private struct PendingCommand: Equatable, Sendable {
        let command: String
        let date: Date
    }

    /// Everything expensive to derive from one log file, before a particular
    /// statistics window is applied. Events carry the whole session so changing
    /// `since` only filters and rebuilds a lap; it never reparses the file.
    private struct ParsedLog: Sendable {
        let id: String
        let kind: AgentKind
        let repo: String?
        let title: String?
        let events: [LogEvent]
        let pendingCommands: [String: PendingCommand]

        func lap(since: Date, recordsSteps: Bool = true) -> Lap? {
            // Commands still running (or cut off) count without a result.
            var allEvents = events
            for call in pendingCommands.values {
                allEvents.append(LogEvent(kind: .ran(call.command, exitCode: nil, output: nil), date: call.date))
            }
            let window = allEvents.filter { $0.date >= since }
            guard let repo, window.contains(where: { event in
                if case .agent = event.kind { return false } else { return true }
            }) else { return nil }
            return LapBuilder.lap(id: id, kind: kind, repo: repo, title: title, events: window, source: .log, recordsSteps: recordsSteps)
        }
    }

    private struct ClaudeParserState: Sendable {
        var events: [LogEvent] = []
        var title: String?
        var cwd: String?
        var sessionID: String
        var pending: [String: PendingCommand] = [:]

        init(file: URL) { sessionID = file.deletingPathExtension().lastPathComponent }

        mutating func consume(_ line: Data) {
            guard line.count < 2_000_000, let object = SessionLapReader.object(line) else { return }
            let type = object["type"] as? String
            if type == "custom-title", title == nil, let text = object["customTitle"] as? String { title = SessionLapReader.title(text) }
            guard type == "user" || type == "assistant", let date = SessionLapReader.date(object["timestamp"]) else { return }
            if cwd == nil { cwd = object["cwd"] as? String }
            if let id = object["sessionId"] as? String { sessionID = id }
            let sidechain = object["isSidechain"] as? Bool ?? false
            let content = (object["message"] as? [String: Any])?["content"]
            if type == "user" {
                if let text = content as? String {
                    if !sidechain, let prompt = SessionLapReader.userText(text) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
                } else if let blocks = content as? [[String: Any]] {
                    for block in blocks {
                        switch block["type"] as? String {
                        case "text":
                            if !sidechain, let prompt = (block["text"] as? String).flatMap(SessionLapReader.userText) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
                        case "tool_result":
                            guard let id = block["tool_use_id"] as? String, let call = pending.removeValue(forKey: id) else { continue }
                            let failed = block["is_error"] as? Bool ?? false
                            let output = (block["content"] as? String) ?? ((block["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n"))
                            events.append(LogEvent(kind: .ran(call.command, exitCode: failed ? 1 : 0, output: output.map { String($0.prefix(2000)) }), date: date))
                        default: break
                        }
                    }
                }
            } else if let blocks = content as? [[String: Any]] {
                for block in blocks {
                    guard block["type"] as? String == "tool_use" else {
                        if block["type"] as? String == "text" { events.append(LogEvent(kind: .agent, date: date)) }
                        continue
                    }
                    let name = block["name"] as? String ?? ""
                    let input = block["input"] as? [String: Any] ?? [:]
                    switch name {
                    case "Bash":
                        if let id = block["id"] as? String, let command = input["command"] as? String { pending[id] = PendingCommand(command: command, date: date) }
                        events.append(LogEvent(kind: .agent, date: date))
                    case "Edit", "Write", "MultiEdit", "NotebookEdit":
                        let path = (input["file_path"] as? String) ?? (input["notebook_path"] as? String)
                        events.append(LogEvent(kind: .edit(path.map { [$0] } ?? []), date: date))
                    case "Read":
                        if let path = input["file_path"] as? String { events.append(LogEvent(kind: .read(path), date: date)) }
                    default:
                        events.append(LogEvent(kind: .agent, date: date))
                    }
                }
            }
        }

        var parsed: ParsedLog {
            let firstPrompt = events.compactMap(\.promptText).first
            return ParsedLog(id: "claude-\(sessionID.lowercased())", kind: .claude, repo: cwd,
                             title: title ?? firstPrompt.map(SessionLapReader.title), events: events, pendingCommands: pending)
        }
    }

    private struct CodexParserState: Sendable {
        var events: [LogEvent] = []
        var cwd: String?
        var sessionID: String?
        let fallbackID: String

        init(file: URL) { fallbackID = file.deletingPathExtension().lastPathComponent }

        mutating func consume(_ line: Data) {
            let marker = Data("item_completed".utf8)
            let meta = Data("session_meta".utf8)
            guard line.count < 2_000_000, line.range(of: marker) != nil || line.range(of: meta) != nil,
                  let object = SessionLapReader.object(line) else { return }
            let payload = object["payload"] as? [String: Any] ?? [:]
            if object["type"] as? String == "session_meta" {
                sessionID = payload["id"] as? String ?? payload["session_id"] as? String
                cwd = payload["cwd"] as? String
                return
            }
            guard payload["type"] as? String == "item_completed", let item = payload["item"] as? [String: Any],
                  let date = SessionLapReader.date(object["timestamp"]) else { return }
            switch item["type"] as? String {
            case "UserMessage":
                let text = (item["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
                if let prompt = SessionLapReader.userText(text) { events.append(LogEvent(kind: .prompt(prompt), date: date)) }
            case "CommandExecution":
                let parts = item["command"] as? [String] ?? []
                let command = parts.count >= 3 && parts[1] == "-lc" ? parts[2] : parts.joined(separator: " ")
                let exit = (item["exit_code"] as? Int) ?? (item["exit_code"] as? NSNumber)?.intValue
                events.append(LogEvent(kind: .ran(command, exitCode: exit, output: (item["aggregated_output"] as? String).map { String($0.prefix(2000)) }), date: date))
            case "FileChange":
                let paths = (item["changes"] as? [String: Any]).map { Array($0.keys).sorted() } ?? []
                events.append(LogEvent(kind: .edit(paths), date: date))
            case "AgentMessage", "McpToolCall", "Extension":
                events.append(LogEvent(kind: .agent, date: date))
            default:
                break
            }
        }

        var parsed: ParsedLog {
            let firstPrompt = events.compactMap(\.promptText).first
            return ParsedLog(id: "codex-\((sessionID ?? fallbackID).lowercased())", kind: .codex,
                             repo: cwd?.replacingOccurrences(of: "file://", with: ""),
                             title: firstPrompt.map(SessionLapReader.title), events: events, pendingCommands: [:])
        }
    }

    private enum ParserState: Sendable {
        case claude(ClaudeParserState)
        case codex(CodexParserState)

        static func initial(for kind: LogKind, file: URL) -> ParserState {
            switch kind {
            case .claude: .claude(ClaudeParserState(file: file))
            case .codex: .codex(CodexParserState(file: file))
            }
        }

        var parsed: ParsedLog {
            switch self {
            case .claude(let state): state.parsed
            case .codex(let state): state.parsed
            }
        }
    }

    private struct CacheEntry: Sendable {
        let modified: Date
        let length: Int
        var state: ParserState
    }

    private struct ParseJob: Sendable {
        let index: Int
        let file: URL
        let kind: LogKind
        let key: String
        let modified: Date
        let fileSize: Int
        let cached: CacheEntry?
    }

    /// Sessions active at or after `since`, cut to that window, outside hidden folders.
    /// Parsing is the expensive part and each log is independent, so uncached
    /// files parse concurrently but are reassembled in the same deterministic
    /// Claude-then-Codex order the serial reader produced.
    func laps(since: Date, now: Date = Date(), hidden: [String] = [], recordsSteps: Bool = true) async -> [Lap] {
        guard !AppRuntime.isIsolated || home != AppRuntime.home else { return [] }
        let files = claudeFiles(since: since).map { ($0, LogKind.claude) }
            + codexFiles(since: since, now: now).map { ($0, LogKind.codex) }
        var lapsByIndex: [Int: Lap] = [:]
        var missing: [ParseJob] = []

        for (index, pair) in files.enumerated() {
            let (file, kind) = pair
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let modified = values.contentModificationDate, let fileSize = values.fileSize else { continue }
            let key = file.path
            if let hit = cache[key], hit.modified == modified, hit.length <= fileSize {
                if let lap = hit.state.parsed.lap(since: since, recordsSteps: recordsSteps) { lapsByIndex[index] = lap }
            } else {
                missing.append(ParseJob(index: index, file: file, kind: kind, key: key, modified: modified, fileSize: fileSize, cached: cache[key]))
            }
        }

        if !missing.isEmpty {
            let parsed = await withTaskGroup(of: (Int, String, Date, Int, ParserState).self) { group in
                for job in missing {
                    group.addTask {
                        var state: ParserState?
                        var chunk: LogChunk?
                        if let cached = job.cached, cached.length < job.fileSize {
                            let candidate = Self.lines(job.file, from: cached.length)
                            if candidate.fileLength >= cached.length {
                                switch (job.kind, cached.state) {
                                case (.claude, .claude(let cachedState)):
                                    var parser = cachedState
                                    for line in candidate.lines { parser.consume(line) }
                                    state = .claude(parser)
                                    chunk = candidate
                                case (.codex, .codex(let cachedState)):
                                    var parser = cachedState
                                    for line in candidate.lines { parser.consume(line) }
                                    state = .codex(parser)
                                    chunk = candidate
                                default:
                                    break
                                }
                            }
                        }
                        if state == nil {
                            let full = Self.lines(job.file)
                            switch job.kind {
                            case .claude:
                                var parser = ClaudeParserState(file: job.file)
                                for line in full.lines { parser.consume(line) }
                                state = .claude(parser)
                            case .codex:
                                var parser = CodexParserState(file: job.file)
                                for line in full.lines { parser.consume(line) }
                                state = .codex(parser)
                            }
                            chunk = full
                        }
                        guard let finalState = state, let finalChunk = chunk else {
                            return (job.index, job.key, job.modified, 0, ParserState.initial(for: job.kind, file: job.file))
                        }
                        return (job.index, job.key, job.modified, finalChunk.consumedLength, finalState)
                    }
                }
                var result: [(Int, String, Date, Int, ParserState)] = []
                for await item in group { result.append(item) }
                return result
            }
            for (index, key, modified, length, state) in parsed {
                cache[key] = CacheEntry(modified: modified, length: length, state: state)
                if let lap = state.parsed.lap(since: since, recordsSteps: recordsSteps) { lapsByIndex[index] = lap }
            }
        }

        return files.indices.compactMap { lapsByIndex[$0] }
            .filter { lap in !LapPrivacy.isHidden(lap.repoPath, hidden: hidden) }
    }

    private func recent(_ folder: URL, since: Date) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { url in
            url.pathExtension == "jsonl"
                && ((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) >= since
        }
    }

    private func claudeFiles(since: Date) -> [URL] {
        ClaudeRoots.all(home: home).flatMap { root -> [URL] in
            let folders = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("projects"), includingPropertiesForKeys: nil)) ?? []
            return folders.flatMap { recent($0, since: since) }
        }
    }

    private func codexFiles(since: Date, now: Date) -> [URL] {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: since.addingTimeInterval(-86_400))
        var files: [URL] = []
        while day <= now {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let folder = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
            files += recent(folder, since: since)
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? now.addingTimeInterval(1)
        }
        return files
    }

    // MARK: Parsing

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return FastISO8601.parse(text)
    }

    private struct LogChunk {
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
    private static func lines(_ file: URL, from offset: Int = 0) -> LogChunk {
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

    private static func object(_ line: Data) -> [String: Any]? {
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

/// Folders whose work is never tracked: no laps, no rows, no overlaps.
enum LapPrivacy {
    static let key = "privacy.hiddenFolders.v1"

    static func hiddenFolders(in defaults: UserDefaults = .droppy) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    static func setHiddenFolders(_ folders: [String], in defaults: UserDefaults = .droppy) {
        defaults.set(Array(Set(folders)).sorted(), forKey: key)
    }

    static func isHidden(_ path: String, hidden: [String]) -> Bool {
        let standard = (path as NSString).standardizingPath
        return hidden.contains { folder in
            let base = (folder as NSString).standardizingPath
            return standard == base || standard.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }
    }
}

/// Claude Code's config folders: `~/.claude`, plus the separate ones T3 Code
/// gives the sessions it runs (`~/.claude-t3/<profile>`).
enum ClaudeRoots {
    static func all(home: URL) -> [URL] {
        var roots = [home.appendingPathComponent(".claude")]
        let t3 = home.appendingPathComponent(".claude-t3")
        let profiles = (try? FileManager.default.contentsOfDirectory(at: t3, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        roots += profiles.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("projects").path) }
            .sorted { $0.path < $1.path }
        return roots
    }
}
