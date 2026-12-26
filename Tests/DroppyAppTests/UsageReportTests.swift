import XCTest
import SwiftUI
@testable import DroppyApp

final class UsageReportTests: XCTestCase {
    private var tempRoot: URL!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyUsageTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    func testClaudeStreamingChunksDeduplicateByMessageID() async throws {
        let projectsDir = tempRoot.appendingPathComponent(".claude/projects/-Users-dev-shop", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)

        let sessionFile = projectsDir.appendingPathComponent("sess-1.jsonl")
        let lines = [
            #"{"type":"user","cwd":"/Users/dev/shop","timestamp":"2026-12-08T10:00:00Z"}"#,
            // Streaming partial chunk for msg_1
            #"{"type":"assistant","cwd":"/Users/dev/shop","timestamp":"2026-12-08T10:00:05Z","message":{"id":"msg_1","model":"claude-opus-5-5","usage":{"input_tokens":10,"cache_read_input_tokens":1000,"cache_creation_input_tokens":500,"output_tokens":4}}}"#,
            // Final chunk for the same msg_1 with full output_tokens — must replace chunk 1, not sum
            #"{"type":"assistant","cwd":"/Users/dev/shop","timestamp":"2026-12-08T10:00:08Z","message":{"id":"msg_1","model":"claude-opus-5-5","usage":{"input_tokens":10,"cache_read_input_tokens":1000,"cache_creation_input_tokens":500,"output_tokens":200}}}"#,
            // Synthetic error entry must be ignored
            #"{"type":"assistant","cwd":"/Users/dev/shop","timestamp":"2026-12-08T10:00:09Z","message":{"id":"msg_2","model":"<synthetic>","usage":{"input_tokens":99,"output_tokens":99}}}"#,
        ]
        try lines.joined(separator: "\n").write(to: sessionFile, atomically: true, encoding: .utf8)

        let now = ISO8601DateFormatter().date(from: "2026-12-08T12:00:00Z")!
        let reader = UsageReader(
            claudeRoots: { [self.tempRoot.appendingPathComponent(".claude")] },
            codexRoot: tempRoot.appendingPathComponent(".codex/sessions"),
            hiddenFolders: { [] },
            lapsLoader: { _, _, _ in UsageReader.LapSources(hook: [], log: [], hosted: []) }
        )

        let report = await reader.report(window: .today, now: now)
        XCTAssertEqual(report.tokens, TokenCounts(input: 10, cachedRead: 1000, cacheWrite: 500, output: 200))
        XCTAssertEqual(report.byAgent.first?.name, "Claude Code")
        XCTAssertEqual(report.byModel.first?.name, "claude-opus-5-5")
        XCTAssertEqual(report.byProject.first?.name, "shop")
    }

    func testCodexCumulativeTokensComputeUncachedMinusCachedDeltasAndIgnoreRepeats() async throws {
        let codexDir = tempRoot.appendingPathComponent(".codex/sessions/2026/12/08", isDirectory: true)
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)

