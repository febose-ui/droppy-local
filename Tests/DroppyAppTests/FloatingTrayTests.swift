import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class FloatingTrayTests: XCTestCase {
    func testPackIntoFolderCopiesWithoutOverwritingOrRemovingOriginals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt")
        let b = root.appendingPathComponent("b.txt")
        try "one".write(to: a, atomically: true, encoding: .utf8)
        try "two".write(to: b, atomically: true, encoding: .utf8)

        let packed = try TrayFileActions.packIntoFolder([a, b])
        XCTAssertTrue(FileManager.default.fileExists(atPath: packed.appendingPathComponent("a.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: packed.appendingPathComponent("b.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path), "pack copies; it never moves the original away")
        XCTAssertEqual(try String(contentsOf: packed.appendingPathComponent("a.txt")), "one")
    }

    func testPackCopyDestinationNumbersNameCollisions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("same.txt")
        try "x".write(to: source, atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "old".write(to: folder.appendingPathComponent("same.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(TrayFileActions.uniqueCopyDestination(for: source, in: folder).lastPathComponent, "same 2.txt")
    }

    func testUnzipRejectsASelectionWithoutZipArchives() async {
        do {
            _ = try await TrayFileActions.unzip([URL(fileURLWithPath: "/tmp/plain.txt")])
            XCTFail("non-zip input must not succeed silently")
        } catch {
            guard case TransformError.unsupportedFormat = error else {
                return XCTFail("expected unsupportedFormat, got \(error)")
            }
        }
    }

    func testUnfoldingStartsSmallUnderTheNotch() {
        let notch = NSRect(x: 600, y: 900, width: 220, height: 38)
        let start = BasketPanel.unfoldedStartFrame(notchFrame: notch)
        XCTAssertEqual(start.midX, notch.midX, accuracy: 0.001)
        XCTAssertLessThan(start.width, BasketPanel.fullSize.width)
        XCTAssertLessThan(start.height, BasketPanel.fullSize.height)
        XCTAssertLessThan(start.minY, notch.minY)
    }
}
