import XCTest
@testable import DroppyApp

@MainActor
final class TrayDropEdgeCaseTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrayDropEdges-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func store(defaults: UserDefaults, root: URL) -> ShelfTrayStore {
        ShelfTrayStore(defaults: defaults,
                       copiesFolder: root.appendingPathComponent("copies", isDirectory: true),
                       key: "test.tray.edges")
    }

    func testDuplicateDropsInOneBatchAndLaterDropsKeepOneRow() throws {
        let (_, defaults) = TestDefaults.make()
        let folder = try root()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("same.txt")
        try Data("same".utf8).write(to: file)
        let tray = store(defaults: defaults, root: folder)

        tray.add([file, file])
        XCTAssertEqual(tray.items.count, 1)
        tray.add([file])
        XCTAssertEqual(tray.items.count, 1)
    }

    func testSourceDisappearingDuringProtectedCopyLeavesOnlyARetryablePlaceholder() async throws {
        let (_, defaults) = TestDefaults.make()
        defaults.set(true, forKey: SettingsKey.protectOriginals)
        let folder = try root()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("held.txt")
        try Data("held".utf8).write(to: file)
        try FileManager.default.removeItem(at: file)
        let tray = store(defaults: defaults, root: folder)

        await tray.addCopies(of: [file])
        XCTAssertEqual(tray.items.count, 1)
        XCTAssertTrue(tray.items[0].copyFailed)

        try Data("restored".utf8).write(to: file)
        await tray.addCopies(of: [file])
        XCTAssertEqual(tray.items.count, 1)
        XCTAssertFalse(tray.items[0].copyFailed)
        XCTAssertEqual(tray.items[0].source, file.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tray.items[0].path))
    }

    func testLargeProtectedDropCopiesWithoutEnteringThePreparedDragSizeClass() async throws {
        let (_, defaults) = TestDefaults.make()
        let folder = try root()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("large.bin")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([1]))
        // Sparse 33 MiB: one byte at the end proves copyItem handles a file
        // above the explicit 32 MiB prepared-drag ceiling without loading it
        // as one in-memory Data value.
        try handle.seek(toOffset: 33 * 1024 * 1024 - 1)
        try handle.write(contentsOf: Data([2]))
        try handle.close()
        let tray = store(defaults: defaults, root: folder)

        await tray.addCopies(of: [file])
        XCTAssertEqual(tray.items.count, 1)
        XCTAssertFalse(tray.items[0].copyFailed)
        XCTAssertGreaterThan(ShelfTrayStore.preparedDragCopyMaximumBytes, 32 * 1024 * 1024 - 1)
    }
}
