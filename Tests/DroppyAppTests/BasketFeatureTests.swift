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

    // MARK: - Floating tray sync

    /// With sync off, publish is a no-op and writes nothing (PR #35).
    func testPublishFloatingTrayWritesNothingWhenSyncIsOff() throws {
        let (root, copies) = try makeFolders()
        let file = root.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        let defaults = TestDefaults.make().defaults

        let slot = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                  key: "basket.slot0.v1", copiesFolderName: "BasketCopies0")
        slot.add([file])
        XCTAssertFalse(ShelfTrayStore.publishFloatingTray(from: [slot], in: defaults))
        XCTAssertNil(defaults.data(forKey: ShelfTrayStore.floatingTrayKey))
    }

    /// With sync on, the slot stores publish their union to the floating keys
    /// and the main tray loads it on open (PR #35 + the missing producer).
    func testPublishFloatingTrayUnionsSlotsIntoTheMainTray() throws {
        let (root, copies) = try makeFolders()
        let a = root.appendingPathComponent("a.txt")
        let b = root.appendingPathComponent("b.txt")
        for file in [a, b] { try Data("x".utf8).write(to: file) }
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ShelfTrayStore.traySyncKey)

        let slot0 = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: "basket.slot0.v1", copiesFolderName: "BasketCopies0")
        let slot1 = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: "basket.slot1.v1", copiesFolderName: "BasketCopies1")
        slot0.add([a])
        slot1.add([b])
        XCTAssertTrue(ShelfTrayStore.publishFloatingTray(from: [slot0, slot1], in: defaults))

        let main = ShelfTrayStore(defaults: defaults, copiesFolder: copies)
        XCTAssertEqual(Set(main.items.map(\.path)), [a.path, b.path],
                       "the island tray loads the union the basket published")
    }

    /// The per-slot persist hook fires on mutations so BasketController can
    /// republish after every change.
    func testSlotPersistHookFiresOnMutation() throws {
        let (root, copies) = try makeFolders()
        let file = root.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        let defaults = TestDefaults.make().defaults
        var fires = 0
        let slot = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                  key: "basket.slot0.v1", copiesFolderName: "BasketCopies0")
        slot.onPersistedChange = { fires += 1 }
        slot.add([file])
        XCTAssertGreaterThan(fires, 0)
        let item = try XCTUnwrap(slot.items.first)
        slot.remove(item)
        XCTAssertGreaterThan(fires, 1)
    }

    /// A basket slot never unions floating data into itself — only the main
    /// tray participates in sync (PR #35).
    func testBasketSlotsDoNotJoinTheFloatingTraySync() throws {
        let (root, copies) = try makeFolders()
        let file = root.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ShelfTrayStore.traySyncKey)
        defaults.set(try JSONEncoder().encode([ShelfTrayStore.Item(path: file.path)]),
                     forKey: ShelfTrayStore.floatingTrayKey)

        let slot = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                  key: "basket.slot0.v1", copiesFolderName: "BasketCopies0")
        XCTAssertTrue(slot.items.isEmpty, "a slot stores only its own files")
        let main = ShelfTrayStore(defaults: defaults, copiesFolder: copies)
        XCTAssertEqual(main.items.map(\.path), [file.path])
    }

    /// With sync on, removing or unpinning in the main tray rewrites the
    /// floating keys so a stale basket entry cannot resurrect it (PR #35).
    func testSyncedRemovalAndUnpinSurviveTheNextLoad() throws {
        let (root, copies) = try makeFolders()
        let file = root.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: ShelfTrayStore.traySyncKey)
        defaults.set(try JSONEncoder().encode([ShelfTrayStore.Item(path: file.path)]),
                     forKey: ShelfTrayStore.floatingTrayKey)

        let main = ShelfTrayStore(defaults: defaults, copiesFolder: copies)
        let item = try XCTUnwrap(main.items.first)
        main.remove(item)
        XCTAssertNil(defaults.data(forKey: ShelfTrayStore.floatingTrayKey)
            .flatMap { try? JSONDecoder().decode([ShelfTrayStore.Item].self, from: $0) }?.first,
            "the removal mirrors into the floating key, not just the main key")

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies)
        XCTAssertTrue(reopened.items.isEmpty, "a removed entry does not resurrect from floating data")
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
