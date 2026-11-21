import AppKit
import CoreGraphics
import XCTest
@testable import DroppyApp

/// Pure checks for the Capture Studio maths. Nothing here touches a screen, a
/// camera, ScreenCaptureKit or the pasteboard; the lead does the live check.
final class CaptureStudioTests: XCTestCase {

    // MARK: Capture geometry

    func testRectValidationClipsAndRejectsSlivers() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)

        XCTAssertEqual(
            CaptureGeometry.validatedRect(CGRect(x: -10, y: -10, width: 60, height: 60), within: bounds),
            CGRect(x: 0, y: 0, width: 50, height: 50)
        )
        XCTAssertNil(CaptureGeometry.validatedRect(CGRect(x: 0, y: 0, width: 4, height: 40), within: bounds))
        XCTAssertNil(CaptureGeometry.validatedRect(CGRect(x: 200, y: 200, width: 10, height: 10), within: bounds))
        XCTAssertNil(CaptureGeometry.validatedRect(.null, within: bounds))
        XCTAssertNil(CaptureGeometry.validatedRect(.zero, within: bounds))
    }

    func testPixelRectFlipsIntoCGImageCoordinates() {
        let rect = CaptureGeometry.pixelRect(
            for: CGRect(x: 10, y: 10, width: 20, height: 20),
            bounds: CGRect(x: 0, y: 0, width: 100, height: 100),
            imageSize: CGSize(width: 200, height: 200)
        )
        XCTAssertEqual(rect, CGRect(x: 20, y: 140, width: 40, height: 40))
    }

    // MARK: Source selection

    func testSourcePrefersMainDisplayAndFiltersWindowTitles() {
        let main = CaptureDisplay(id: 2, width: 1920, height: 1080)
        let other = CaptureDisplay(id: 1, width: 1440, height: 900)
        let catalog = CaptureSourceCatalog(displays: [other, main], windows: [
            CaptureWindowSource(id: 10, title: "Notes", ownerName: "Apple", width: 800, height: 600),
            CaptureWindowSource(id: 11, title: "Untitled", ownerName: "Editor", width: 640, height: 480)
        ])

        XCTAssertEqual(CaptureSourceSelection.display(in: catalog, preferring: 2), main)
        XCTAssertEqual(CaptureSourceSelection.display(in: catalog, preferring: 99), other)
        XCTAssertEqual(CaptureSourceSelection.window(in: catalog, titled: "notes")?.id, 10)
        XCTAssertEqual(CaptureSourceSelection.window(in: catalog, titled: "editor")?.id, 11)
        XCTAssertNil(CaptureSourceSelection.window(in: catalog, titled: "missing"))
    }

    // MARK: Markup geometry

    func testArrowHeadSitsBehindTheTipAndIsSymmetric() {
        let head = MarkupGeometry.arrowHead(tip: CGPoint(x: 100, y: 0), from: .zero,
                                            length: 10, halfAngleDegrees: 30)
        XCTAssertLessThan(head.left.x, 100)
        XCTAssertLessThan(head.right.x, 100)
        XCTAssertEqual(head.left.y, -head.right.y, accuracy: 0.001)
        XCTAssertEqual(hypot(head.left.x - 100, head.left.y), 10, accuracy: 0.001)
    }

    func testRectangleNormalisesReversedDragAndClampsToImage() {
        let rect = MarkupGeometry.rectangle(
            from: CGPoint(x: 80, y: 60),
            to: CGPoint(x: 20, y: 10),
            clampedTo: CGRect(x: 0, y: 0, width: 50, height: 50)
        )
        XCTAssertEqual(rect, CGRect(x: 20, y: 10, width: 30, height: 40))
    }

    func testHighlightBandHasMinimumThickness() {
        let band = MarkupGeometry.highlightRect(from: CGPoint(x: 10, y: 50),
                                                to: CGPoint(x: 90, y: 50), thickness: 14)
        XCTAssertEqual(band.height, 14, accuracy: 0.001)
        XCTAssertEqual(band.minY, 43, accuracy: 0.001)
        XCTAssertEqual(band.width, 80, accuracy: 0.001)
    }

    func testOnlyBlurStrokesContributeRegions() {
        let strokes = [
            MarkupStroke(tool: .arrow, start: .zero, end: CGPoint(x: 1, y: 1)),
            MarkupStroke(tool: .blur, start: CGPoint(x: 5, y: 5), end: CGPoint(x: 25, y: 25))
        ]
        let regions = MarkupGeometry.blurRegions(in: strokes)
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions.first, CGRect(x: 5, y: 5, width: 20, height: 20))
    }

    func testPixelationBlockSizeHasAFloor() {
        XCTAssertEqual(MarkupGeometry.pixelationBlockSize(imageSize: CGSize(width: 800, height: 600),
                                                          targetBlocks: 40), 20)
        XCTAssertEqual(MarkupGeometry.pixelationBlockSize(imageSize: CGSize(width: 10, height: 10),
                                                          targetBlocks: 40), 2)
    }

    func testCanvasLayoutMapsFittedPointsBackIntoImagePixels() {
        let scale = MarkupCanvasLayout.fitScale(viewSize: CGSize(width: 200, height: 200),
                                                imageSize: CGSize(width: 400, height: 200))
        XCTAssertEqual(scale, 0.5)

        let point = MarkupCanvasLayout.imagePoint(for: CGPoint(x: 100, y: 100),
                                                  viewSize: CGSize(width: 200, height: 200),
                                                  imageSize: CGSize(width: 400, height: 200))
        XCTAssertEqual(point, CGPoint(x: 200, y: 100))
    }

    func testUndoRemovesOneStepAndClearEmptiesHistory() {
        let strokes = [
            MarkupStroke(tool: .arrow, start: .zero, end: CGPoint(x: 1, y: 1)),
            MarkupStroke(tool: .rectangle, start: .zero, end: CGPoint(x: 2, y: 2)),
            MarkupStroke(tool: .highlight, start: .zero, end: CGPoint(x: 3, y: 3))
        ]
        XCTAssertEqual(MarkupHistory.undo(strokes), Array(strokes.prefix(2)))
        XCTAssertTrue(MarkupHistory.clear(strokes).isEmpty)
    }

    // MARK: Rendering (pure CGImage, no screen access)

    func testRendererKeepsImageSizeForEveryTool() {
        let base = solidImage(width: 32, height: 32)
        let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
        let strokes = [
            MarkupStroke(tool: .blur, start: CGPoint(x: 2, y: 2), end: CGPoint(x: 12, y: 12), bounds: bounds),
            MarkupStroke(tool: .pixelate, start: CGPoint(x: 14, y: 2), end: CGPoint(x: 24, y: 12), bounds: bounds),
            MarkupStroke(tool: .arrow, start: CGPoint(x: 2, y: 20), end: CGPoint(x: 20, y: 28), bounds: bounds),
            MarkupStroke(tool: .rectangle, start: CGPoint(x: 4, y: 16), end: CGPoint(x: 18, y: 26), bounds: bounds),
            MarkupStroke(tool: .highlight, start: CGPoint(x: 4, y: 30), end: CGPoint(x: 18, y: 30), bounds: bounds),
            MarkupStroke(tool: .text, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 20, y: 20),
                         text: "Hi", bounds: bounds)
        ]
        let rendered = MarkupRenderer.rendered(base, strokes: strokes)
        XCTAssertNotNil(rendered)
        XCTAssertEqual(rendered?.width, 32)
        XCTAssertEqual(rendered?.height, 32)
        XCTAssertNotNil(MarkupRenderer.rendered(base, strokes: []))
    }

    // MARK: Naming and time

    func testUniqueDestinationSkipsTakenNamesWithoutTouchingDisk() {
        let taken: Set<String> = ["Capture.png", "Capture 2.png"]
        let folder = URL(fileURLWithPath: "/tmp/CaptureStudioTests", isDirectory: true)
        let url = CaptureNaming.uniqueDestination(baseName: "Capture", ext: "png", in: folder,
                                                  exists: { taken.contains($0.lastPathComponent) })
        XCTAssertEqual(url.lastPathComponent, "Capture 3.png")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path,
                       folder.standardizedFileURL.path)

        let blank = CaptureNaming.uniqueDestination(baseName: "   ", ext: "png", in: folder,
                                                    exists: { _ in false })
        XCTAssertEqual(blank.lastPathComponent, "Capture.png")
    }

    func testTrimRangeIsClampedAndTooShortRangesFail() {
        let range = CaptureTime.clampedRange(start: -5, end: 20, duration: 10)
        XCTAssertEqual(range?.start, 0)
        XCTAssertEqual(range?.end, 10)
        XCTAssertNil(CaptureTime.clampedRange(start: 5, end: 5.01, duration: 10))
        XCTAssertNil(CaptureTime.clampedRange(start: 0, end: 1, duration: 0))
        XCTAssertNil(CaptureTime.clampedRange(start: .nan, end: 1, duration: 10))
    }

    func testRecordingNamingNeverReusesAnExistingFile() {
        let taken: Set<String> = ["Droppy Recording.mp4"]
        let folder = URL(fileURLWithPath: "/tmp/CaptureRecordings", isDirectory: true)
        let url = RecordingNaming.outputURL(baseName: "Droppy Recording", ext: "mp4", in: folder,
                                            exists: { taken.contains($0.lastPathComponent) })
        XCTAssertEqual(url.lastPathComponent, "Droppy Recording 2.mp4")
        XCTAssertEqual(url.pathExtension, "mp4")
    }

    func testClockFormatsElapsedTime() {
        XCTAssertEqual(CaptureTime.clock(0), "00:00")
        XCTAssertEqual(CaptureTime.clock(65.7), "01:05")
        XCTAssertEqual(CaptureTime.clock(-4), "00:00")
    }

    // MARK: Permission copy

    func testDeniedPermissionMessageIsSpecificAndHonest() {
        XCTAssertTrue(CaptureMessages.denied.contains("Screen Recording permission needed"))
        XCTAssertTrue(CaptureMessages.denied.contains("System Settings"))
        XCTAssertTrue(CaptureMessages.note.contains("only when you start a capture"))
        XCTAssertTrue(ScreenRecorder.capabilityNote.contains("only when you press Start"))
        XCTAssertEqual(CapturePermissionState.denied.rawValue, "denied")
    }

    // MARK: Helpers

    private func solidImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}
