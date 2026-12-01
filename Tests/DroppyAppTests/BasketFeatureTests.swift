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

    func testPinnedDirectMissingFileSurvivesPruneAndRelinksInPlace() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("report.txt")
        let moved = root.appendingPathComponent("report-renamed.txt")
        let anchor = root.appendingPathComponent("anchor.txt")
        try Data("report".utf8).write(to: original)
        try Data("anchor".utf8).write(to: anchor)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0")
        let group = root.appendingPathComponent("Group", isDirectory: true)
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)

        store.add([group])
        let folderID = try XCTUnwrap(store.folders.first?.id)
        store.add([original, anchor], intoFolder: folderID)
        XCTAssertEqual(store.items.map(\.path), [original.path, anchor.path])
        XCTAssertEqual(store.items.first?.folderID, folderID)
        let pinnedID = try XCTUnwrap(store.items.first?.id)
        let anchorID = try XCTUnwrap(store.items.last?.id)
        let added = try XCTUnwrap(store.items.first?.added)
        store.togglePin(id: pinnedID)
        XCTAssertTrue(store.items.first?.pinned == true)

        try FileManager.default.moveItem(at: original, to: moved)
        store.prune()
        XCTAssertEqual(store.items.map(\.id), [pinnedID, anchorID], "the pinned row keeps its place")
        XCTAssertEqual(store.items.map(\.path), [original.path, anchor.path])
        XCTAssertEqual(store.items.first?.added, added)
        XCTAssertEqual(store.massDragURLs().map(\.path), [anchor.path],
                       "the unavailable path is never offered to a drag")

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0")
        XCTAssertEqual(reopened.items.map(\.id), [pinnedID, anchorID], "startup pruning keeps the pinned missing row")
        XCTAssertEqual(reopened.items.map(\.path), [original.path, anchor.path])
        XCTAssertEqual(reopened.massDragURLs().map(\.path), [anchor.path])

        XCTAssertTrue(reopened.relink(id: pinnedID, to: moved))
        XCTAssertEqual(reopened.items.count, 2)
        XCTAssertEqual(reopened.items.map(\.id), [pinnedID, anchorID], "relinking updates in place")
        XCTAssertEqual(reopened.items.map(\.path), [moved.path, anchor.path])
        XCTAssertEqual(reopened.items.first?.added, added)
        XCTAssertTrue(reopened.items.first?.pinned == true)
        XCTAssertEqual(reopened.items.first?.folderID, folderID)
        XCTAssertNil(reopened.items.first?.source)
        XCTAssertEqual(reopened.items.filter { $0.path == moved.path }.count, 1,
                       "exactly one row carries the new valid URL")
        XCTAssertEqual(try Data(contentsOf: moved), Data("report".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copies.path), [],
                       "relinking never makes or removes a private copy")

        let relinked = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0")
        XCTAssertEqual(relinked.items.map(\.id), [pinnedID, anchorID])
        XCTAssertEqual(relinked.items.map(\.path), [moved.path, anchor.path])
        XCTAssertEqual(relinked.items.filter { $0.path == moved.path }.count, 1)
        XCTAssertEqual(relinked.massDragURLs().map(\.path), [moved.path, anchor.path])
    }

    func testRelinkRejectsInvalidTargetsWithoutChangingTheRow() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("original.txt")
        let moved = root.appendingPathComponent("moved.txt")
        let other = root.appendingPathComponent("other.txt")
        let absent = root.appendingPathComponent("absent.txt")
        let directory = root.appendingPathComponent("directory", isDirectory: true)
        let ownedDirectory = copies.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let ownedCopy = ownedDirectory.appendingPathComponent("owned.txt")
        try Data("original".utf8).write(to: original)
        try Data("other".utf8).write(to: other)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ownedDirectory, withIntermediateDirectories: true)
        try Data("owned".utf8).write(to: ownedCopy)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0")
        store.add([original, other])
        let pinnedID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: pinnedID)
        try FileManager.default.moveItem(at: original, to: moved)
        store.prune()
        let before = store.items

        for target in [absent, directory, other, ownedCopy] {
            XCTAssertFalse(store.relink(id: pinnedID, to: target), "target must be rejected: \(target.path)")
            XCTAssertEqual(store.items, before)
        }

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0")
        XCTAssertEqual(reopened.items, before, "a rejected selection is never persisted")
    }

    func testPinnedProtectedCopyIsNotRelinkedAndStillPrunesWhenMissing() throws {
        let (root, copies) = try makeFolders()
        let source = root.appendingPathComponent("source.txt")
        let ownedDirectory = copies.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = ownedDirectory.appendingPathComponent("source.txt")
        try Data("source".utf8).write(to: source)
        try FileManager.default.createDirectory(at: ownedDirectory, withIntermediateDirectories: true)
        try Data("copy".utf8).write(to: copy)
        let item = ShelfTrayStore.Item(path: copy.path, source: source.path, pinned: true)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        defaults.set(try JSONEncoder().encode([item]), forKey: key)
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0")
        XCTAssertEqual(store.items, [item])

        try FileManager.default.removeItem(at: copy)
        XCTAssertFalse(store.relink(id: item.id, to: source), "protected copies are never silently repointed")
        XCTAssertEqual(store.items, [item])

        store.prune()
        XCTAssertTrue(store.items.isEmpty, "missing protected copies keep the old pruning behavior")
    }

    func testUnpinnedMissingFileStillPrunesOnReopen() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("plain.txt")
        let moved = root.appendingPathComponent("plain-renamed.txt")
        try Data("plain".utf8).write(to: original)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0")
        store.add([original])
        try FileManager.default.moveItem(at: original, to: moved)

        store.prune()
        XCTAssertTrue(store.items.isEmpty)
        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0")
        XCTAssertTrue(reopened.items.isEmpty)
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
