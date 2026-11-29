import AppKit
import XCTest
@testable import DroppyApp

/// F1 — Basket mass drag-out and per-slot clear-after-drop.
/// Pure store logic only; the physical drag session is owner-exercised.
@MainActor
final class BasketFeatureTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Per-slot flag

    func testControllerDoesNotCreateHiddenPanelsAtStartup() {
        let controller = BasketController(defaults: TestDefaults.make().defaults)
        XCTAssertEqual(controller.createdPanelCount, 0)
    }

    func testClearAfterDropDefaultsOffAndRoundTripsPerSlot() throws {
        let (_, copies) = try makeFolders()
        let slot0 = "basket.slot0.v1"
        let slot1 = "basket.slot1.v1"
        let defaults = TestDefaults.make().defaults

        let first = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: slot0, copiesFolderName: "BasketCopies0")
        let other = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: slot1, copiesFolderName: "BasketCopies1")
        XCTAssertFalse(first.clearAfterDrop)
        XCTAssertFalse(other.clearAfterDrop)

        first.clearAfterDrop = true
        XCTAssertTrue(first.clearAfterDrop)
        XCTAssertFalse(other.clearAfterDrop, "the flag belongs to one slot, not the basket as a whole")

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: slot0, copiesFolderName: "BasketCopies0")
        XCTAssertTrue(reopened.clearAfterDrop, "the flag survives a reload")
        let otherReopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: slot1, copiesFolderName: "BasketCopies1")
        XCTAssertFalse(otherReopened.clearAfterDrop)
    }

    // MARK: - Clear on deliver

    func testClearAfterDropClearsOnCopyAndMoveButNotCancelOrGeneric() throws {
        let (root, copies) = try makeFolders()
        let file = root.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        defaults.set(try JSONEncoder().encode([ShelfTrayStore.Item(path: file.path)]), forKey: key)
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: key, copiesFolderName: "BasketCopies0")

        // Off by default: even a real delivery leaves the files alone.
        store.clearAfterDelivery([.copy])
        XCTAssertEqual(store.items.count, 1)

        store.clearAfterDrop = true
        store.clearAfterDelivery([])
        XCTAssertEqual(store.items.count, 1, "a cancelled drag (operation none) keeps everything")
        store.clearAfterDelivery([.generic])
        XCTAssertEqual(store.items.count, 1, "an unspecified generic drop keeps everything")
        store.clearAfterDelivery([.link])
        XCTAssertEqual(store.items.count, 1, "a link keeps everything")

        store.clearAfterDelivery([.copy])
        XCTAssertTrue(store.items.isEmpty, "a delivered copy clears the slot")

        store.add([file])
        XCTAssertEqual(store.items.count, 1)
        store.clearAfterDelivery([.move])
        XCTAssertTrue(store.items.isEmpty, "a delivered move clears the slot")
    }

    func testDeliveryClearsSlotOnlyForCopyOrMove() {
        XCTAssertTrue(ShelfTrayStore.deliveryClearsSlot([.copy]))
        XCTAssertTrue(ShelfTrayStore.deliveryClearsSlot([.move]))
        XCTAssertFalse(ShelfTrayStore.deliveryClearsSlot([]))
        XCTAssertFalse(ShelfTrayStore.deliveryClearsSlot([.generic]))
        XCTAssertFalse(ShelfTrayStore.deliveryClearsSlot([.link]))
    }

    // MARK: - Mass drag URL assembly

    func testMassDragURLsAreDistinctExistingNonFailedAndStable() throws {
        let (root, copies) = try makeFolders()
        let a = root.appendingPathComponent("a.txt")
        let b = root.appendingPathComponent("b.txt")
        let c = root.appendingPathComponent("c.txt")
        let gone = root.appendingPathComponent("gone.txt")
        for file in [a, b, c] { try Data("x".utf8).write(to: file) }

        let defaults = TestDefaults.make().defaults
        let items = [
            ShelfTrayStore.Item(path: a.path),
            ShelfTrayStore.Item(path: b.path, copyFailed: true),
            ShelfTrayStore.Item(path: gone.path),
            ShelfTrayStore.Item(path: a.path), // duplicate path
            ShelfTrayStore.Item(path: c.path),
        ]
        defaults.set(try JSONEncoder().encode(items), forKey: "shelf.tray.v1")
        defaults.set("Forever", forKey: ShelfTrayStore.retentionKey)
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies)

        let urls = store.massDragURLs { FileManager.default.fileExists(atPath: $0) }
        XCTAssertEqual(urls.map(\.path), [a.path, c.path], "failed, missing and duplicate tiles are left out in order")

        let withoutC = store.massDragURLs { $0 != c.path && FileManager.default.fileExists(atPath: $0) }
        XCTAssertEqual(withoutC.map(\.path), [a.path], "the existence probe is honoured")
    }

    /// A private copy must survive clearing after delivery — the drag
    /// destination may still be reading it; the next launch's orphan sweep
    /// reclaims it instead (PR #29).
    func testClearAfterDeliveryKeepsPrivateCopiesForTheReader() async throws {
        let (root, copies) = try makeFolders()
        let file = root.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.protectOriginals)

        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: "basket.slot0.v1", copiesFolderName: "BasketCopies0")
        await store.addCopies(of: [file])
        let item = try XCTUnwrap(store.items.first)
        XCTAssertNotNil(item.source, "a protected drop stores the private copy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))

        store.clearAfterDrop = true
        store.clearAfterDelivery([.copy])
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path),
                      "the destination may still be reading the delivered copy")
    }

    // MARK: - Helpers

    private func makeFolders() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copies = root.appendingPathComponent("copies", isDirectory: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (root, copies)
    }
}
