import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class FilePreviewTests: XCTestCase {
    func testPreviewAcceptsExistingFilesAndFoldersAndRejectsMissingOrRemoteURLs() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("example.txt")
        let data = Data("preview fixture".utf8)
        try data.write(to: file)
        XCTAssertEqual(try FilePreviewWindow.validatedURL(file), file)
        XCTAssertEqual(try FilePreviewWindow.validatedURL(folder), folder)
        XCTAssertThrowsError(try FilePreviewWindow.validatedURL(URL(string: "https://example.com")!))
        XCTAssertThrowsError(try FilePreviewWindow.validatedURL(folder.appendingPathComponent("missing")))
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testDragSurfaceIsKeyboardAndAccessibilityFocusableWithoutStartingADrag() {
        let view = TrayDragSource.SourceView()
        XCTAssertTrue(view.acceptsFirstResponder)
        XCTAssertTrue(view.needsPanelToBecomeKey)
        XCTAssertFalse(view.accessibilityPerformPress(), "No URL must not open a preview")
        XCTAssertEqual(TrayDragSource.activeDrags, 0)
    }

    /// A tile's click check is the inclusive `pointerHolds`: `bounds.contains`
    /// skips the rect's right column and top row (max-X/max-Y edges), so a
    /// release landing exactly there silently did nothing.
    func testTileClickCountsReleasesOnTheRightAndTopEdges() {
        let bounds = NSRect(x: 0, y: 0, width: 96, height: 60)
        let edges = [
            NSPoint(x: 96, y: 30),   // right edge column
            NSPoint(x: 48, y: 60),   // top edge row
            NSPoint(x: 96, y: 60),   // top-right corner
            NSPoint(x: 96, y: 0)     // bottom-right corner
        ]
        for point in edges {
            XCTAssertFalse(bounds.contains(point),
                           "fixture must sit on an edge `contains` misses: \(point)")
            XCTAssertTrue(TrayDragSource.SourceView.isClick(in: bounds, at: point),
                          "\(point) is on the tile and must count as a click")
        }
        XCTAssertTrue(TrayDragSource.SourceView.isClick(in: bounds, at: NSPoint(x: 0, y: 0)))
        XCTAssertTrue(TrayDragSource.SourceView.isClick(in: bounds, at: NSPoint(x: 48, y: 0)))
        XCTAssertFalse(TrayDragSource.SourceView.isClick(in: bounds, at: NSPoint(x: 96.1, y: 30)))
        XCTAssertFalse(TrayDragSource.SourceView.isClick(in: bounds, at: NSPoint(x: 48, y: 60.1)))
        XCTAssertFalse(TrayDragSource.SourceView.isClick(in: bounds, at: NSPoint(x: -0.1, y: 30)))
    }
}
