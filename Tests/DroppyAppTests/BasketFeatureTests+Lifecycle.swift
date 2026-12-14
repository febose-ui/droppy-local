import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// F1 — Basket mass drag-out and per-slot clear-after-drop.
/// Pure store logic only; the physical drag session is owner-exercised.
@MainActor
extension BasketFeatureTests {
    func testControllerDoesNotCreateHiddenPanelsAtStartup() {
        let controller = BasketController(defaults: TestDefaults.make().defaults)
        XCTAssertEqual(controller.createdPanelCount, 0)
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
        XCTAssertEqual(store.relink(id: item.id, to: source), .notEligible, "protected copies are never silently repointed")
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
        XCTAssertEqual(store.items.map(\.path), [moved.path], "a renamed file can be recovered")
        try FileManager.default.removeItem(at: moved)
        store.prune()
        XCTAssertTrue(store.items.isEmpty, "a deleted unpinned reference still prunes")
        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0")
        XCTAssertTrue(reopened.items.isEmpty)
    }
}
