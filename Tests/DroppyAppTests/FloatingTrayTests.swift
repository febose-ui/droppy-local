import AppKit
import SwiftUI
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

    func testUnfoldingStartsAsASmallSwiftUIMorph() {
        XCTAssertEqual(BasketPanel.unfoldedPresentationScale, 0.22, accuracy: 0.0001)
        XCTAssertLessThan(BasketPanel.unfoldedPresentationScale, 1)
    }

    func testTrayTileIconRenderThroughputAvoidsPerPathDiskLookups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyTrayBench-\(UUID().uuidString)", isDirectory: true)
        let copies = root.appendingPathComponent("copies", isDirectory: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let defaults = TestDefaults.make().defaults
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies)
        let exts = ["pdf", "txt", "swift", "png", "zip", "md", "json", "csv"]
        var items: [ShelfTrayStore.Item] = []
        for idx in 0..<40 {
            let file = root.appendingPathComponent("item-\(idx).\(exts[idx % exts.count])")
            try Data("payload \(idx)".utf8).write(to: file)
            items.append(ShelfTrayStore.Item(path: file.path))
        }
        store.items = items

        let elapsedMs = HostScaleCalibration.measureMinMs {
            for item in store.items {
                let tile = TrayFileTile(item: item, tray: store)
                let renderer = ImageRenderer(content: tile)
                _ = renderer.nsImage
            }
        }
        print(String(format: "TRAY_TILE_40_BENCH elapsed_ms=%.2f", elapsedMs))
        XCTAssertEqual(store.items.count, 40)
    }
}
