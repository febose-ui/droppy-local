import AppKit
import XCTest
@testable import DroppyApp

/// Large-image memory measurements for the performance lane. Fixtures are
/// temporary hard links to one large PNG: each path is distinct to the cache,
/// while the fixture does not need hundreds of megabytes of disk space.
@MainActor
final class PerfImageMemoryTests: XCTestCase {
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

    func makeLargeImageFixture(count: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyPerfImages-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1600,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        // Uniform pixels keep fixture creation cheap; the memory behaviour under
        // test comes from decoding/display-sizing hundreds of distinct paths,
        // not from entropy in the source PNG.
        let bytes = rep.bitmapData!
        memset(bytes, 0x44, rep.bytesPerRow * rep.pixelsHigh)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let source = folder.appendingPathComponent("large-000.png")
        try png.write(to: source)
        for index in 1..<count {
            try FileManager.default.linkItem(at: source, to: folder.appendingPathComponent(String(format: "large-%03d.png", index)))
        }
        return folder
    }

    func testOversizedLargeImageThumbnailStressStaysBounded() async throws {
        let count = ClipThumbnailStore.maximumEntries * 2 + 4
        let folder = try makeLargeImageFixture(count: count)
        let paths = (0..<count).map { folder.appendingPathComponent(String(format: "large-%03d.png", $0)).path }
        await ClipThumbnailStore.shared.resetForTesting()
        let base = footprintMiB()
        var peak = base
        let started = Date()

        for (index, path) in paths.enumerated() {
            let art = await ClipThumbnailStore.shared.load(path: path)
            if index == 0, let cg = art.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                XCTAssertLessThanOrEqual(max(cg.width, cg.height), ClipArtwork.cardPixels)
            }
            // Reading the CG image forces the display-sized representation to
            // materialize; the cache must evict older ones rather than retain
            // five hundred images or any full-resolution bitmap.
            if let cg = art.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                _ = cg.bytesPerRow * cg.height
            }
            peak = max(peak, footprintMiB())
        }

        let elapsed = Date().timeIntervalSince(started)
        let stats = await ClipThumbnailStore.shared.statistics()
        let increase = peak - base
        print(String(format: "PERF_IMAGE_STRESS elapsed_s=%.2f peak_increase_mib=%.1f cache_entries=%d cache_bytes=%d completed_loads=%d",
                     elapsed, increase, stats.entries, stats.bytes, stats.completedLoads))
        XCTAssertEqual(stats.completedLoads, count, "distinct paths are distinct cache entries")
        XCTAssertLessThanOrEqual(stats.entries, ClipThumbnailStore.maximumEntries)
        XCTAssertLessThanOrEqual(stats.bytes, ClipThumbnailStore.maximumBytes)
        XCTAssertLessThan(increase, 96, "a stress set more than twice the cache bound must remain orders of magnitude below full-resolution retention")
    }

    func testFiveHundredShelfAndBasketImageFilesShareOneBoundedTypeIcon() throws {
        let count = 500
        let folder = try makeLargeImageFixture(count: count)
        ClipFileIcon.resetCacheForTesting()
        defer { ClipFileIcon.resetCacheForTesting() }

        var icons: [NSImage] = []
        var items: [ShelfTrayStore.Item] = []
        for index in 0..<count {
            let path = folder.appendingPathComponent(String(format: "large-%03d.png", index)).path
            items.append(ShelfTrayStore.Item(path: path))
            icons.append(ClipFileIcon.icon(forPath: path))
        }
        XCTAssertEqual(items.count, count)
        XCTAssertTrue(icons.allSatisfy { $0 === icons[0] },
                      "Shelf/Basket file tiles use one generic type icon per file type, never a per-image decode")
        XCTAssertEqual(ClipFileIcon.cachedTypeCount, 1)
        XCTAssertLessThanOrEqual(ClipFileIcon.cachedTypeCount, ClipFileIcon.maxCachedTypes)
    }
}