        let file = codexDir.appendingPathComponent("rollout-1.jsonl")
        let lines = [
            #"{"timestamp":"2026-12-08T09:00:00Z","type":"session_meta","payload":{"cwd":"/Users/dev/api-server"}}"#,
            #"{"timestamp":"2026-12-08T09:00:01Z","type":"turn_context","payload":{"model":"gpt-6.2-sol"}}"#,
            // Turn 1: input_tokens (43917) includes cached_input_tokens (15744); uncached = 28173
            #"{"timestamp":"2026-12-08T09:00:10Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":43917,"cached_input_tokens":15744,"cache_write_input_tokens":0,"output_tokens":96,"total_tokens":44013}}}}"#,
            // Duplicate trailing emission with identical totals must be ignored
            #"{"timestamp":"2026-12-08T09:00:11Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":43917,"cached_input_tokens":15744,"cache_write_input_tokens":0,"output_tokens":96,"total_tokens":44013}}}}"#,
            // Turn 2: cumulative rises to input 50000 (cached 20000), output 300 => delta input 6083, delta cached 4256 => uncached delta 1827, output delta 204
            #"{"timestamp":"2026-12-08T09:01:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":50000,"cached_input_tokens":20000,"cache_write_input_tokens":0,"output_tokens":300,"total_tokens":50300}}}}"#,
        ]
        try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)

        let now = ISO8601DateFormatter().date(from: "2026-12-08T12:00:00Z")!
        let reader = UsageReader(
            claudeRoots: { [] },
            codexRoot: tempRoot.appendingPathComponent(".codex/sessions"),
            hiddenFolders: { [] },
            lapsLoader: { _, _, _ in UsageReader.LapSources(hook: [], log: [], hosted: []) }
        )

        let report = await reader.report(window: .today, now: now)
        XCTAssertEqual(report.tokens.input, 30_000)
        XCTAssertEqual(report.tokens.cachedRead, 20_000)
        XCTAssertEqual(report.tokens.cacheWrite, 0)
        XCTAssertEqual(report.tokens.output, 300)
        XCTAssertEqual(report.tokens.total, 50_300)
        XCTAssertEqual(report.byModel.first?.name, "gpt-6.2-sol")
        XCTAssertEqual(report.byProject.first?.name, "api-server")
    }

    func testHiddenFoldersAndWindowCutoffsExcludePrivateAndOldWork() async throws {
        let projectsDir = tempRoot.appendingPathComponent(".claude/projects/mixed", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)

        let now = ISO8601DateFormatter().date(from: "2026-12-08T15:00:00Z")!
        let sessionFile = projectsDir.appendingPathComponent("sess-mix.jsonl")
        let lines = [
            // Hidden folder entry today
            #"{"type":"assistant","cwd":"/Users/dev/secret-vault","timestamp":"2026-12-08T14:00:00Z","message":{"id":"m_hidden","model":"claude-opus-5-5","usage":{"input_tokens":5000,"output_tokens":500}}}"#,
            // Old visible entry (20 days ago)
            #"{"type":"assistant","cwd":"/Users/dev/droppy","timestamp":"2026-11-18T14:00:00Z","message":{"id":"m_old","model":"claude-opus-5-5","usage":{"input_tokens":200,"output_tokens":50}}}"#,
            // Recent visible entry today
            #"{"type":"assistant","cwd":"/Users/dev/droppy","timestamp":"2026-12-08T14:30:00Z","message":{"id":"m_today","model":"claude-opus-5-5","usage":{"input_tokens":100,"output_tokens":25}}}"#,
        ]
        try lines.joined(separator: "\n").write(to: sessionFile, atomically: true, encoding: .utf8)

        let hiddenHookLap = Lap(
            id: "hook-hidden",
            kind: .claude,
            repoPath: "/Users/dev/secret-vault",
            task: "Secret",
            startedAt: now.addingTimeInterval(-600),
            endedAt: now.addingTimeInterval(-300),
            agentSeconds: 300,
            handsOnSeconds: 30,
            stepIns: 1,
            commits: ["abc1234"],
            filesModified: 1,
            steps: []
        )
        let visibleHookLap = Lap(
            id: "hook-visible",
            kind: .claude,
            repoPath: "/Users/dev/droppy",
            task: "Build Usage UI",
            startedAt: now.addingTimeInterval(-1200),
            endedAt: now.addingTimeInterval(-60),
            agentSeconds: 600,
            handsOnSeconds: 120,
            stepIns: 2,
            commits: ["def5678"],
            filesModified: 3,
            steps: []
        )

        let reader = UsageReader(
            claudeRoots: { [self.tempRoot.appendingPathComponent(".claude")] },
            codexRoot: tempRoot.appendingPathComponent(".codex/sessions"),
            hiddenFolders: { ["/Users/dev/secret-vault"] },
            lapsLoader: { _, _, _ in
                UsageReader.LapSources(hook: [hiddenHookLap, visibleHookLap], log: [], hosted: [])
            }
        )

        let today = await reader.report(window: .today, now: now)
        XCTAssertEqual(today.tokens.total, 125)
        XCTAssertEqual(today.summary.sessions, 1)
        XCTAssertEqual(today.summary.commits, 1)
        XCTAssertEqual(today.hiddenFolderCount, 1)
        XCTAssertEqual(today.byProject.map(\.name), ["droppy"])

        // Switching window hits cache without re-parsing unchanged JSONL file
        let thirtyDays = await reader.report(window: .thirtyDays, now: now)
        XCTAssertEqual(thirtyDays.tokens.total, 375)
        let parses = await reader.parseCountForTesting
        XCTAssertEqual(parses, 1)

        // Export never exposes full user directory paths or hidden folder names
        let markdown = thirtyDays.markdownSummary
        XCTAssertFalse(markdown.contains("/Users/dev"))
        XCTAssertFalse(markdown.contains("secret-vault"))
        XCTAssertTrue(markdown.contains("droppy"))
    }

    /// Usage windows are cached per file so switching periods does not reparse
    /// megabytes of logs. Once a file is older than even the widest 30-day
    /// window, though, retaining its events for the rest of the app session is
    /// pure memory growth: a future write updates its modification date and
    /// correctly forces a reparse.
    func testUsageTokenCacheExpiresFilesOlderThanTheWidestWindow() async throws {
        let projectsDir = tempRoot.appendingPathComponent(".claude/projects/-Users-dev-shop", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        let file = projectsDir.appendingPathComponent("aging.jsonl")
        let later = Date()
        let now = later.addingTimeInterval(-32 * 86_400)
        let timestamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-3600))
        try [#"{"type":"assistant","cwd":"/Users/dev/shop","timestamp":"\#(timestamp)","message":{"id":"m1","model":"claude","usage":{"input_tokens":10,"output_tokens":2}}}"#]
            .joined(separator: "\n")
            .write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: file.path)

        let reader = UsageReader(
            claudeRoots: { [self.tempRoot.appendingPathComponent(".claude")] },
            codexRoot: tempRoot.appendingPathComponent(".codex/sessions"),
            hiddenFolders: { [] },
            lapsLoader: { _, _, _ in UsageReader.LapSources(hook: [], log: [], hosted: []) }
        )
        _ = await reader.report(window: .thirtyDays, now: now, forceRefresh: true)
        let recent = await reader.cacheStatisticsForTesting()

        // Simulate the app staying open while the log ages beyond the 30-day
        // reporting window. It is skipped on disk, so its parsed events are dead weight.
        _ = await reader.report(window: .thirtyDays, now: later, forceRefresh: true)
        let aged = await reader.cacheStatisticsForTesting()
        print("USAGE_TOKEN_CACHE recent_files=\(recent.fileCount) recent_events=\(recent.eventCount) aged_files=\(aged.fileCount) aged_events=\(aged.eventCount)")
        XCTAssertEqual(recent.fileCount, 1)
        XCTAssertEqual(aged.fileCount, 0)
        XCTAssertEqual(aged.eventCount, 0)
    }

    @MainActor
    func testCompactFormattingAndEmptyPaneRender() {
        XCTAssertEqual(UsageFormatting.compact(842), "842")
        XCTAssertEqual(UsageFormatting.compact(1_250), "1.3K")
        XCTAssertEqual(UsageFormatting.compact(12_000), "12K")
        XCTAssertEqual(UsageFormatting.compact(2_450_000), "2.5M")
        XCTAssertEqual(UsageFormatting.compactTotalOrDash(TokenCounts()), "—")
        var counts = TokenCounts()
        counts.output = 842
        XCTAssertEqual(UsageFormatting.compactTotalOrDash(counts), "842")

        let model = SettingsModel()
        let report = UsageReport.empty(window: .sevenDays)
        let view = SettingsUsagePane(previewReport: report).environmentObject(model)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: SettingsMetrics.contentWidth, height: 900)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 200)
    }

    func testParallelMultiFileParsingAggregatesAllFilesAndCachesSecondRead() async throws {
        let projectsDir = tempRoot.appendingPathComponent(".claude/projects/many", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)

        let fileCount = 12
        for idx in 0..<fileCount {
            let file = projectsDir.appendingPathComponent("sess-\(idx).jsonl")
            let line = #"{"type":"assistant","cwd":"/Users/dev/droppy","timestamp":"2026-12-08T10:00:05Z","message":{"id":"msg_\#(idx)","model":"claude-opus-5-5","usage":{"input_tokens":100,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":50}}}"#
            try line.write(to: file, atomically: true, encoding: .utf8)
        }

        let now = ISO8601DateFormatter().date(from: "2026-12-08T12:00:00Z")!
        let reader = UsageReader(
            claudeRoots: { [self.tempRoot.appendingPathComponent(".claude")] },
            codexRoot: tempRoot.appendingPathComponent(".codex/sessions"),
            hiddenFolders: { [] },
            lapsLoader: { _, _, _ in UsageReader.LapSources(hook: [], log: [], hosted: []) }
        )

        let first = await reader.report(window: .today, now: now)
        XCTAssertEqual(first.tokens.input, 100 * fileCount)
        XCTAssertEqual(first.tokens.output, 50 * fileCount)
        let parsesAfterFirst = await reader.parseCountForTesting
        XCTAssertEqual(parsesAfterFirst, fileCount)

        let second = await reader.report(window: .today, now: now)
        XCTAssertEqual(second.tokens, first.tokens)
        let parsesAfterSecond = await reader.parseCountForTesting
        XCTAssertEqual(parsesAfterSecond, fileCount)
    }
}

