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

    /// A Retina capture hands the editor an NSImage whose point size is half
    /// its CGImage pixel size. Strokes are authored in point space; if the
    /// renderer sees them unscaled, every annotation lands at half scale.
    func testRetinaStrokesScaleFromPointSpaceIntoPixelSpace() {
        let pointSize = CGSize(width: 400, height: 300)
        let pixelSize = CGSize(width: 800, height: 600)
        let bounds = CGRect(origin: .zero, size: pointSize)
        let strokes = [
            MarkupStroke(tool: .rectangle, start: CGPoint(x: 100, y: 50),
                         end: CGPoint(x: 200, y: 150), bounds: bounds),
            MarkupStroke(tool: .arrow, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 40, y: 60))
        ]

        let scaled = MarkupCanvasLayout.pixelStrokes(strokes, from: pointSize, to: pixelSize)
        XCTAssertEqual(scaled[0].start, CGPoint(x: 200, y: 100))
        XCTAssertEqual(scaled[0].end, CGPoint(x: 400, y: 300))
        XCTAssertEqual(scaled[0].bounds, CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertEqual(scaled[1].end, CGPoint(x: 80, y: 120))

        // File-backed screenshots (and every 1× display) pass through untouched.
        XCTAssertEqual(MarkupCanvasLayout.pixelStrokes(strokes, from: pointSize, to: pointSize), strokes)
        XCTAssertEqual(MarkupCanvasLayout.pixelStrokes(strokes, from: .zero, to: pixelSize), strokes)
    }

    func testRetinaHighlightLandsAtDoubleScaleInTheRenderedImage() throws {
        let base = solidImage(width: 200, height: 150)
        let pointSize = CGSize(width: 100, height: 75)
        let pixelSize = CGSize(width: 200, height: 150)
        let stroke = MarkupStroke(
            tool: .highlight, start: CGPoint(x: 10, y: 20), end: CGPoint(x: 40, y: 20),
            bounds: CGRect(origin: .zero, size: pointSize))

        let unscaled = try XCTUnwrap(MarkupRenderer.rendered(base, strokes: [stroke]))
        let scaled = try XCTUnwrap(MarkupRenderer.rendered(
            base, strokes: MarkupCanvasLayout.pixelStrokes([stroke], from: pointSize, to: pixelSize)))

        // Compare where each band actually changed pixels, rather than any
        // single colour value (colour management makes absolute bytes fuzzy).
        func changedXRange(_ image: CGImage) -> (min: Int, max: Int)? {
            let before = rgba(base)
            let after = rgba(image)
            var low = Int.max
            var high = -1
            for y in 0..<base.height {
                for x in 0..<base.width {
                    let i = (y * base.width + x) * 4
                    if before[i] != after[i] || before[i + 1] != after[i + 1]
                        || before[i + 2] != after[i + 2] {
                        low = min(low, x)
                        high = max(high, x)
                    }
                }
            }
            return high >= 0 ? (low, high) : nil
        }

        let oneX = try XCTUnwrap(changedXRange(unscaled))
        let twoX = try XCTUnwrap(changedXRange(scaled))
        XCTAssertLessThan(abs(oneX.min - 10), 3)
        XCTAssertLessThan(abs(oneX.max - 40), 3)
        XCTAssertLessThan(abs(twoX.min - 20), 3)
        XCTAssertLessThan(abs(twoX.max - 80), 3)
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

    // MARK: Marquee + window picker (pass 2)

    func testQuartzConversionFlipsSecondaryScreensIntoTopLeftSpace() {
        // A 1440×900 screen parked left of a 1200pt main display, its top edge
        // 180pt above the main screen's origin in AppKit space.
        let frame = CGRect(x: -1440, y: -180, width: 1440, height: 900)
        let quartz = CaptureGeometry.quartzRect(forScreenFrame: frame, mainScreenHeight: 1200)
        XCTAssertEqual(quartz, CGRect(x: -1440, y: 480, width: 1440, height: 900))
        // The screen's AppKit bottom-left corner is its Quartz top-left corner.
        let corner = CaptureGeometry.quartzPoint(CGPoint(x: -1440, y: frame.maxY),
                                                 mainScreenHeight: 1200)
        XCTAssertEqual(corner, CGPoint(x: -1440, y: 480))
    }

    func testPixelSizeAppliesBackingScaleAndFloorsAtOne() {
        XCTAssertEqual(CaptureGeometry.pixelSize(forPoints: CGSize(width: 100, height: 50), scale: 2),
                       CGSize(width: 200, height: 100))
        XCTAssertEqual(CaptureGeometry.pixelSize(forPoints: CGSize(width: 33.5, height: 10.4), scale: 2),
                       CGSize(width: 67, height: 21))
        XCTAssertEqual(CaptureGeometry.pixelSize(forPoints: CGSize(width: 0, height: 0), scale: 0),
                       CGSize(width: 1, height: 1))
    }

    func testMarqueeDragConfirmsClippedRectAndClickConfirmsWholeScreen() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertEqual(
            MarqueeSelection.confirmed(from: CGPoint(x: 750, y: 100),
                                       to: CGPoint(x: 100, y: 900), fullScreen: screen),
            CGRect(x: 100, y: 100, width: 650, height: 500)
        )
        // A click (below threshold on both axes) selects everything.
        XCTAssertEqual(
            MarqueeSelection.confirmed(from: CGPoint(x: 10, y: 10),
                                       to: CGPoint(x: 11, y: 12), fullScreen: screen),
            screen
        )
    }

    func testDimmingRectsCoverEverythingButTheSelection() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let selection = CGRect(x: 100, y: 100, width: 200, height: 150)
        let rects = MarqueeSelection.dimmingRects(around: selection, in: bounds)
        XCTAssertEqual(rects.count, 4)
        let dimmed = rects.reduce(0.0) { $0 + $1.width * $1.height }
        XCTAssertEqual(dimmed + selection.width * selection.height, bounds.width * bounds.height,
                       accuracy: 0.001)
        for rect in rects { XCTAssertTrue(rect.intersection(selection).isEmpty) }
        // No selection: the whole bounds dim.
        XCTAssertEqual(MarqueeSelection.dimmingRects(around: .zero, in: bounds), [bounds])
    }

    // MARK: Window picker filter

    private func windowSource(_ id: CGWindowID,
                              frame: CGRect,
                              isOnScreen: Bool = true,
                              layer: Int = 0,
                              pid: Int32 = 42) -> CaptureWindowSource {
        CaptureWindowSource(id: id, title: "W\(id)", ownerName: "App", width: Int(frame.width),
                            height: Int(frame.height), frame: frame, isOnScreen: isOnScreen,
                            windowLayer: layer, ownerPID: pid)
    }

    func testPickerDropsOwnWindowsOddLayersAndSlivers() {
        let good = windowSource(1, frame: CGRect(x: 10, y: 10, width: 800, height: 600))
        let ours = windowSource(2, frame: CGRect(x: 0, y: 0, width: 400, height: 300), pid: 7)
        let offscreen = windowSource(3, frame: CGRect(x: 0, y: 0, width: 400, height: 300), isOnScreen: false)
        let menuLayer = windowSource(4, frame: CGRect(x: 0, y: 0, width: 400, height: 300), layer: 25)
        let sliver = windowSource(5, frame: CGRect(x: 0, y: 0, width: 20, height: 600))
        let pickable = WindowPickerFilter.pickable([good, ours, offscreen, menuLayer, sliver],
                                                   excluding: 7)
        XCTAssertEqual(pickable.map(\.id), [1])
    }

    func testPickerTopmostKeepsFrontToBackOrderAndCycles() {
        let front = windowSource(1, frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let behind = windowSource(2, frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let windows = [front, behind]
        XCTAssertEqual(WindowPickerFilter.topmost(at: CGPoint(x: 10, y: 10), in: windows)?.id, 1)
        XCTAssertNil(WindowPickerFilter.topmost(at: CGPoint(x: 500, y: 500), in: windows))
        XCTAssertEqual(WindowPickerFilter.next(windows, after: nil)?.id, 1)
        XCTAssertEqual(WindowPickerFilter.next(windows, after: 2)?.id, 1)
        XCTAssertNil(WindowPickerFilter.next([], after: nil))
    }

    // Pass 10: `frame.contains` leaves out a window's right and bottom edges
    // (y-down Quartz), so a click there fell through to the window behind —
    // or to nothing.
    func testPickerTopmostIncludesTheRightAndBottomEdges() {
        let front = windowSource(1, frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let behind = windowSource(2, frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let windows = [front, behind]
        let rightEdge = CGPoint(x: 400, y: 200)
        let bottomEdge = CGPoint(x: 200, y: 400)
        XCTAssertFalse(front.frame.contains(rightEdge), "the old pick really did miss that edge")
        XCTAssertFalse(front.frame.contains(bottomEdge))
        XCTAssertEqual(WindowPickerFilter.topmost(at: rightEdge, in: windows)?.id, 1)
        XCTAssertEqual(WindowPickerFilter.topmost(at: bottomEdge, in: windows)?.id, 1)
    }

    // MARK: Recording start gate (pass 2)

    /// The injected seam: the catalogue starts empty and only fills once
    /// access is granted — exactly the situation that made the old Start
    /// resolve a display id of nil and never begin.
    @MainActor
    func testStartResolvesDisplayOnlyAfterAccessIsGranted() async {
        var order: [String] = []
        var catalog = CaptureSourceCatalog()
        let plan = RecordingStartPlan(
            requestAccess: {
                order.append("access")
                catalog = CaptureSourceCatalog(
                    displays: [CaptureDisplay(id: 7, width: 2560, height: 1440)]
                )
                return true
            },
            resolveDisplay: { preferred in
                order.append("resolve")
                return CaptureSourceSelection.display(in: catalog, preferring: preferred)
                    .map { RecordingDisplayTarget(displayID: $0.id, width: $0.width, height: $0.height) }
            },
            begin: { target, _ in order.append("begin \(target.displayID)") }
        )
        let recorder = ScreenRecorder(startPlan: plan)
        await recorder.start(preferredDisplayID: nil, range: .full)
        XCTAssertEqual(order, ["access", "resolve", "begin 7"])
    }

    @MainActor
    func testStartDeniedNeverTouchesResolution() async {
        var resolved = false
        var began = false
        let plan = RecordingStartPlan(
            requestAccess: { false },
            resolveDisplay: { _ in resolved = true; return nil },
            begin: { _, _ in began = true }
        )
        let recorder = ScreenRecorder(startPlan: plan)
        await recorder.start(preferredDisplayID: 3, range: .full)
        XCTAssertFalse(resolved)
        XCTAssertFalse(began)
        guard case .denied = recorder.state else {
            return XCTFail("Expected denied state, got \(recorder.state)")
        }
    }

    @MainActor
    func testStartFailsHonestlyWhenNoDisplaySurvives() async {
        var began = false
        let plan = RecordingStartPlan(
            requestAccess: { true },
            resolveDisplay: { _ in nil },
            begin: { _, _ in began = true }
        )
        let recorder = ScreenRecorder(startPlan: plan)
        await recorder.start(preferredDisplayID: 9, range: .full)
        XCTAssertFalse(began)
        guard case .failed = recorder.state else {
            return XCTFail("Expected failed state, got \(recorder.state)")
        }
    }

    // MARK: Permission copy

    func testDeniedPermissionMessageIsSpecificAndHonest() {
        XCTAssertTrue(CaptureMessages.denied.contains("Screen Recording permission needed"))
        XCTAssertTrue(CaptureMessages.denied.contains("System Settings"))
        XCTAssertTrue(CaptureMessages.note.contains("only when you start a capture"))
        XCTAssertTrue(ScreenRecorder.capabilityNote.contains("only when you press Start"))
        XCTAssertEqual(CapturePermissionState.denied.rawValue, "denied")
    }

    func testNonFiniteGeometryClockAndTrimInputsFailSafely() {
        XCTAssertEqual(CaptureTime.clock(.nan), "00:00")
        XCTAssertEqual(CaptureTime.clock(.infinity), "00:00")
        XCTAssertEqual(CaptureTime.clock(-.infinity), "00:00")
        XCTAssertNotEqual(CaptureTime.clock(1e20), "00:00")

        XCTAssertEqual(
            CaptureGeometry.pixelSize(forPoints: CGSize(width: CGFloat.infinity, height: 50), scale: 2),
            CGSize(width: 1, height: 1)
        )
        XCTAssertEqual(
            CaptureGeometry.pixelSize(forPoints: CGSize(width: CGFloat.nan, height: 50), scale: 2),
            CGSize(width: 1, height: 1)
        )
        XCTAssertEqual(
            CaptureGeometry.pixelSize(forPoints: CGSize(width: 1e308, height: 10), scale: 10),
            CGSize(width: 1, height: 1)
        )
        XCTAssertEqual(
            CaptureGeometry.pixelRect(
                for: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10),
                bounds: CGRect(x: 0, y: 0, width: 100, height: 100),
                imageSize: CGSize(width: 200, height: 200)
            ),
            .zero
        )
        XCTAssertEqual(MarkupGeometry.pixelationBlockSize(imageSize: CGSize(width: CGFloat.infinity, height: 10)), 2)
        XCTAssertEqual(MarkupGeometry.pixelationBlockSize(imageSize: CGSize(width: CGFloat.nan, height: 10)), 2)
        XCTAssertEqual(MarkupCanvasLayout.fitScale(viewSize: .zero, imageSize: CGSize(width: 100, height: 100)), 1)
        XCTAssertEqual(MarkupCanvasLayout.fitScale(viewSize: CGSize(width: CGFloat.nan, height: 100), imageSize: CGSize(width: 100, height: 100)), 1)

        if case .trimmed(let start, let end) = CaptureStudioView.resolvedTrimRange(startText: " 1.5 ", endText: " 4.0 ") {
            XCTAssertEqual(start, 1.5)
            XCTAssertEqual(end, 4.0)
        } else {
            XCTFail("Expected whitespace-padded valid trim range to parse")
        }
        if case .full = CaptureStudioView.resolvedTrimRange(startText: "-1", endText: "5") {} else {
            XCTFail("Expected negative start trim range to fall back to .full")
        }
        if case .full = CaptureStudioView.resolvedTrimRange(startText: "nan", endText: "5") {} else {
            XCTFail("Expected non-finite trim range to fall back to .full")
        }
    }

    @MainActor
    func testScreenRecorderIgnoresReentrantStartWhileRequesting() async {
        var accessCalls = 0
        var entered: CheckedContinuation<Void, Never>?
        var gate: CheckedContinuation<Bool, Never>?
        let plan = RecordingStartPlan(
            requestAccess: {
                accessCalls += 1
                entered?.resume()
                entered = nil
                return await withCheckedContinuation { continuation in
                    gate = continuation
                }
            },
            resolveDisplay: { _ in nil },
            begin: { _, _ in }
        )
        let recorder = ScreenRecorder(startPlan: plan)
        let started = Task { @MainActor in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                entered = continuation
                Task { @MainActor in
                    await recorder.start(preferredDisplayID: nil, range: .full)
                }
            }
        }
        await started.value
        await recorder.start(preferredDisplayID: nil, range: .full)
        XCTAssertEqual(accessCalls, 1)
        gate?.resume(returning: false)
        while case .requesting = recorder.state {
            await Task.yield()
        }
    }

    @MainActor
    func testCaptureWindowControllersIgnoreStaleCloseAndClearContentOnClose() {
        let studio = CaptureStudioWindowController()
        let dummy = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        let studioWindow = studio.prepare()
        studioWindow.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        studioWindow.orderBack(nil)
        XCTAssertTrue(studioWindow.delegate === studio)
        studio.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: dummy))
        XCTAssertTrue(studio.window === studioWindow, "stale windowWillClose must not clear active studio window")
        studio.close()
        XCTAssertNil(studio.window)
        XCTAssertNil(studioWindow.delegate)
        XCTAssertNil(studioWindow.contentViewController)

        let markup = MarkupEditorWindowController()
        let image = NSImage(cgImage: solidImage(width: 24, height: 24), size: NSSize(width: 24, height: 24))
        let opened = markup.prepare(image: image, suggestedName: "Probe", onSave: { _ in })
        opened.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        opened.orderBack(nil)
        XCTAssertTrue(opened.delegate === markup)
        markup.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: dummy))
        XCTAssertTrue(markup.window === opened, "stale windowWillClose must not clear active markup window")
        markup.close()
        XCTAssertNil(markup.window)
        XCTAssertNil(opened.delegate)
        XCTAssertNil(opened.contentViewController)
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

    /// Reads a CGImage into raw RGBA bytes through a known device-RGB context,
    /// so two renders can be compared byte-for-byte.
    private func rgba(_ image: CGImage) -> [UInt8] {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }
}
