import AppKit
import XCTest
@testable import DroppyApp

extension SettingsTests {
    /// Rotate histories, files and tracks in a single process. Warm the
    /// frameworks before sampling so the growth represents retained work.
    func testSessionSoakDropsReplacedHistoriesAndDeletedLogs() async throws {
        let home = try agentHome()
        let service = ClipboardService(startMonitoring: false, defaults: freshDefaults(),
                                       pasteboard: TestDefaults.pasteboard())
        let agents = AgentActivityReader(home: home, isAlive: { _ in true })
        let usage = UsageReader(claudeRoots: { [home.appendingPathComponent(".claude")] },
                                codexRoot: home.appendingPathComponent("empty"), hiddenFolders: { [] },
                                lapsLoader: { _, _, _ in .init(hook: [], log: [], hosted: []) })
        var lyrics = LyricsMemoryCache()
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 768, pixelsHigh: 512,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(rep.bitmapData!, 180, rep.bytesPerRow * rep.pixelsHigh)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let now = Date()
        var baseline = 0.0
        for round in 0..<18 {
            try autoreleasepool {
                service.items = (0..<40).map { index in
                    ClipboardItem(type: .all, text: "\(round)-\(index) " + String(repeating: "ABCD", count: 16_384),
                                  detail: nil, date: now)
                }
                service.searchQuery = "abcd"
                XCTAssertEqual(service.filteredItems.count, 40)
                for song in 0..<12 {
                    let key = "\(round)-\(song)"
                    lyrics.storeRaw(.init(synced: nil, plain: key), for: key)
                    lyrics.storeLines([.init(time: 0, text: key)], approximate: true, for: key)
                }
                try writeClaudeSession(home: home, pid: 1, id: "sample-\(round)", status: "busy", startedAt: now, since: now)
            }
            let image = home.appendingPathComponent("screen-\(round).png")
            try png.write(to: image)
            let preview = await Task.detached {
                ScreenshotMonitorService.decodePreviewImage(image)?.size.width
            }.value
            XCTAssertEqual(preview, 96)
            let thumbnail = await ClipThumbnailStore.shared.load(path: image.path)
            XCTAssertNotNil(thumbnail.image)
            let log = home.appendingPathComponent(".claude/projects/-Users-x-my-app/sample-\(round).jsonl")
            try writeLines([["type": "last-prompt", "lastPrompt": "task \(round)"]], to: log)
            _ = await agents.sessions(now: now, tools: [.claude])
            _ = await usage.report(window: .today, now: now, forceRefresh: true)
            try FileManager.default.removeItem(at: log)
            if round == 4 { baseline = try sessionFootprintMiB() }
        }
        let growth = try sessionFootprintMiB() - baseline
        let stats = await usage.cacheStatisticsForTesting()
        let digests = await agents.cachedTranscriptCount
        print("SESSION_SOAK growth_mib=\(growth) search=\(service.searchDocumentCache.count) logs=\(stats.fileCount) digests=\(digests) tracks=\(lyrics.count)")
        XCTAssertEqual(digests, 1)
        XCTAssertEqual(lyrics.count, lyrics.limit)
        XCTAssertEqual(stats.fileCount, 1)
        XCTAssertEqual(service.searchDocumentCache.count, service.items.count)
        XCTAssertLessThan(growth, 24)
        service.items = []
        XCTAssertTrue(service.searchDocumentCache.isEmpty)
        XCTAssertTrue(service.narrowingResult.isEmpty)
        XCTAssertTrue(service.filteredCacheItems.isEmpty)
    }

    private func sessionFootprintMiB() throws -> Double {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        XCTAssertEqual(status, 0)
        return Double(info.ri_phys_footprint) / 1_048_576
    }
}
