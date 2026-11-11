import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class GapSafetyTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testTrayRemovalRejectsForgedPersistedPathAndSymlinkDirectory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copies = folder.appendingPathComponent("copies")
        let unrelated = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let file = unrelated.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: file)
        let link = copies.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: unrelated)
        XCTAssertNil(ShelfTrayStore.ownedCopyDirectory(for: file, in: copies))
        XCTAssertNil(ShelfTrayStore.ownedCopyDirectory(for: link.appendingPathComponent("keep.txt"), in: copies))
        let defaults = TestDefaults.make().defaults
        let forged = ShelfTrayStore.Item(path: file.path, source: "original")
        defaults.set(try JSONEncoder().encode([forged]), forKey: "shelf.tray.v1")
        let tray = ShelfTrayStore(defaults: defaults, copiesFolder: copies)
        tray.clear()
        // Awaiting addCopies also waits for the startup sweep.
        await tray.addCopies(of: [])
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
    }

    func testRepeatedURLsInOneDropProduceOneItemAndOnePrivateCopy() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("source.txt")
        try Data("fixture".utf8).write(to: file)
        let copies = folder.appendingPathComponent("copies")
        let tray = ShelfTrayStore(defaults: TestDefaults.make().defaults, copiesFolder: copies)
        tray.add([file, file])
        XCTAssertEqual(tray.items.count, 1)
        tray.clear()
        await tray.addCopies(of: [file, file])
        XCTAssertEqual(tray.items.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copies.path).count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testSettingsNullIsRejectedWithoutPartiallyApplyingValidKeys() throws {
        let defaults = TestDefaults.make().defaults
        defaults.set("old", forKey: "settings.test")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for json in [#"{"settings.test":"new","settings.bad":null}"#,
                     #"{"settings.test":"new","settings.bad":[{"nested":null}]}"#] {
            try Data(json.utf8).write(to: file)
            XCTAssertThrowsError(try SettingsTransfer.importSettings(from: file, defaults: defaults))
            XCTAssertEqual(defaults.string(forKey: "settings.test"), "old")
            XCTAssertNil(defaults.object(forKey: "settings.bad"))
        }
        try Data(#"{"settings.test":"new","settings.list":[true,1,"x"],"personal":"ignored"}"#.utf8).write(to: file)
        try SettingsTransfer.importSettings(from: file, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: "settings.test"), "new")
        XCTAssertNil(defaults.object(forKey: "personal"))
    }
}
