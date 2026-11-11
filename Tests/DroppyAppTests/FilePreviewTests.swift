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
}
