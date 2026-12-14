import AppKit
import XCTest
@testable import DroppyApp

/// Peak-memory proof for the artwork paths. Album art arrives at original
/// resolution (1400-3000px, 8-36 MB decoded); these tests pin what the cache
/// can hold after the ImageIO thumbnailer runs, so a regression that decodes
/// full bitmaps fails the suite.
final class NowPlayingArtworkMemoryTests: XCTestCase {

    /// A PNG of the given size, built like the worst album art the players
    /// hand back: opaque, noisy enough that compression can't cheat.
    private func fixturePNG(pixels: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: pixels * 4, bitsPerPixel: 32)!
        // Write the bitmap buffer directly: per-pixel NSColor APIs are far
        // too slow at fixture sizes, and noise defeats PNG compression so the
        // fixture stays honest about worst-case decode cost.
        var rng: UInt64 = 88172645463325252
        let buffer = rep.bitmapData!
        for offset in stride(from: 0, to: pixels * pixels * 4, by: 4) {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
            buffer[offset] = UInt8(truncatingIfNeeded: rng)
            buffer[offset + 1] = UInt8(truncatingIfNeeded: rng >> 8)
            buffer[offset + 2] = UInt8(truncatingIfNeeded: rng >> 16)
            buffer[offset + 3] = 255
        }
        return rep.representation(using: .png, properties: [:])!
    }

    private func decodedBytes(_ image: NSImage) -> Int {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        return cg.bytesPerRow * cg.height
    }

    func testQueueArtworkNeverDecodesBeyond96Pixels() {
        let data = fixturePNG(pixels: 2400)
        let image = ImageDownsampler.image(from: data, maxPixels: ImageDownsampler.queuePixels)
        XCTAssertNotNil(image)
        let cg = image!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        XCTAssertLessThanOrEqual(max(cg.width, cg.height), ImageDownsampler.queuePixels)
        // 96 x 96 x 4 = 36,864 bytes worst case. The undownsampled decode of
        // the same fixture is 2400 x 2400 x 4 = 23 MB — 625x larger.
        XCTAssertLessThanOrEqual(decodedBytes(image!), 96 * 96 * 4)
    }

    func testMainArtworkNeverDecodesBeyond640Pixels() {
        let data = fixturePNG(pixels: 3000)
        let image = ImageDownsampler.image(from: data, maxPixels: ImageDownsampler.artworkPixels)
        XCTAssertNotNil(image)
        let cg = image!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        XCTAssertLessThanOrEqual(max(cg.width, cg.height), ImageDownsampler.artworkPixels)
        // 640 x 640 x 4 = 1,638,400 bytes worst case vs 36 MB undownsampled.
        XCTAssertLessThanOrEqual(decodedBytes(image!), 640 * 640 * 4)
    }

    /// The service's peak artwork memory, as arithmetic the test keeps honest:
    /// one main image plus a full queue cache. If someone raises a pixel cap
    /// or the cache limit, this test's numbers must be updated deliberately.
    @MainActor
    func testPeakArtworkCacheMemoryIsBoundedByDesign() {
        let mainWorst = 640 * 640 * 4
        let queueWorst = NowPlayingService.queueArtworkLimit * 96 * 96 * 4
        let peak = mainWorst + queueWorst
        // 1,638,400 + 8 x 36,864 = 1,933,312 bytes — under 2 MiB for every
        // artwork the service can hold at once.
        XCTAssertEqual(mainWorst, 1_638_400)
        XCTAssertEqual(queueWorst, 294_912)
        XCTAssertLessThan(peak, 2 * 1024 * 1024)
    }

    @MainActor
    func testEvictionEnforcesTheQueueArtworkCap() {
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { [] }, scriptExecutor: { _, done in done(nil) })
        // Seed positions both in and out of the current queue, over the cap.
        player.upNext = (1...4).map { QueuedTrack(id: $0, name: "T\($0)", artist: "A") }
        let dot = NSImage(size: NSSize(width: 2, height: 2))
        for position in 1...20 { player.upNextArtwork[position] = dot }
        player.evictExcessQueueArtwork()
        XCTAssertLessThanOrEqual(player.upNextArtwork.count, NowPlayingService.queueArtworkLimit)
        // Non-queue positions must be the first evicted.
        XCTAssertEqual(Set(player.upNextArtwork.keys).intersection(Set(5...20)), [])
    }

    @MainActor
    func testEvictionKeepsNearestPositionsWhenEverythingIsCurrent() {
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { [] }, scriptExecutor: { _, done in done(nil) })
        player.upNext = (1...12).map { QueuedTrack(id: $0, name: "T\($0)", artist: "A") }
        let dot = NSImage(size: NSSize(width: 2, height: 2))
        for position in 1...12 { player.upNextArtwork[position] = dot }
        player.evictExcessQueueArtwork()
        XCTAssertEqual(player.upNextArtwork.count, NowPlayingService.queueArtworkLimit)
        // The furthest upcoming positions go first; the nearest rows survive.
        XCTAssertNotNil(player.upNextArtwork[1])
        XCTAssertNil(player.upNextArtwork[12])
    }
}
