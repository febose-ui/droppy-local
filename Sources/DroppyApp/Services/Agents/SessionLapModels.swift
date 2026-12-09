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

extension LogEvent {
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