extension UsageReportTests {
    func testAggregationGroupsSortsAndPrecomputesPresentation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let events = [
            UsageReader.TokenEvent(timestamp: now, sessionKey: "s1", agent: "claude", model: "opus", projectPath: "/tmp/shop", tokens: TokenCounts(input: 100, cachedRead: 20, cacheWrite: 10, output: 5)),
            UsageReader.TokenEvent(timestamp: now, sessionKey: "s2", agent: "claude", model: "opus", projectPath: "/tmp/shop", tokens: TokenCounts(input: 50, cachedRead: 0, cacheWrite: 0, output: 25)),
            UsageReader.TokenEvent(timestamp: now, sessionKey: "s3", agent: "codex", model: "gpt", projectPath: "/tmp/api", tokens: TokenCounts(input: 10, cachedRead: 0, cacheWrite: 0, output: 5))
        ]
        let report = UsageReader.aggregate(
            window: .sevenDays,
            now: now,
            events: events,
            laps: [],
            summary: .empty,
            workspace: .empty,
            hiddenFolderCount: 0
        )
        XCTAssertEqual(report.tokens.total, 225)
        XCTAssertEqual(report.byAgent.map(\.name), ["claude", "codex"])
        XCTAssertEqual(report.byAgent.first?.sessions, 2)
        XCTAssertEqual(report.byModel.first?.name, "opus")
        XCTAssertEqual(report.byModel.first?.tokens.total, 210)
        XCTAssertEqual(report.byProject.first?.name, "shop")
        XCTAssertEqual(report.presentation.modelPreview, report.byModel)
        XCTAssertEqual(report.presentation.projectPreview, report.byProject)
        XCTAssertEqual(report.presentation.compactTotalTokens, "225")
    }

    @MainActor
    func testUsageAccountsAndAgentsEmptyStateRenderCleanlyAtXLargeType() {
        defer { DroppyUI.updateTypeScale(.large) }
        DroppyUI.updateTypeScale(.accessibility3)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = IslandUsageView(
            cliProxy: .preview(snapshot: CLIProxySnapshot(
                fetchedAt: now,
                baseURL: "http://127.0.0.1:8317",
                accounts: [
                    CLIProxyAccountLimit(
                        id: "claude",
                        authIndex: "1",
                        rawName: "",
                        displayName: "ops@anthropic.local",
                        provider: "Claude",
                        plan: nil,
                        status: .active,
                        windows: [
                            CLIProxyLimitWindow(id: "5h", label: "5h session", remainingFraction: 1.0, resetAt: now.addingTimeInterval(3 * 3600 + 1260), remainingSeconds: 12060),
                            CLIProxyLimitWindow(id: "7d", label: "7d weekly", remainingFraction: 0.52, resetAt: now.addingTimeInterval(163052), remainingSeconds: 163052),
                        ],
                        quotaError: nil
                    )
                ],
                proxyRequests: 12,
                proxyTokens: 400_000
            )),
            previewReport: UsageReport(
                window: .today,
                generatedAt: now,
                summary: AgentStatsSummary(agentMinutes: 48, handsOnMinutes: 6, stepIns: 4, commits: 3, sessions: 12),
                tokens: TokenCounts(input: 45_000, cachedRead: 1_100_000, cacheWrite: 12_000, output: 83_000),
                byAgent: [],
                byModel: [],
                byProject: [],
                workspace: .empty,
                hiddenFolderCount: 0,
                presentation: .make(tokens: TokenCounts(input: 45_000, cachedRead: 1_100_000, cacheWrite: 12_000, output: 83_000), models: [], projects: [])
            )
        )
        .environment(\.dynamicTypeSize, .accessibility3)

        let usageHost = NSHostingView(rootView: usage)
        let width = ShelfMetrics.schoolWidth
        let height = ShelfMetrics.pageHeight(topInset: 32)
        usageHost.frame = NSRect(x: 0, y: 0, width: width, height: height)
        usageHost.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(usageHost.fittingSize.width, width + 1)

        let savedSessions = AgentMonitor.shared.sessions
        defer { AgentMonitor.shared.seedForPreview(savedSessions) }
        AgentMonitor.shared.seedForPreview([])

        let agentsEmpty = IslandAgentsView()
            .frame(width: width, height: height)
            .environment(\.dynamicTypeSize, .accessibility3)
        let agentsHost = NSHostingView(rootView: agentsEmpty)
        agentsHost.frame = NSRect(x: 0, y: 0, width: width, height: height)
        agentsHost.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(agentsHost.fittingSize.height, height - 1)
    }

    func testUsageReaderReportWarmCacheSkipsRedundantBuildsUntilForced() async {
        let reader = UsageReader(
            claudeRoots: { [] },
            codexRoot: tempRoot.appendingPathComponent(".codex/sessions"),
            hiddenFolders: { [] },
            lapsLoader: { _, _, _ in UsageReader.LapSources(hook: [], log: [], hosted: []) }
        )

        let t0 = Date()
        _ = await reader.report(window: .today, now: t0)
        let afterFirst = await reader.reportBuildCountForTesting
        XCTAssertEqual(afterFirst, 1)

        _ = await reader.report(window: .today, now: t0.addingTimeInterval(2))
        let afterWarm = await reader.reportBuildCountForTesting
        XCTAssertEqual(afterWarm, 1, "warm live report within TTL should be reused without re-scanning")

        _ = await reader.report(window: .today, now: t0.addingTimeInterval(2), forceRefresh: true)
        let afterForced = await reader.reportBuildCountForTesting
        XCTAssertEqual(afterForced, 2)
    }

    func testTokenCountsSaturatesOnOverflow() {
        let huge = TokenCounts(input: Int.max - 5, cachedRead: 100, cacheWrite: 50, output: 20)
        XCTAssertEqual(huge.total, Int.max)
        let combined = huge + TokenCounts(input: 10, cachedRead: Int.max, cacheWrite: 0, output: 1)
        XCTAssertEqual(combined.input, Int.max)
        XCTAssertEqual(combined.cachedRead, Int.max)
        XCTAssertEqual(combined.total, Int.max)
    }

    func testUsageReaderRejectsSymlinksOversizedBooleansAndExtremeIntegers() throws {
        let dir = tempRoot.appendingPathComponent("hostile-usage", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let claudeFile = dir.appendingPathComponent("claude.jsonl")
        let claudeLines = [
            #"{"type":"assistant","timestamp":"2026-12-26T09:00:00Z","message":{"id":"m1","model":"claude-sonnet-4","usage":{"input_tokens":true,"output_tokens":false}}}"#,
            #"{"type":"assistant","timestamp":"2026-12-26T09:01:00Z","message":{"id":"m2","model":"claude-sonnet-4","usage":{"input_tokens":9223372036854775807,"output_tokens":42}}}"#,
        ]
        try claudeLines.joined(separator: "\n").write(to: claudeFile, atomically: true, encoding: .utf8)

        let claudeEvents = UsageReader.parseClaudeJSONL(at: claudeFile)
        XCTAssertEqual(claudeEvents.count, 1, "boolean-only usage must not count as 1 token")
        XCTAssertEqual(claudeEvents[0].tokens.input, Int.max)
        XCTAssertEqual(claudeEvents[0].tokens.output, 42)
        XCTAssertEqual(claudeEvents[0].tokens.total, Int.max)

        // Size cap rejects oversized transcripts cleanly.
        XCTAssertTrue(UsageReader.parseClaudeJSONL(at: claudeFile, maxBytes: 16).isEmpty)

        // Symlinked JSONL is rejected.
        let symlink = dir.appendingPathComponent("link.jsonl")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: claudeFile)
        XCTAssertTrue(UsageReader.parseClaudeJSONL(at: symlink).isEmpty)
        XCTAssertTrue(UsageReader.parseCodexJSONL(at: symlink).isEmpty)

        // Codex extreme values do not trap on totInput + totOutput == totTotal.
        let codexFile = dir.appendingPathComponent("codex.jsonl")
        let codexLine = #"{"type":"event_msg","timestamp":"2026-12-26T09:02:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":9223372036854775807,"cached_input_tokens":0,"cache_write_input_tokens":5,"output_tokens":10,"total_tokens":9223372036854775807}}}}"#
        try codexLine.write(to: codexFile, atomically: true, encoding: .utf8)
        let codexEvents = UsageReader.parseCodexJSONL(at: codexFile)
        XCTAssertEqual(codexEvents.count, 1)
        XCTAssertEqual(codexEvents[0].tokens.total, Int.max)
    }

    func testUsageReaderAggregateIgnoresNonFiniteLapDuration() {
        let now = Date()
        let nanLap = Lap(
            id: "nan-lap",
            kind: .claude,
            repoPath: "/Users/dev/droppy",
            task: "Corrupt",
            startedAt: now.addingTimeInterval(-60),
            endedAt: now,
            agentSeconds: .nan,
            handsOnSeconds: .infinity,
            stepIns: 0,
            commits: [],
            filesModified: 0,
            steps: []
        )
        let report = UsageReader.aggregate(
            window: .today,
            now: now,
            events: [],
            laps: [nanLap],
            summary: .empty,
            workspace: .empty,
            hiddenFolderCount: 0
        )
        XCTAssertEqual(report.byAgent.first?.agentMinutes, 0)
        XCTAssertEqual(report.byProject.first?.agentMinutes, 0)
    }
}
