import Foundation

/// What the agents did while you were away: what ran, what shipped, what waits on you.
struct AwaySummary: Equatable, Sendable {
    /// Idle this long counts as being away.
    static let threshold: TimeInterval = 10 * 60

    struct Line: Equatable, Sendable {
        let agent: String
        let project: String
        let steps: Int
        let commits: Int
        let failures: Int
        /// What the work was, when known: "Codex shipped 1 commit in shop: Fix billing."
        var task: String? = nil
    }

    let since: Date
    let until: Date
    let lines: [Line]
    let waiting: Int
    /// Who is waiting on an approval, by display name.
    var waitingAgents: [String] = []

    var commits: Int { lines.map(\.commits).reduce(0, +) }

    var headline: String {
        var parts = ["\(lines.count) agent\(lines.count == 1 ? "" : "s") ran"]
        if commits > 0 { parts.append("\(commits) commit\(commits == 1 ? "" : "s")") }
        if waiting > 0 { parts.append("\(waiting) waiting for you") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// "Codex shipped 1 commit in shop. Claude Code needs your approval."
    var sentences: String {
        var out = lines.prefix(3).map { line -> String in
            if line.commits > 0 {
                let what = line.task.map { ": \($0.prefix(60))" } ?? ""
                return "\(line.agent) shipped \(line.commits) commit\(line.commits == 1 ? "" : "s") in \(line.project)\(what)."
            }
            if line.failures > 0 { return "\(line.agent) hit \(line.failures) failure\(line.failures == 1 ? "" : "s") in \(line.project)." }
            return "\(line.agent) worked in \(line.project) (\(line.steps) step\(line.steps == 1 ? "" : "s"))."
        }
        if lines.count > 3 { out.append("\(lines.count - 3) more ran.") }
        let names = Array(Set(waitingAgents)).sorted()
        if waiting == 1, let name = names.first {
            out.append("\(name) needs your approval.")
        } else if waiting > 0 {
            out.append(names.count == 1 ? "\(names[0]) has \(waiting) approvals waiting." : "\(waiting) approvals are waiting.")
        }
        return out.joined(separator: " ")
    }

    /// Lines for sessions read from logs: what each did between `since` and `now`.
    static func lines(fromLaps laps: [Lap], since: Date, now: Date) -> [Line] {
        laps.compactMap { lap -> Line? in
            let steps = lap.steps.filter { $0.date >= since && $0.date <= now && $0.kind != .prompt && $0.kind != .steered }
            guard !steps.isEmpty else { return nil }
            return Line(agent: lap.kind.displayName, project: lap.project, steps: steps.count,
                        commits: steps.filter { $0.kind == .committed }.count,
                        failures: steps.filter { $0.kind == .failed }.count, task: lap.task)
        }
    }

    /// Adds `extra` lines to a summary (or makes one), most shipped first.
    static func merged(_ summary: AwaySummary?, extra: [Line], pending: Int, since: Date, now: Date, waitingAgents: [String]) -> AwaySummary? {
        let lines = ((summary?.lines ?? []) + extra).sorted { ($0.commits, $0.steps, $0.project) > ($1.commits, $1.steps, $1.project) }
        guard !lines.isEmpty || pending > 0 else { return nil }
        return AwaySummary(since: since, until: now, lines: lines, waiting: pending, waitingAgents: waitingAgents)
    }

    /// Nil when nothing happened and nothing waits.
    static func make(sessions: [HookSession], pending: Int, since: Date, now: Date, waitingAgents: [String] = []) -> AwaySummary? {
        let lines = sessions.compactMap { session -> Line? in
            let steps = session.steps.filter { $0.date >= since && $0.date <= now }
            guard !steps.isEmpty else { return nil }
            return Line(agent: session.kind.shortName, project: session.project, steps: steps.count,
                        commits: steps.filter { $0.kind == .committed }.count,
                        failures: steps.filter { $0.kind == .failed }.count)
        }.sorted { ($0.commits, $0.steps, $0.project) > ($1.commits, $1.steps, $1.project) }
        guard !lines.isEmpty || pending > 0 else { return nil }
        return AwaySummary(since: since, until: now, lines: lines, waiting: pending, waitingAgents: waitingAgents)
    }
}

/// Laps as text to share: stats only, a summary, or the full replay, in
/// Markdown or JSON. Paths are reduced to project names, and every string
/// goes through `SecretRedactor` again on the way out.
enum LapExport {
    enum Level: String, CaseIterable, Identifiable, Sendable {
        case stats, summary, replay
        var id: String { rawValue }
        var title: String {
            switch self {
            case .stats: "Stats only"
            case .summary: "Summary"
            case .replay: "Replay"
            }
        }
    }

    enum Format: String, CaseIterable, Sendable { case markdown, json }

    struct Totals: Equatable {
        let laps: Int
        let agentMinutes: Int
        /// Nil when no lap measured it.
        let handsOnMinutes: Int?
        let stepIns: Int
        let commits: Int

        /// Agent minutes per hands-on minute; nil when there were no hands-on
        /// minutes to divide by (shown as missing, not guessed).
        var leverage: Double? {
            guard let handsOnMinutes, handsOnMinutes > 0 else { return nil }
            return Double(agentMinutes) / Double(handsOnMinutes)
        }

        var handsOnText: String { handsOnMinutes.map(String.init) ?? "\u{2014}" }

        var leverageText: String {
            leverage.map { $0 >= 10 ? "\(Int($0.rounded()))\u{00D7}" : String(format: "%.1f\u{00D7}", $0) } ?? "\u{2014}"
        }
    }

    static func totals(_ laps: [Lap]) -> Totals {
        Totals(laps: laps.count,
               agentMinutes: Int((laps.map(\.agentSeconds).reduce(0, +) / 60).rounded()),
               handsOnMinutes: laps.contains { $0.handsOnSeconds != nil }
                   ? Int((laps.compactMap(\.handsOnSeconds).reduce(0, +) / 60).rounded()) : nil,
               stepIns: laps.map(\.stepIns).reduce(0, +),
               commits: laps.map(\.commits.count).reduce(0, +))
    }

    static func render(_ laps: [Lap], level: Level, format: Format) -> String {
        switch format {
        case .markdown: markdown(laps, level: level)
        case .json: json(laps, level: level)
        }
    }

    private static func minutes(_ seconds: Double) -> Int { Int((seconds / 60).rounded()) }
    /// Everything shared is masked: secrets, home paths, user@host and host names.
    private static func clean(_ text: String) -> String { ShareMask.mask(text) }

    private static func shipped(_ lap: Lap) -> [String] {
        lap.steps.filter { $0.kind == .committed }.map { clean($0.text) }
    }

    private static func markdown(_ laps: [Lap], level: Level) -> String {
        let total = totals(laps)
        var out = ["# Agent laps", "",
                   "\(total.laps) laps \u{00B7} \(total.agentMinutes) agent min \u{00B7} \(total.handsOnText) hands-on min \u{00B7} \(total.leverageText) leverage \u{00B7} \(total.stepIns) step-ins \u{00B7} \(total.commits) commits", ""]
        let time = DateFormatter()
        time.dateFormat = "yyyy-MM-dd HH:mm"
        for (index, lap) in laps.enumerated() {
            out.append("## Lap \(index + 1) \u{00B7} \(lap.kind.displayName) \u{00B7} \(clean(lap.project))")
            if level != .stats, let task = lap.task { out += ["", "> \(clean(task))"] }
            out += ["",
                    "- \(time.string(from: lap.startedAt)) to \(time.string(from: lap.endedAt))",
                    "- \(minutes(lap.agentSeconds)) agent min, \(lap.handsOnSeconds.map { String(minutes($0)) } ?? "\u{2014}") hands-on min",
                    "- \(lap.stepIns) step-ins, \(lap.commits.count) commits, \(lap.filesModified) files modified"]
            if level != .stats {
                let shipped = shipped(lap)
                if !shipped.isEmpty { out.append("- Shipped: " + shipped.joined(separator: ", ")) }
            }
            if level == .replay, !lap.steps.isEmpty {
                out.append("")
                for (number, step) in lap.steps.enumerated() {
                    out.append("\(number + 1). \(clean(step.text))")
                }
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    private static func json(_ laps: [Lap], level: Level) -> String {
        let objects: [[String: Any]] = laps.map { lap in
            var object: [String: Any] = [
                "agent": lap.kind.rawValue,
                "project": clean(lap.project),
                "started_at": FastISO8601.string(from: lap.startedAt, fractionalSeconds: false),
                "ended_at": FastISO8601.string(from: lap.endedAt, fractionalSeconds: false),
                "agent_minutes": minutes(lap.agentSeconds),
                "hands_on_minutes": lap.handsOnSeconds.map { minutes($0) as Any } ?? NSNull(),
                "step_ins": lap.stepIns,
                "commits": lap.commits.count,
                "files_modified": lap.filesModified,
            ]
            if level != .stats {
                if let task = lap.task { object["task"] = clean(task) }
                object["commit_hashes"] = lap.commits.filter { !$0.isEmpty }
                object["shipped"] = shipped(lap)
            }
            if level == .replay {
                object["steps"] = lap.steps.map { step -> [String: Any] in
                    var row: [String: Any] = ["kind": step.kind.rawValue, "text": clean(step.text),
                                                "at": FastISO8601.string(from: step.date, fractionalSeconds: false)]
                    if let code = step.exitCode { row["exit_code"] = code }
                    return row
                }
            }
            return object
        }
        let total = totals(laps)
        let root: [String: Any] = [
            "level": level.rawValue,
            "totals": ["laps": total.laps, "agent_minutes": total.agentMinutes, "hands_on_minutes": total.handsOnMinutes.map { $0 as Any } ?? NSNull(),
                       "leverage": total.leverage.map { ($0 * 10).rounded() / 10 } ?? NSNull(),
                       "step_ins": total.stepIns, "commits": total.commits] as [String: Any],
            "laps": objects,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// What sharing hides beyond secrets: your home folder, user@host logins,
/// host names and IP addresses. `/Users/arush/acme` → `~/acme`.
enum ShareMask {
    private static let rules: [(NSRegularExpression, String)] = [
        (#"/(?:Users|home)/[^/\s]+"#, "~"),
        (#"\b[A-Za-z0-9._-]+@[A-Za-z0-9.-]+\.(?:local|lan|internal|corp|home)\b"#, "\u{2022}\u{2022}\u{2022}@\u{2022}\u{2022}\u{2022}"),
        (#"\b[a-z][a-z0-9_-]{0,31}@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\b"#, "\u{2022}\u{2022}\u{2022}@\u{2022}\u{2022}\u{2022}"),
        (#"\b[A-Za-z0-9-]+\.(?:local|lan|internal|corp)\b"#, "\u{2022}\u{2022}\u{2022}"),
        (#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "\u{2022}\u{2022}\u{2022}"),
    ].compactMap { pattern, template in (try? NSRegularExpression(pattern: pattern)).map { ($0, template) } }

    static func mask(_ text: String) -> String {
        var result = SecretRedactor.redact(text)
        for (pattern, template) in rules {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: template)
        }
        return result
    }

    /// A piece of masked text, and whether masking put it there.
    struct Segment: Equatable, Sendable {
        let text: String
        let masked: Bool
    }

    private static let open: Character = "\u{E000}", close: Character = "\u{E001}"

    /// The same result as `mask`, split so a preview can show what was hidden.
    /// Never contains the original secret, path or host, only what replaced it.
    static func segments(_ text: String) -> [Segment] {
        var result = SecretRedactor.redact(text)
        for (pattern, template) in rules {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                      withTemplate: "\(open)\(template)\(close)")
        }
        var segments: [Segment] = []
        var current = "", currentMasked = false, inside = false
        for character in result {
            if character == open { inside = true; continue }
            if character == close { inside = false; continue }
            // Bullets come from the redactor (stored steps are redacted already) or a rule above.
            let masked = inside || character == "\u{2022}"
            if masked != currentMasked, !current.isEmpty {
                segments.append(Segment(text: current, masked: currentMasked))
                current = ""
            }
            currentMasked = masked
            current.append(character)
        }
        if !current.isEmpty { segments.append(Segment(text: current, masked: currentMasked)) }
        return segments
    }

    /// Up to `limit` lines from a lap that sharing changes, for the share preview.
    static func previewLines(_ lanes: [Lap], limit: Int = 3) -> [[Segment]] {
        var seen = Set<String>()
        var lines: [[Segment]] = []
        let texts = lanes.compactMap(\.task) + lanes.flatMap { $0.steps.map(\.text) }
        for text in texts where !text.isEmpty {
            let line = segments(text)
            guard line.contains(where: \.masked) else { continue }
            let key = line.map(\.text).joined()
            guard seen.insert(key).inserted else { continue }
            lines.append(line)
            if lines.count == limit { break }
        }
        return lines
    }
}
