import Foundation

/// The four numbers the AI Stats droplet prints, from laps already stored on
/// this Mac. No network: the hook database, Claude/Codex logs and T3's local
/// projection store already produce `Lap` values, and duplicates are merged out.
struct AgentStatsSummary: Equatable, Sendable {
    let agentMinutes: Double
    /// Nil means the app never measured hands-on time for these laps.
    let handsOnMinutes: Double?
    let stepIns: Int
    let commits: Int
    let sessions: Int

    static let empty = AgentStatsSummary(agentMinutes: 0, handsOnMinutes: 0, stepIns: 0, commits: 0, sessions: 0)

    /// Builds a summary from any lap rows. Pure, so it is testable without a
    /// database; hidden folders have already been filtered by the readers.
    static func from(_ laps: [AgentStatsLap]) -> AgentStatsSummary {
        guard !laps.isEmpty else { return .empty }
        let measured = laps.compactMap(\.handsOnSeconds)
        return AgentStatsSummary(
            agentMinutes: laps.reduce(0) { $0 + $1.agentSeconds } / 60,
            handsOnMinutes: measured.isEmpty ? nil : measured.reduce(0, +) / 60,
            stepIns: laps.reduce(0) { $0 + $1.stepIns },
            commits: laps.reduce(0) { $0 + $1.commits },
            sessions: laps.count
        )
    }

    /// Hooked sessions, the same work read from Claude/Codex logs, and hosted
    /// sessions read from T3's store. The hook's lap wins when both exist: it
    /// is the one that measured hands-on approval time. T3 fills providers or
    /// transcripts the first two sources do not already have.
    static func from(hook: [Lap], log: [Lap], hosted: [Lap] = []) -> AgentStatsSummary {
        from(LapBoard.merge(hook: hook, log: log, hosted: hosted).map {
            AgentStatsLap(agentSeconds: $0.agentSeconds, handsOnSeconds: $0.handsOnSeconds,
                          stepIns: $0.stepIns, commits: $0.commits.count)
        })
    }

    /// Agent time divided by hands-on time; nil when hands-on is unmeasured or
    /// zero, so the UI never invents a leverage number.
    var leverage: Double? {
        guard let handsOnMinutes, handsOnMinutes.isFinite, agentMinutes.isFinite, handsOnMinutes > 0 else { return nil }
        let ratio = agentMinutes / handsOnMinutes
        return ratio.isFinite ? ratio : nil
    }

    var handsOnText: String {
        guard let handsOnMinutes, handsOnMinutes.isFinite else { return "\u{2014}" }
        let clamped = min(max(0, handsOnMinutes), Double(Int32.max - 1))
        return "\(Int(clamped.rounded())) min"
    }
}

/// The fields of `Lap` the summary needs, kept separate so the pure helper can
/// be tested without constructing the full stored type.
struct AgentStatsLap: Equatable, Sendable {
    let agentSeconds: Double
    let handsOnSeconds: Double?
    let stepIns: Int
    let commits: Int
}
