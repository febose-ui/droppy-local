import Foundation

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

    private let claudeRoots: @Sendable () -> [URL]
    private let codexRoot: URL
    private let hiddenFolders: @Sendable () -> [String]
    private let lapsLoader: @Sendable (Date, Date, [String]) async -> LapSources

    private var fileCache: [URL: CachedFile] = [:]
    private(set) var parseCountForTesting = 0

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
        now: Date = Date()
    ) async -> UsageReport {
        let hidden = hiddenFolders()
        let cutoff = window.cutoff(relativeTo: now)
        let since = window.lapSince(relativeTo: now)

        async let loadedLaps = lapsLoader(since, now, hidden)
        let events = loadTokenEvents(cutoff: cutoff, now: now, hidden: hidden)
        let lapSources = await loadedLaps

        let mergedLaps = LapBoard.merge(
            hook: lapSources.hook.filter { !$0.repoPath.isEmpty && !LapPrivacy.isHidden($0.repoPath, hidden: hidden) },
            log: lapSources.log,
            hosted: lapSources.hosted
        ).filter { $0.endedAt >= since }

        let summary = AgentStatsSummary.from(hook: lapSources.hook.filter {
            !LapPrivacy.isHidden($0.repoPath, hidden: hidden) && $0.endedAt >= since
        }, log: lapSources.log.filter { $0.endedAt >= since }, hosted: lapSources.hosted.filter { $0.endedAt >= since })

        return Self.aggregate(
            window: window,
            now: now,
            events: events,
            laps: mergedLaps,
            summary: summary,
            workspace: workspace,
            hiddenFolderCount: hidden.count
        )
    }

    // MARK: - Log discovery & caching

    private func loadTokenEvents(cutoff: Date?, now: Date, hidden: [String]) -> [TokenEvent] {
        var collected: [TokenEvent] = []
        // Skip unchanged old logs during live use, while never skipping synthetic
        // fixture files when tests supply a non-wall-clock `now`.
        let modCutoff = abs(now.timeIntervalSinceNow) < 3600 ? cutoff?.addingTimeInterval(-300) : nil

        for root in claudeRoots() {
            let projectsDir = root.appendingPathComponent("projects", isDirectory: true)
            for file in Self.jsonlFiles(under: projectsDir) {
                guard let events = cachedEvents(for: file, modCutoff: modCutoff, parser: { Self.parseClaudeJSONL(at: file) }) else {
                    continue
                }
                appendFiltered(events, cutoff: cutoff, hidden: hidden, into: &collected)
            }
        }

        for file in Self.jsonlFiles(under: codexRoot) {
            guard let events = cachedEvents(for: file, modCutoff: modCutoff, parser: { Self.parseCodexJSONL(at: file) }) else {
                continue
            }
            appendFiltered(events, cutoff: cutoff, hidden: hidden, into: &collected)
        }

        return collected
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

    private func cachedEvents(
        for url: URL,
        modCutoff: Date?,
        parser: () -> [TokenEvent]
    ) -> [TokenEvent]? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modDate = values?.contentModificationDate
        if let modCutoff, let modDate, modDate < modCutoff {
            return nil
        }
        let fileSize = values?.fileSize.map(Int64.init)
        if let cached = fileCache[url], cached.modificationDate == modDate, cached.fileSize == fileSize {
            return cached.events
        }
        parseCountForTesting += 1
        let parsed = parser()
        fileCache[url] = CachedFile(modificationDate: modDate, fileSize: fileSize, events: parsed)
        return parsed
    }

    private static func jsonlFiles(under directory: URL) -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path),
              let enumerator = fm.enumerator(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles, .skipsPackageDescendants]
              )
        else { return [] }

        var urls: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            if item.pathExtension == "jsonl" {
                urls.append(item)
            }
        }
        return urls
    }
}
