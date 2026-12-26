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
        let sessionLapReader = home == AppRuntime.home ? SessionLapReader.shared : SessionLapReader(home: home)
        let t3LapReader = home == AppRuntime.home ? T3LapReader.shared : T3LapReader(home: home)
        self.lapsLoader = { since, now, hidden in
            guard !skipLiveHome else {
                return LapSources(hook: [], log: [], hosted: [])
            }
            async let hook = AgentHub.shared.lapRecorder?.laps(since: since) ?? []
            async let log = sessionLapReader.laps(since: since, now: now, hidden: hidden, recordsSteps: false)
            async let hosted = t3LapReader.laps(since: since, now: now, hidden: hidden, recordsSteps: false)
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
        .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey,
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
                guard let values = try? item.resourceValues(forKeys: resourceKeySet),
                      values.isRegularFile == true,
                      values.isSymbolicLink != true
                else { continue }
                files.append(DiscoveredFile(
                    url: item,
                    kind: kind,
                    modificationDate: values.contentModificationDate,
                    fileSize: values.fileSize.map(Int64.init)
                ))
            }
        }
        return files
    }

}
