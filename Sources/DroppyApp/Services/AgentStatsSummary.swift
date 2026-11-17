import Foundation

/// The four numbers the AI Stats droplet prints, from laps already stored on
/// this Mac. No new reader and no network: `LapRecorder` and `SessionLapReader`
/// already produce `Lap` values, and `LapExport.Totals` aggregates them.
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

    /// Agent time divided by hands-on time; nil when hands-on is unmeasured or
    /// zero, so the UI never invents a leverage number.
    var leverage: Double? {
        guard let handsOnMinutes, handsOnMinutes > 0 else { return nil }
        return agentMinutes / handsOnMinutes
    }

    var handsOnText: String {
        guard let handsOnMinutes else { return "\u{2014}" }
        return "\(Int(handsOnMinutes.rounded())) min"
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
