import Foundation
import os

/// Reads Claude Code and Codex session logs into laps, read-only. Every
/// session becomes a lap with nothing to start: the logs are already there.
actor SessionLapReader {
    static let shared = SessionLapReader()

    private let home: URL
    private var cache: [String: CacheEntry] = [:]

    struct CacheStatistics: Equatable, Sendable {
        let fileCount: Int
        let eventCount: Int
    }

    /// The product's rolling lap views look back seven days. Keep one day of
    /// slack so a seven-day scan does not thrash boundary files, but do not
    /// retain parser state for the lifetime of a long-running app. All-time
    /// report scans deliberately skip this pruning because those entries are
    /// in active use there; the next rolling scan releases them again.
    private static let cacheRetention: TimeInterval = 8 * 86_400

    init(home: URL = AppRuntime.home) { self.home = home }

    func cacheStatisticsForTesting() -> CacheStatistics {
        CacheStatistics(fileCount: cache.count, eventCount: cache.values.reduce(0) { $0 + $1.state.eventCount })
    }

    private struct CacheEntry: Sendable {
        let modified: Date
        let length: Int
        var state: ParserState
    }

    private struct ParseJob: Sendable {
        let index: Int
        let file: URL
        let kind: LogKind
        let key: String
        let modified: Date
        let fileSize: Int
        let cached: CacheEntry?
    }

    /// Sessions active at or after `since`, cut to that window, outside hidden folders.
    /// Parsing is the expensive part and each log is independent, so uncached
    /// files parse concurrently but are reassembled in the same deterministic
    /// Claude-then-Codex order the serial reader produced.
    func laps(since: Date, now: Date = Date(), hidden: [String] = [], recordsSteps: Bool = true) async -> [Lap] {
        guard !AppRuntime.isIsolated || home != AppRuntime.home else { return [] }
        if since >= now.addingTimeInterval(-Self.cacheRetention) {
            cache = cache.filter { now.timeIntervalSince($0.value.modified) <= Self.cacheRetention }
        }
        let files = claudeFiles(since: since).map { ($0, LogKind.claude) }
            + codexFiles(since: since, now: now).map { ($0, LogKind.codex) }
        var lapsByIndex: [Int: Lap] = [:]
        var missing: [ParseJob] = []

        for (index, pair) in files.enumerated() {
            let (file, kind) = pair
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let modified = values.contentModificationDate, let fileSize = values.fileSize else { continue }
            let key = file.path
            if let hit = cache[key], hit.modified == modified, hit.length <= fileSize {
                if let lap = hit.state.parsed.lap(since: since, recordsSteps: recordsSteps) { lapsByIndex[index] = lap }
            } else {
                missing.append(ParseJob(index: index, file: file, kind: kind, key: key, modified: modified, fileSize: fileSize, cached: cache[key]))
            }
        }

        if !missing.isEmpty {
            let parsed = await withTaskGroup(of: (Int, String, Date, Int, ParserState).self) { group in
                for job in missing {
                    group.addTask {
                        var state: ParserState?
                        var chunk: LogChunk?
                        if let cached = job.cached, cached.length < job.fileSize {
                            let candidate = Self.lines(job.file, from: cached.length)
                            if candidate.fileLength >= cached.length {
                                switch (job.kind, cached.state) {
                                case (.claude, .claude(let cachedState)):
                                    var parser = cachedState
                                    for line in candidate.lines { parser.consume(line) }
                                    state = .claude(parser)
                                    chunk = candidate
                                case (.codex, .codex(let cachedState)):
                                    var parser = cachedState
                                    for line in candidate.lines { parser.consume(line) }
                                    state = .codex(parser)
                                    chunk = candidate
                                default:
                                    break
                                }
                            }
                        }
                        if state == nil {
                            let full = Self.lines(job.file)
                            switch job.kind {
                            case .claude:
                                var parser = ClaudeParserState(file: job.file)
                                for line in full.lines { parser.consume(line) }
                                state = .claude(parser)
                            case .codex:
                                var parser = CodexParserState(file: job.file)
                                for line in full.lines { parser.consume(line) }
                                state = .codex(parser)
                            }
                            chunk = full
                        }
                        guard let finalState = state, let finalChunk = chunk else {
                            return (job.index, job.key, job.modified, 0, ParserState.initial(for: job.kind, file: job.file))
                        }
                        return (job.index, job.key, job.modified, finalChunk.consumedLength, finalState)
                    }
                }
                var result: [(Int, String, Date, Int, ParserState)] = []
                for await item in group { result.append(item) }
                return result
            }
            for (index, key, modified, length, state) in parsed {
                cache[key] = CacheEntry(modified: modified, length: length, state: state)
                if let lap = state.parsed.lap(since: since, recordsSteps: recordsSteps) { lapsByIndex[index] = lap }
            }
        }

        return files.indices.compactMap { lapsByIndex[$0] }
            .filter { lap in !LapPrivacy.isHidden(lap.repoPath, hidden: hidden) }
    }

    private func recent(_ folder: URL, since: Date) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { url in
            url.pathExtension == "jsonl"
                && ((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) >= since
        }
    }

    private func claudeFiles(since: Date) -> [URL] {
        ClaudeRoots.all(home: home).flatMap { root -> [URL] in
            let folders = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("projects"), includingPropertiesForKeys: nil)) ?? []
            return folders.flatMap { recent($0, since: since) }
        }
    }

    private func codexFiles(since: Date, now: Date) -> [URL] {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: since.addingTimeInterval(-86_400))
        var files: [URL] = []
        while day <= now {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let folder = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
            files += recent(folder, since: since)
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? now.addingTimeInterval(1)
        }
        return files
    }

}
