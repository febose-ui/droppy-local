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
