import Foundation

/// AgentHub — the away summary: what agents did while the owner was gone. Split from the monolithic hub; everything here is
/// main-actor state mutation on the same object, nothing leaves the module.
extension AgentHub {
    // MARK: Away

    /// Called with the seconds since the last keyboard or mouse input. Ten
    /// quiet minutes start an absence; input again ends it and, if agents did
    /// anything meanwhile, publishes what happened.
    func noteIdle(_ idle: TimeInterval) {
        let date = now()
        if idle >= AwaySummary.threshold {
            if awayStart == nil { awayStart = date.addingTimeInterval(-idle) }
        } else if idle < 30, let start = awayStart {
            awayStart = nil
            let waiting = pending.map(\.request.agentType.displayName)
            let hooked = AwaySummary.make(sessions: Array(sessions.values), pending: pending.count, since: start, now: date, waitingAgents: waiting)
            if let hooked { publishAway(hooked) }
            guard let readLogs = awayLogReader else { return }
            // Sessions without the hook, from their logs: what ran and shipped.
            let known = Set(sessions.keys.map { $0.lowercased() })
            let pendingCount = pending.count
            Task { @MainActor [weak self] in
                let laps = await readLogs(start).filter { lap in
                    let bare = lap.id.split(separator: "-", maxSplits: 1).last.map(String.init) ?? lap.id
                    let native = lap.nativeSessionID.map { known.contains($0.lowercased()) } ?? false
                    return !known.contains(bare.lowercased()) && !native
                }
                let extra = AwaySummary.lines(fromLaps: laps, since: start, now: date)
                guard let self, !extra.isEmpty,
                      let summary = AwaySummary.merged(hooked, extra: extra, pending: pendingCount, since: start, now: date, waitingAgents: waiting)
                else { return }
                self.publishAway(summary)
            }
        }
    }



    private func publishAway(_ summary: AwaySummary) {
        awaySummary = summary
        LiveActivityCenter.shared.post("agents-away", symbol: "moon.zzz.fill", tint: "#9DB6FF",
                                       title: L10n.s("While you were gone"), detail: summary.headline, duration: 6)
    }
}
