import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class MemoryTests: XCTestCase {
    func testHiddenPanelsHoldNoContent() {
        let panel = LazyContentPanel(contentRect: NSRect(x: -2000, y: -2000, width: 100, height: 100),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        var built = 0
        panel.makeContent = { built += 1; return NSView() }
        XCTAssertFalse(panel.isContentMounted, "nothing is built before it is shown")
        panel.orderFrontRegardless()
        XCTAssertTrue(panel.isContentMounted)
        panel.orderOut(nil)
        XCTAssertFalse(panel.isContentMounted, "hiding lets the content go")
        panel.orderFrontRegardless()
        XCTAssertEqual(built, 2)
        panel.orderOut(nil)
    }

    /// `close()` is the other way a panel leaves the screen; it must drop the
    /// content just like `orderOut`, or a closed panel keeps its view tree
    /// (and whatever it polls) alive while invisible.
    func testClosingAVisiblePanelDropsContent() {
        let panel = LazyContentPanel(contentRect: NSRect(x: -2000, y: -2000, width: 100, height: 100),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        var built = 0
        panel.makeContent = { built += 1; return NSView() }
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        XCTAssertTrue(panel.isContentMounted)
        panel.close()
        XCTAssertFalse(panel.isContentMounted, "closing lets the content go")
        panel.orderFrontRegardless()
        XCTAssertEqual(built, 2)
        panel.orderOut(nil)
    }

    func testArtworkIsDecodedAtDisplaySize() throws {
        let side = 2000
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let image = try XCTUnwrap(ImageDownsampler.image(from: data, maxPixels: ImageDownsampler.artworkPixels))
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(max(cg.width, cg.height), ImageDownsampler.artworkPixels)
        XCTAssertNil(ImageDownsampler.image(from: Data("not an image".utf8), maxPixels: 64))
    }

    func testNowPlayingPollsFastOnlyWhileSomeoneWatches() {
        XCTAssertEqual(NowPlayingService.pollInterval(hasSource: true, isPlaying: true, watched: true), 1.5)
        XCTAssertGreaterThan(NowPlayingService.pollInterval(hasSource: true, isPlaying: true, watched: false), 5)
        XCTAssertGreaterThan(NowPlayingService.pollInterval(hasSource: true, isPlaying: false, watched: true), 10)
        XCTAssertGreaterThan(NowPlayingService.pollInterval(hasSource: false, isPlaying: false, watched: true), 20)
    }
}
