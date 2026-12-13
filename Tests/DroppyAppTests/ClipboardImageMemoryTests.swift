import AppKit
import os
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class ClipboardImageMemoryTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    nonisolated func footprintMiB() -> Double {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rebound)
            }
        }
        guard result == 0 else { return 0 }
        return Double(info.ri_phys_footprint) / 1_048_576
    }

    func makeLargeImages(count: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyClipMemory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1600,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(rep.bitmapData!, 170, rep.bytesPerRow * rep.pixelsHigh)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let source = folder.appendingPathComponent("large-000.png")
        try png.write(to: source)
        for index in 1..<count {
            try FileManager.default.linkItem(at: source, to: folder.appendingPathComponent(String(format: "large-%03d.png", index)))
        }
        return folder
    }

    func forceDecode(_ image: NSImage?) {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testThumbnailCacheBoundsPeakAcrossAFiveThousandClipHistory() async throws {
        let uniqueCount = 36
        let folder = try makeLargeImages(count: uniqueCount)
        let paths = (0..<uniqueCount).map { folder.appendingPathComponent(String(format: "large-%03d.png", $0)).path }
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        service.items = (0..<5_000).map { index in
            ClipboardItem(type: .images, text: paths[index % uniqueCount], detail: ClipboardService.copiedImageDetail,
                          date: Date().addingTimeInterval(Double(index)))
        }
        XCTAssertEqual(service.items.count, 5_000)

        await ClipThumbnailStore.shared.resetForTesting()
        _ = footprintMiB()
        let base = footprintMiB()
        var peak = base
        for path in paths {
            let art = await ClipThumbnailStore.shared.load(path: path)
            forceDecode(art.image)
            peak = max(peak, footprintMiB())
        }
        let stats = await ClipThumbnailStore.shared.statistics()
        let increase = peak - base
        print(String(format: "CLIP_IMAGE_MEMORY_AFTER history=5000 unique=%d cardPixels=%d cache_entries=%d cache_bytes=%d completed_loads=%d peak_increase_mib=%.1f",
                     uniqueCount, ClipArtwork.cardPixels, stats.entries, stats.bytes, stats.completedLoads, increase))
        XCTAssertLessThanOrEqual(stats.bytes, ClipThumbnailStore.maximumBytes)
        XCTAssertLessThanOrEqual(stats.entries, ClipThumbnailStore.maximumEntries)
        XCTAssertEqual(stats.completedLoads, uniqueCount, "each distinct file decodes once even though 5,000 clips reference them")
        XCTAssertLessThan(increase, 32, "bounded thumbnails must stay far below retaining full screenshots or 1280px per-row bitmaps")
    }

    func testCachedThumbnailLoadsStayCheapAcrossAFullGridScroll() async throws {
        let count = 8
        let folder = try makeLargeImages(count: count)
        let paths = (0..<count).map { folder.appendingPathComponent(String(format: "large-%03d.png", $0)).path }
        await ClipThumbnailStore.shared.resetForTesting()
        for path in paths {
            _ = await ClipThumbnailStore.shared.load(path: path)
        }
        let loads = 400
        let start = Date()
        for index in 0..<loads {
            _ = await ClipThumbnailStore.shared.load(path: paths[index % count])
        }
        let elapsed = Date().timeIntervalSince(start) * 1000
        let stats = await ClipThumbnailStore.shared.statistics()
        print(String(format: "CLIP_THUMB_CACHED_LOADS loads=%d elapsed_ms=%.2f per_load_us=%.1f completed_decodes=%d",
                     loads, elapsed, elapsed * 1000 / Double(loads), stats.completedLoads))
        XCTAssertEqual(stats.completedLoads, count, "cached hits must never decode again")
        XCTAssertEqual(stats.entries, count)
        XCTAssertLessThan(elapsed, PerfBudget.loadScaledMilliseconds(900), "400 cached thumbnail hits for one scroll pass must stay well inside a second")
    }

    func testRecreatedClipCardSeedsRememberedArtOnItsFirstFrame() async throws {
        let folder = try makeLargeImages(count: 2)
        let first = folder.appendingPathComponent("large-000.png").path
        let second = folder.appendingPathComponent("large-001.png").path
        await ClipThumbnailStore.shared.resetForTesting()
        let art = await ClipThumbnailStore.shared.load(path: first)
        XCTAssertNotNil(art.image)
        ClipArtworkMemo.remember(art, for: first)
        XCTAssertNotNil(ClipCardArt<EmptyView>.seededArt(path: first).image,
                        "a recreated card draws the remembered bitmap before the actor answers")
        XCTAssertNil(ClipCardArt<EmptyView>.seededArt(path: second).image,
                     "a path that was never decoded still starts empty")

        for index in 0..<(ClipArtworkMemo.limit + 8) {
            ClipArtworkMemo.remember(ClipArtwork.Art(image: NSImage(size: NSSize(width: 1, height: 1)), pixelSize: nil),
                                     for: "memo-\(index)")
        }
        XCTAssertLessThanOrEqual(ClipArtworkMemo.count, ClipArtworkMemo.limit,
                                 "the synchronous mirror stays bounded to a screenful")
        ClipArtworkMemo.reset()
    }

    func testThumbnailCacheDeduplicatesAndInvalidatesWhenFileChanges() async throws {
        let folder = try makeLargeImages(count: 1)
        let path = folder.appendingPathComponent("large-000.png").path
        await ClipThumbnailStore.shared.resetForTesting()

        async let first = ClipThumbnailStore.shared.load(path: path)
        async let second = ClipThumbnailStore.shared.load(path: path)
        _ = await (first, second)
        var stats = await ClipThumbnailStore.shared.statistics()
        XCTAssertEqual(stats.completedLoads, 1, "simultaneous cards for one image share one decode")
        XCTAssertEqual(stats.entries, 1)

        try await Task.sleep(for: .milliseconds(20))
        let replacement = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(replacement.bitmapData!, 40, replacement.bytesPerRow * replacement.pixelsHigh)
        let data = try XCTUnwrap(replacement.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        _ = await ClipThumbnailStore.shared.load(path: path)
        stats = await ClipThumbnailStore.shared.statistics()
        XCTAssertEqual(stats.completedLoads, 2, "a changed file stamp gets a fresh thumbnail instead of stale art")
    }

    /// Privacy removal owns in-flight decodes too. `forget` cancels and
    /// invalidates the generation so a slow decode finishing afterwards cannot
    /// put the forgotten bitmap back into the cache.
    func testForgetCancelsInFlightThumbnailAndDoesNotRecacheIt() async throws {
        let started = OSAllocatedUnfairLock(initialState: false)
        let release = OSAllocatedUnfairLock(initialState: false)
        let store = ClipThumbnailStore(decode: { _ in
            started.withLock { $0 = true }
            for _ in 0..<200 {
                if release.withLock({ $0 }) || Task.isCancelled { break }
                Thread.sleep(forTimeInterval: 0.005)
            }
            return ClipArtwork.Art(image: NSImage(size: NSSize(width: 8, height: 8)), pixelSize: (8, 8))
        })
        let folder = try makeLargeImages(count: 1)
        let path = folder.appendingPathComponent("large-000.png").path

        async let loaded = store.load(path: path)
        let startDeadline = Date().addingTimeInterval(1)
        while !started.withLock({ $0 }), Date() < startDeadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(started.withLock { $0 }, "the controlled decode must be in flight")

        await store.forget(paths: [path])
        release.withLock { $0 = true }
        let art = await loaded
        XCTAssertNotNil(art.image, "the caller still receives the decode it awaited")
        let stats = await store.statistics()
        XCTAssertEqual(stats.entries, 0, "a decode invalidated by forget must not be cached afterwards")
    }

}


extension ClipboardImageMemoryTests {
    /// Clearing history is a privacy action: the decoded bitmaps for the clips
    /// that leave the list should go with them. Pinned clips stay, so theirs do.
    func testClearAllForgetsUnpinnedThumbnailsButKeepsPinnedOnes() async throws {
        let folder = try makeLargeImages(count: 2)
        let pinnedPath = folder.appendingPathComponent("large-000.png").path
        let unpinnedPath = folder.appendingPathComponent("large-001.png").path
        await ClipThumbnailStore.shared.resetForTesting()

        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: TestDefaults.pasteboard())
        service.items = [
            ClipboardItem(type: .images, text: pinnedPath, detail: ClipboardService.copiedImageDetail,
                          date: Date(), isPinned: true),
            ClipboardItem(type: .images, text: unpinnedPath, detail: ClipboardService.copiedImageDetail,
                          date: Date().addingTimeInterval(1)),
        ]
        let pinnedArt = await ClipThumbnailStore.shared.load(path: pinnedPath)
        let unpinnedArt = await ClipThumbnailStore.shared.load(path: unpinnedPath)
        ClipArtworkMemo.remember(pinnedArt, for: pinnedPath)
        ClipArtworkMemo.remember(unpinnedArt, for: unpinnedPath)
        var stats = await ClipThumbnailStore.shared.statistics()
        XCTAssertEqual(stats.entries, 2)

        service.clearAll()
        try await Task.sleep(for: .milliseconds(40))

        stats = await ClipThumbnailStore.shared.statistics()
        XCTAssertEqual(stats.entries, 1, "only the pinned clip keeps its decoded bitmap")
        XCTAssertNotNil(ClipArtworkMemo.art(for: pinnedPath))
        XCTAssertNil(ClipArtworkMemo.art(for: unpinnedPath))
        XCTAssertEqual(service.items.map(\.text), [pinnedPath], "pinned clips survive a clear")
    }
}
