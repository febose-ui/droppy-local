import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class BasketAuditTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    /// A protected copy can fail after the drop (the source is removed, becomes
    /// unreadable, or the disk fills). Before the fix `copyFiles` dropped that
    /// URL from its result and no tile appeared: the file silently vanished.
    func testFailedProtectedCopyKeepsAPerFileFailureTileAndPersists() async throws {
        let (folder, copies) = try makeFolders()
        let good = folder.appendingPathComponent("good.txt")
        try Data("good".utf8).write(to: good)
        let missing = folder.appendingPathComponent("gone.txt")
        let defaults = TestDefaults.make().defaults
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies)

        await store.addCopies(of: [good, missing])

        XCTAssertEqual(store.items.count, 2)
        let failed = try XCTUnwrap(store.items.first { $0.copyFailed })
        XCTAssertEqual(failed.path, missing.path)
        XCTAssertNil(failed.source, "a failed copy has no private copy to delete")
        let copied = try XCTUnwrap(store.items.first { !$0.copyFailed })
        XCTAssertEqual(copied.source, good.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.path))

        let saved = try XCTUnwrap(defaults.data(forKey: "shelf.tray.v1"))
        let decoded = try JSONDecoder().decode([ShelfTrayStore.Item].self, from: saved)
        XCTAssertEqual(decoded.filter(\.copyFailed).map(\.path), [missing.path])
    }

    /// The failure tile must not lock the source out for good: once the file is
    /// back, dropping it again retries the copy and replaces the placeholder.
    func testRedroppingAFailedSourceReplacesTheFailureTile() async throws {
        let (folder, copies) = try makeFolders()
        let source = folder.appendingPathComponent("source.txt")
        let store = ShelfTrayStore(defaults: TestDefaults.make().defaults, copiesFolder: copies)

        await store.addCopies(of: [source])
        XCTAssertEqual(store.items.count, 1)
        XCTAssertTrue(store.items[0].copyFailed)

        try Data("back".utf8).write(to: source)
        await store.addCopies(of: [source])

        XCTAssertEqual(store.items.count, 1, "the old failure tile is replaced")
        let item = store.items[0]
        XCTAssertFalse(item.copyFailed)
        XCTAssertEqual(item.source, source.path)
        XCTAssertEqual(try Data(contentsOf: item.url), Data("back".utf8))
    }

    /// Old saved trays predate `copyFailed`. They must still load so upgrading
    /// does not empty the basket.
    func testSavedTrayItemWithoutFailureFlagStillLoads() async throws {
        let (folder, copies) = try makeFolders()
        let file = folder.appendingPathComponent("old.txt")
        try Data("old".utf8).write(to: file)
        let defaults = TestDefaults.make().defaults
        let legacy = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","path":"\(file.path)","added":0}]
        """
        defaults.set(Data(legacy.utf8), forKey: "shelf.tray.v1")
        defaults.set("Forever", forKey: ShelfTrayStore.retentionKey)

        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies)

        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items[0].path, file.path)
        XCTAssertNil(store.items[0].source)
        XCTAssertFalse(store.items[0].copyFailed)
    }

    /// Converter's "never overwrites" rule also covers Finder-style `(2)`
    /// names already sitting beside its own `name 2` numbering.
    func testConverterSkipsFinderStyleNumberedNamesWithoutOverwriting() throws {
        let (folder, _) = try makeFolders()
        let source = folder.appendingPathComponent("out.jpg")
        try writePNG(at: source)
        for name in ["out.png", "out (2).png", "out 2.png"] {
            try Data("keep".utf8).write(to: folder.appendingPathComponent(name))
        }

        var settings = FileConverter.Settings()
        settings.format = .png
        let output = try FileConverter.convertImage(source, settings: settings)

        XCTAssertEqual(output.lastPathComponent, "out 3.png")
        for name in ["out.png", "out (2).png", "out 2.png"] {
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), Data("keep".utf8))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    /// Multi-file drops hand URLs to the action in drop order even when one
    /// provider fails and the rest complete out of order.
    func testOrderedDropLoadsSkipAFailedProviderWithoutReshufflingTheRest() async {
        var pending: [(Int, (URL?) -> Void)] = []
        var delivered: [URL]?
        let done = expectation(description: "drop loaded")
        DropLoads.urls(count: 3, start: { index, finish in
            pending.append((index, finish))
        }, completion: { urls in
            delivered = urls
            done.fulfill()
        })
        for (index, finish) in pending.reversed() {
            finish(index == 1 ? nil : URL(fileURLWithPath: "/drop/\(index).txt"))
        }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(delivered, [URL(fileURLWithPath: "/drop/0.txt"), URL(fileURLWithPath: "/drop/2.txt")])
    }

    private func makeFolders() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copies = root.appendingPathComponent("copies", isDirectory: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (root, copies)
    }

    private func writePNG(at url: URL) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png: Data = try XCTUnwrap(rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]))
        try png.write(to: url)
    }
}
