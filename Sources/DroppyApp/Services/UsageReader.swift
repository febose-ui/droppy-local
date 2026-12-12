import Foundation

/// Reads local agent token transcripts, session laps, and workspace stats off
/// the main actor, caching parsed JSONL files by mtime and byte size.
actor UsageReader {
    static let shared = UsageReader()

    struct LapSources: Sendable {
        let hook: [Lap]
        let log: [Lap]
        let hosted: [Lap]
    }

    struct TokenEvent: Equatable, Sendable {
        let timestamp: Date
        let sessionKey: String
        let agent: String
        let model: String
        let projectPath: String?
        let tokens: TokenCounts
    }

    private struct CachedFile {
        let modificationDate: Date?
        let fileSize: Int64?
        let events: [TokenEvent]
    }

    private struct CachedReport {
        let generatedAt: Date
        let hidden: [String]
        let workspace: DroppyWorkspaceUsage
        let report: UsageReport
    }

    struct CacheStatistics: Equatable, Sendable {
        let fileCount: Int
        let eventCount: Int
    }

    private let claudeRoots: @Sendable () -> [URL]
    private let codexRoot: URL
    private let hiddenFolders: @Sendable () -> [String]
    private let lapsLoader: @Sendable (Date, Date, [String]) async -> LapSources

    private var fileCache: [URL: CachedFile] = [:]
    private var reportCache: [UsageWindow: CachedReport] = [:]
    /// Thirty days is the widest rolling token window. Keep one day of slack,
    /// then release parsed events instead of accumulating them indefinitely.
    private static let fileCacheRetention: TimeInterval = 31 * 86_400
    private(set) var parseCountForTesting = 0
    private(set) var reportBuildCountForTesting = 0

    func cacheStatisticsForTesting() -> CacheStatistics {
        CacheStatistics(fileCount: fileCache.count, eventCount: fileCache.values.reduce(0) { $0 + $1.events.count })
    }

    init(home: URL = AppRuntime.home) {
        let isRealHome = home == FileManager.default.homeDirectoryForCurrentUser
        let skipLiveHome = isRealHome && (AppRuntime.isIsolated || NSClassFromString("XCTestCase") != nil)
        self.claudeRoots = { skipLiveHome ? [] : ClaudeRoots.all(home: home) }
        self.codexRoot = skipLiveHome
            ? FileManager.default.temporaryDirectory.appendingPathComponent("DroppyEmptyCodex-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            : home.appendingPathComponent(".codex/sessions", isDirectory: true)
        self.hiddenFolders = { skipLiveHome ? [] : LapPrivacy.hiddenFolders() }
        self.lapsLoader = { since, now, hidden in
            guard !skipLiveHome else {
                return LapSources(hook: [], log: [], hosted: [])
            }
            async let hook = AgentHub.shared.lapRecorder?.laps(since: since) ?? []
            async let log = SessionLapReader(home: home).laps(since: since, now: now, hidden: hidden, recordsSteps: false)
            async let hosted = T3LapReader(home: home).laps(since: since, now: now, hidden: hidden, recordsSteps: false)
            return await LapSources(hook: hook, log: log, hosted: hosted)
        }
    }

    init(
        claudeRoots: @escaping @Sendable () -> [URL],
        codexRoot: URL,
        hiddenFolders: @escaping @Sendable () -> [String],
        lapsLoader: @escaping @Sendable (Date, Date, [String]) async -> LapSources
    ) {
        self.claudeRoots = claudeRoots
        self.codexRoot = codexRoot
        self.hiddenFolders = hiddenFolders
        self.lapsLoader = lapsLoader
    }

    func report(
        window: UsageWindow,
        workspace: DroppyWorkspaceUsage = .empty,
        now: Date = Date(),
        forceRefresh: Bool = false
    ) async -> UsageReport {
        let hidden = hiddenFolders()
        // Live wall-clock reports churn every second otherwise; synthetic
        // dates used by fixtures always recompute.
        if !forceRefresh,
           abs(now.timeIntervalSinceNow) < 3600,
           let cached = reportCache[window],
           cached.hidden == hidden,
           cached.workspace == workspace,
           now.timeIntervalSince(cached.generatedAt) >= 0,
           now.timeIntervalSince(cached.generatedAt) < 10 {
            return cached.report
        }
        reportBuildCountForTesting += 1
        let cutoff = window.cutoff(relativeTo: now)
        let since = window.lapSince(relativeTo: now)

        async let loadedLaps = lapsLoader(since, now, hidden)
        let events = await loadTokenEvents(cutoff: cutoff, now: now, hidden: hidden)
        let lapSources = await loadedLaps

        let mergedLaps = LapBoard.merge(
            hook: lapSources.hook.filter { !$0.repoPath.isEmpty && !LapPrivacy.isHidden($0.repoPath, hidden: hidden) },
            log: lapSources.log,
            hosted: lapSources.hosted
        ).filter { $0.endedAt >= since }

        let summary = AgentStatsSummary.from(hook: lapSources.hook.filter {
            !LapPrivacy.isHidden($0.repoPath, hidden: hidden) && $0.endedAt >= since
        }, log: lapSources.log.filter { $0.endedAt >= since }, hosted: lapSources.hosted.filter { $0.endedAt >= since })

        let built = Self.aggregate(
            window: window,
            now: now,
            events: events,
            laps: mergedLaps,
            summary: summary,
            workspace: workspace,
            hiddenFolderCount: hidden.count
        )
        if abs(now.timeIntervalSinceNow) < 3600 {
            reportCache[window] = CachedReport(generatedAt: now, hidden: hidden, workspace: workspace, report: built)
        }
        return built
    }

    // MARK: - Log discovery & caching

    private struct DiscoveredFile: Sendable {
        enum Kind: Sendable { case claude, codex }
        let url: URL
        let kind: Kind
        let modificationDate: Date?
        let fileSize: Int64?
    }

    private func loadTokenEvents(cutoff: Date?, now: Date, hidden: [String]) async -> [TokenEvent] {
        var collected: [TokenEvent] = []
        // Skip unchanged old logs during live use, while never skipping synthetic
        // fixture files when tests supply a non-wall-clock `now`.
        let modCutoff = abs(now.timeIntervalSinceNow) < 3600 ? cutoff?.addingTimeInterval(-300) : nil

        var discovered: [DiscoveredFile] = []
        for root in claudeRoots() {
            let projectsDir = root.appendingPathComponent("projects", isDirectory: true)
            discovered.append(contentsOf: Self.jsonlFiles(under: projectsDir, kind: .claude))
        }
        discovered.append(contentsOf: Self.jsonlFiles(under: codexRoot, kind: .codex))

        // An all-time report has no age cutoff, but it must still release
        // deleted logs. Discovery covers every root before date filtering.
        if !fileCache.isEmpty {
            let present = Set(discovered.map(\.url))
            fileCache = fileCache.filter { url, cached in
                present.contains(url) && (cutoff == nil ||
                    now.timeIntervalSince(cached.modificationDate ?? .distantPast) <= Self.fileCacheRetention)
            }
        }
        var toParse: [DiscoveredFile] = []
        for file in discovered {
            if let modCutoff, let modDate = file.modificationDate, modDate < modCutoff {
                continue
            }
            if let cached = fileCache[file.url],
               cached.modificationDate == file.modificationDate,
               cached.fileSize == file.fileSize {
                appendFiltered(cached.events, cutoff: cutoff, hidden: hidden, into: &collected)
            } else {
                toParse.append(file)
            }
        }

        if toParse.count == 1, let single = toParse.first {
            parseCountForTesting += 1
            let parsed = Self.parse(file: single)
            fileCache[single.url] = CachedFile(
                modificationDate: single.modificationDate,
                fileSize: single.fileSize,
                events: parsed
            )
            appendFiltered(parsed, cutoff: cutoff, hidden: hidden, into: &collected)
        } else if toParse.count > 1 {
            parseCountForTesting += toParse.count
            let maxConcurrency = min(toParse.count, 8)
            var nextIndex = 0
            let parsedResults = await withTaskGroup(of: (DiscoveredFile, [TokenEvent]).self) { group in
                while nextIndex < maxConcurrency {
                    let file = toParse[nextIndex]
                    nextIndex += 1
                    group.addTask { (file, Self.parse(file: file)) }
                }
                var results: [(DiscoveredFile, [TokenEvent])] = []
                results.reserveCapacity(toParse.count)
                for await result in group {
                    results.append(result)
                    if nextIndex < toParse.count {
                        let file = toParse[nextIndex]
                        nextIndex += 1
                        group.addTask { (file, Self.parse(file: file)) }
                    }
                }
                return results
            }
            for (file, parsed) in parsedResults {
                fileCache[file.url] = CachedFile(
                    modificationDate: file.modificationDate,
                    fileSize: file.fileSize,
                    events: parsed
                )
                appendFiltered(parsed, cutoff: cutoff, hidden: hidden, into: &collected)
            }
        }

        return collected
    }

    private static func parse(file: DiscoveredFile) -> [TokenEvent] {
        switch file.kind {
        case .claude: Self.parseClaudeJSONL(at: file.url)
        case .codex: Self.parseCodexJSONL(at: file.url)
        }
    }

    private func appendFiltered(
        _ events: [TokenEvent],
        cutoff: Date?,
        hidden: [String],
        into destination: inout [TokenEvent]
    ) {
        for event in events {
            if let cutoff, event.timestamp < cutoff { continue }
            if let projectPath = event.projectPath, LapPrivacy.isHidden(projectPath, hidden: hidden) {
                continue
            }
            destination.append(event)
        }
    }

    private static let resourceKeys: [URLResourceKey] = [
        .isRegularFileKey, .contentModificationDateKey, .fileSizeKey,
    ]
    private static let resourceKeySet: Set<URLResourceKey> = Set(resourceKeys)

    private static func jsonlFiles(under directory: URL, kind: DiscoveredFile.Kind) -> [DiscoveredFile] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path),
              let enumerator = fm.enumerator(
                  at: directory,
                  includingPropertiesForKeys: resourceKeys,
                  options: [.skipsHiddenFiles, .skipsPackageDescendants]
              )
        else { return [] }

        var files: [DiscoveredFile] = []
        while let item = enumerator.nextObject() as? URL {
            if item.pathExtension == "jsonl" {
                let values = try? item.resourceValues(forKeys: resourceKeySet)
                files.append(DiscoveredFile(
                    url: item,
                    kind: kind,
                    modificationDate: values?.contentModificationDate,
                    fileSize: values?.fileSize.map(Int64.init)
                ))
            }
        }
        return files
    }

    // MARK: - JSONL parsers

    private static let claudeNeedle = Data("\"usage\"".utf8)
    private static let codexTokenNeedle = Data("\"token_count\"".utf8)
    private static let codexSessionNeedle = Data("\"session_meta\"".utf8)
    private static let codexTurnNeedle = Data("\"turn_context\"".utf8)

    static func parseClaudeJSONL(at url: URL) -> [TokenEvent] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        let sessionKey = url.deletingPathExtension().lastPathComponent
        var latestCwd: String?

        struct DedupEntry {
            let timestamp: Date
            let model: String
            let projectPath: String?
            let tokens: TokenCounts
        }
        var byMessageID: [String: DedupEntry] = [:]
        var orderedKeys: [String] = []
        var lineIndex = 0

        for lineSlice in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            lineIndex += 1
            // Scan the zero-copy slice before allocating or parsing JSON so
            // large tool outputs and base64 payloads cost almost nothing.
            let hasUsage = lineSlice.range(of: claudeNeedle) != nil
            guard hasUsage || latestCwd == nil else { continue }
            guard let json = try? JSONSerialization.jsonObject(with: Data(lineSlice)) as? [String: Any] else { continue }
            if let cwd = json["cwd"] as? String, !cwd.isEmpty {
                latestCwd = cwd
            }
            guard hasUsage,
                  (json["type"] as? String) == "assistant",
                  let message = json["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let timestampStr = json["timestamp"] as? String,
                  let timestamp = FastISO8601.parse(timestampStr)
            else { continue }

            let model = (message["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !model.isEmpty, model != "<synthetic>" else { continue }

            let tokens = TokenCounts(
                input: max(0, Self.intValue(usage["input_tokens"])),
                cachedRead: max(0, Self.intValue(usage["cache_read_input_tokens"])),
                cacheWrite: max(0, Self.intValue(usage["cache_creation_input_tokens"])),
                output: max(0, Self.intValue(usage["output_tokens"]))
            )
            guard !tokens.isEmpty else { continue }

            let messageID = (message["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "\(url.path)#\(lineIndex)"
            if let existing = byMessageID[messageID] {
                if tokens.total >= existing.tokens.total {
                    byMessageID[messageID] = DedupEntry(
                        timestamp: timestamp,
                        model: model,
                        projectPath: latestCwd ?? existing.projectPath,
                        tokens: tokens
                    )
                }
            } else {
                orderedKeys.append(messageID)
                byMessageID[messageID] = DedupEntry(
                    timestamp: timestamp,
                    model: model,
                    projectPath: latestCwd,
                    tokens: tokens
                )
            }
        }

        return orderedKeys.compactMap { key in
            guard let entry = byMessageID[key] else { return nil }
            return TokenEvent(
                timestamp: entry.timestamp,
                sessionKey: sessionKey,
                agent: AgentSession.Tool.claude.rawValue,
                model: entry.model,
                projectPath: entry.projectPath,
                tokens: entry.tokens
            )
        }
    }

    static func parseCodexJSONL(at url: URL) -> [TokenEvent] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        let sessionKey = url.deletingPathExtension().lastPathComponent
        var sessionCwd: String?
        var currentModel = "codex"
        var prevInput = 0
        var prevCachedRead = 0
        var prevCacheWrite = 0
        var prevOutput = 0
        var prevTotal = 0
        var events: [TokenEvent] = []

        for lineSlice in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let isToken = lineSlice.range(of: codexTokenNeedle) != nil
            let isMeta = lineSlice.range(of: codexSessionNeedle) != nil
            let isTurn = lineSlice.range(of: codexTurnNeedle) != nil
            guard isToken || isMeta || isTurn else { continue }
            guard let json = try? JSONSerialization.jsonObject(with: Data(lineSlice)) as? [String: Any],
                  let type = json["type"] as? String,
                  let payload = json["payload"] as? [String: Any]
            else { continue }

            switch type {
            case "session_meta":
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    sessionCwd = cwd
                }
            case "turn_context":
                if let model = payload["model"] as? String, !model.isEmpty {
                    currentModel = model
                }
            case "event_msg":
                guard (payload["type"] as? String) == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let totalUsage = info["total_token_usage"] as? [String: Any],
                      let timestampStr = json["timestamp"] as? String,
                      let timestamp = FastISO8601.parse(timestampStr)
                else { continue }

                let totInput = max(0, Self.intValue(totalUsage["input_tokens"]))
                let totCached = max(0, Self.intValue(totalUsage["cached_input_tokens"]))
                let totCacheWrite = max(0, Self.intValue(totalUsage["cache_write_input_tokens"]))
                let totOutput = max(0, Self.intValue(totalUsage["output_tokens"]))
                let totTotal = max(0, Self.intValue(totalUsage["total_tokens"]))

                if totTotal < prevTotal || totInput < prevInput || totOutput < prevOutput {
                    prevInput = 0
                    prevCachedRead = 0
                    prevCacheWrite = 0
                    prevOutput = 0
                    prevTotal = 0
                }

                let dInputRaw = max(0, totInput - prevInput)
                let dCached = max(0, totCached - prevCachedRead)
                let dCacheWrite = max(0, totCacheWrite - prevCacheWrite)
                let dOutput = max(0, totOutput - prevOutput)

                guard dInputRaw > 0 || dCached > 0 || dCacheWrite > 0 || dOutput > 0 || totTotal > prevTotal else {
                    continue
                }

                // In Codex/OpenAI schemas, `cached_input_tokens` is a subset of `input_tokens`
                // (`input_tokens + output_tokens == total_tokens`). Subtract cached from raw input
                // so uncached + cachedRead + output equals total instead of double-counting cache hits.
                let cachedDelta = min(dCached, dInputRaw)
                let uncachedDelta = max(0, dInputRaw - cachedDelta)
                let cacheWriteDelta = (totInput + totOutput == totTotal) ? 0 : dCacheWrite

                prevInput = totInput
                prevCachedRead = totCached
                prevCacheWrite = totCacheWrite
                prevOutput = totOutput
                prevTotal = totTotal

                let tokens = TokenCounts(
                    input: uncachedDelta,
                    cachedRead: cachedDelta,
                    cacheWrite: cacheWriteDelta,
                    output: dOutput
                )
                guard !tokens.isEmpty else { continue }

                events.append(TokenEvent(
                    timestamp: timestamp,
                    sessionKey: sessionKey,
                    agent: AgentSession.Tool.codex.rawValue,
                    model: currentModel,
                    projectPath: sessionCwd,
                    tokens: tokens
                ))
            default:
                break
            }
        }

        return events
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        return 0
    }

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
            let agentName = lap.kind.rawValue
            var a = agentMap[agentName] ?? MutableBucket(id: agentName, name: agentName)
            a.lapSessions += 1
            a.agentSeconds += lap.agentSeconds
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
            p.agentSeconds += lap.agentSeconds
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
