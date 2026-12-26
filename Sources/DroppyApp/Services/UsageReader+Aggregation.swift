import Foundation

extension UsageReader {
    // MARK: - Aggregation

    private struct MutableBucket {
        let id: String
        let name: String
        var agents: Set<String> = []
        var tokens = TokenCounts()
        var sessionKeys: Set<String> = []
        var lapSessions = 0
        var agentSeconds: Double = 0
        var commits = 0
    }

    static func aggregate(
        window: UsageWindow,
        now: Date,
        events: [TokenEvent],
        laps: [Lap],
        summary: AgentStatsSummary,
        workspace: DroppyWorkspaceUsage,
        hiddenFolderCount: Int
    ) -> UsageReport {
        var totalTokens = TokenCounts()
        var agentMap: [String: MutableBucket] = [:]
        var modelMap: [String: MutableBucket] = [:]
        var projectMap: [String: MutableBucket] = [:]

        for event in events {
            totalTokens += event.tokens

            var a = agentMap[event.agent] ?? MutableBucket(id: event.agent, name: event.agent)
            a.tokens += event.tokens
            a.sessionKeys.insert(event.sessionKey)
            agentMap[event.agent] = a

            let modelKey = "\(event.agent)::\(event.model)"
            var m = modelMap[modelKey] ?? MutableBucket(id: modelKey, name: event.model)
            m.agents.insert(event.agent)
            m.tokens += event.tokens
            m.sessionKeys.insert(event.sessionKey)
            modelMap[modelKey] = m

            let normalizedProject = event.projectPath.map { ($0 as NSString).standardizingPath }
            let projectID = normalizedProject ?? "__other__"
            let projectName = normalizedProject.flatMap { path in
                let name = URL(fileURLWithPath: path).lastPathComponent
                return name.isEmpty ? nil : name
            } ?? "Other"
            var p = projectMap[projectID] ?? MutableBucket(id: projectID, name: projectName)
            p.agents.insert(event.agent)
            p.tokens += event.tokens
            p.sessionKeys.insert(event.sessionKey)
            projectMap[projectID] = p
        }

        for lap in laps {
            let lapSeconds = lap.agentSeconds.isFinite && lap.agentSeconds > 0 ? lap.agentSeconds : 0
            let agentName = lap.kind.rawValue
            var a = agentMap[agentName] ?? MutableBucket(id: agentName, name: agentName)
            a.lapSessions += 1
            a.agentSeconds += lapSeconds
            a.commits += lap.commits.count
            agentMap[agentName] = a

            let normalizedProject = (lap.repoPath as NSString).standardizingPath
            let projectID = normalizedProject.isEmpty ? "__other__" : normalizedProject
            let projectName = normalizedProject.isEmpty
                ? "Other"
                : URL(fileURLWithPath: normalizedProject).lastPathComponent
            var p = projectMap[projectID] ?? MutableBucket(id: projectID, name: projectName.isEmpty ? "Other" : projectName)
            p.agents.insert(agentName)
            p.lapSessions += 1
            p.agentSeconds += lapSeconds
            p.commits += lap.commits.count
            projectMap[projectID] = p
        }

        func finalize(_ map: [String: MutableBucket], includeAgentsInSubtitle: Bool) -> [UsageBucket] {
            map.values.map { bucket in
                let sessions = max(bucket.lapSessions, bucket.sessionKeys.count)
                let subtitle: String? = includeAgentsInSubtitle && !bucket.agents.isEmpty
                    ? bucket.agents.sorted().joined(separator: " · ")
                    : nil
                return UsageBucket(
                    id: bucket.id,
                    name: bucket.name,
                    subtitle: subtitle,
                    tokens: bucket.tokens,
                    sessions: sessions,
                    agentMinutes: bucket.agentSeconds / 60.0,
                    commits: bucket.commits
                )
            }
            .sorted { lhs, rhs in
                if lhs.tokens.total != rhs.tokens.total { return lhs.tokens.total > rhs.tokens.total }
                if lhs.agentMinutes != rhs.agentMinutes { return lhs.agentMinutes > rhs.agentMinutes }
                if lhs.sessions != rhs.sessions { return lhs.sessions > rhs.sessions }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }

        let byAgent = finalize(agentMap, includeAgentsInSubtitle: false)
        let byModel = finalize(modelMap, includeAgentsInSubtitle: true)
        let byProject = finalize(projectMap, includeAgentsInSubtitle: true)
        return UsageReport(
            window: window,
            generatedAt: now,
            summary: summary,
            tokens: totalTokens,
            byAgent: byAgent,
            byModel: byModel,
            byProject: byProject,
            workspace: workspace,
            hiddenFolderCount: hiddenFolderCount,
            presentation: .make(tokens: totalTokens, models: byModel, projects: byProject)
        )
    }

}
