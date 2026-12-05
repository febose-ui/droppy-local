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

    // MARK: - Pinned missing-file relink

    /// A pinned direct reference moved to another folder survives prune and
    /// reopen as a Missing row, then Locate File's relink repoints it in
    /// place — same id, pin, order, added date and folder membership.
    func testPinnedDirectMissingFileSurvivesPruneAndRelinksInPlace() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("report.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("report.txt")
        let anchor = root.appendingPathComponent("anchor.txt")
        try Data("report".utf8).write(to: original)
        try Data("anchor".utf8).write(to: anchor)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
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

        // A cross-folder move is beyond the automatic parent-directory scan.
        try FileManager.default.moveItem(at: original, to: moved)
        store.prune()
        XCTAssertEqual(store.items.map(\.id), [pinnedID, anchorID], "the pinned row keeps its place")
        XCTAssertEqual(store.items.map(\.path), [original.path, anchor.path])
        XCTAssertTrue(store.items[0].isMissing(), "the row reports itself missing")
        XCTAssertTrue(store.canRelink(store.items[0]))
        XCTAssertEqual(store.massDragURLs().map(\.path), [anchor.path],
                       "the unavailable path is never offered to a drag")

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        XCTAssertEqual(reopened.items.map(\.id), [pinnedID, anchorID], "startup pruning keeps the pinned missing row")
        XCTAssertEqual(reopened.items.map(\.path), [original.path, anchor.path])
        XCTAssertEqual(reopened.massDragURLs().map(\.path), [anchor.path])

        XCTAssertEqual(reopened.relink(id: pinnedID, to: moved), .linked)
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
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        XCTAssertEqual(relinked.items.map(\.id), [pinnedID, anchorID])
        XCTAssertEqual(relinked.items.map(\.path), [moved.path, anchor.path])
        XCTAssertEqual(relinked.items.filter { $0.path == moved.path }.count, 1)
        XCTAssertEqual(relinked.massDragURLs().map(\.path), [moved.path, anchor.path])
    }

    /// Vanished targets, directories, occupied paths, store-owned copy
    /// paths and — because the drop recorded the file's identity — any
    /// file that is not the moved original are all rejected without
    /// touching the row.
    func testRelinkRejectsInvalidTargetsWithoutChangingTheRow() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("original.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("original.txt")
        let other = root.appendingPathComponent("other.txt")
        let absent = root.appendingPathComponent("absent.txt")
        let directory = root.appendingPathComponent("directory", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // A byte-copy of the original: same name and contents, different file.
        let impostor = movedDir.appendingPathComponent("impostor.txt")
        try Data("original".utf8).write(to: original)
        try Data("other".utf8).write(to: other)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: impostor)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([original, other])
        let pinnedID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: pinnedID)
        try FileManager.default.moveItem(at: original, to: moved)
        store.prune()
        let before = store.items

        // prune() sweeps unlisted files out of the copies folder, so the
        // store-owned copy path is created only now, for the refusal check.
        let ownedDirectory = copies.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let ownedCopy = ownedDirectory.appendingPathComponent("owned.txt")
        try FileManager.default.createDirectory(at: ownedDirectory, withIntermediateDirectories: true)
        try Data("owned".utf8).write(to: ownedCopy)

        // Each refusal names its reason; the identity check runs before the
        // duplicate check, so `other` and `impostor` report wrongFile.
        let expected: [(URL, ShelfTrayStore.RelinkResult)] = [
            (absent, .vanished),
            (directory, .notAFile),
            (other, .wrongFile),
            (ownedCopy, .notAFile),
            (impostor, .wrongFile),
        ]
        for (target, reason) in expected {
            XCTAssertEqual(store.relink(id: pinnedID, to: target), reason, "target: \(target.path)")
            XCTAssertEqual(store.items, before)
        }

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        XCTAssertEqual(reopened.items, before, "a rejected selection is never persisted")

        // The real moved file still relinks: identity matches across folders.
        XCTAssertEqual(reopened.relink(id: pinnedID, to: moved), .linked)
        XCTAssertEqual(reopened.items.first { $0.id == pinnedID }?.path, moved.path)
    }

    /// Entries saved before fileID existed cannot verify identity: the
    /// user's explicit pick is accepted, every other guard still applies,
    /// and the identity is filled in so future renames auto-relink.
    func testLegacyMissingEntryRelinksWithoutIdentityAndStaysMissingOnCancel() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("legacy.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("legacy.txt")
        try Data("legacy".utf8).write(to: original)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        // No fileID: the shape of a tray saved before identity tracking.
        defaults.set(try JSONEncoder().encode([
            ShelfTrayStore.Item(path: original.path, pinned: true),
        ]), forKey: key)
        defaults.set("Forever", forKey: ShelfTrayStore.retentionKey)

        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        let item = try XCTUnwrap(store.items.first)
        XCTAssertNil(item.fileID)

        try FileManager.default.moveItem(at: original, to: moved)
        store.prune()
        XCTAssertEqual(store.items.count, 1, "the pinned missing row survives")
        XCTAssertTrue(store.items[0].isMissing())

        // A cancelled picker never reaches relink: the row is untouched.
        XCTAssertEqual(store.items, [item])

        XCTAssertEqual(store.relink(id: item.id, to: moved), .linked)
        XCTAssertEqual(store.items.first?.path, moved.path)
        XCTAssertNotNil(store.items.first?.fileID, "the identity is recorded for next time")

        // And now a wrong-file pick is rejected by that recorded identity.
        let other = root.appendingPathComponent("other.txt")
        try Data("other".utf8).write(to: other)
        // Move out of the recorded parent so the automatic scan can't see it.
        try FileManager.default.moveItem(at: moved, to: root.appendingPathComponent("gone.txt"))
        store.prune()
        XCTAssertTrue(store.items[0].isMissing())
        XCTAssertEqual(store.relink(id: item.id, to: other), .wrongFile,
                       "a different file is rejected once identity is known")
        XCTAssertTrue(store.items[0].isMissing(), "the row stays Missing for a retry or removal")
    }

    // MARK: - Locate File feedback flow

    /// The tile's Locate File path with an injected picker: cancel is
    /// silent, a wrong pick explains itself, and a wrong→correct retry
    /// clears the error and restores the row.
    func testLocateFileFlowCancelWrongThenCorrectRetry() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("flow.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("flow.txt")
        let wrong = root.appendingPathComponent("wrong.txt")
        try Data("flow".utf8).write(to: original)
        try Data("wrong".utf8).write(to: wrong)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([original])
        let item = try XCTUnwrap(store.items.first)
        store.togglePin(id: item.id)
        try FileManager.default.moveItem(at: original, to: moved)
        store.prune()
        let missing = try XCTUnwrap(store.items.first)
        XCTAssertTrue(missing.isMissing())

        // Cancel: silent, and the store is never touched.
        var picks = 0
        let cancelled = TrayRelinkFlow.run(item: missing, in: store) { _ in
            picks += 1
            return nil
        }
        XCTAssertEqual(cancelled, .silent)
        XCTAssertEqual(picks, 1)
        XCTAssertTrue(store.items[0].isMissing(), "cancel leaves the exact row alone")

        // Wrong file: an actionable message, row preserved.
        let refused = TrayRelinkFlow.run(item: missing, in: store) { _ in wrong }
        guard case .message(let wrongText) = refused else {
            return XCTFail("a wrong pick must explain itself, got \(refused)")
        }
        XCTAssertFalse(wrongText.detail.isEmpty)
        XCTAssertTrue(store.items[0].isMissing())
        XCTAssertEqual(store.items[0].id, item.id)

        // Retry with the real file: cleared, row relinked in place.
        let linked = TrayRelinkFlow.run(item: missing, in: store) { _ in moved }
        XCTAssertEqual(linked, .cleared)
        XCTAssertEqual(store.items.first?.path, moved.path)
        XCTAssertFalse(store.items[0].isMissing())
        XCTAssertTrue(store.canRelink(store.items[0]) == false, "a linked row is no longer a relink candidate")
    }

    /// Vanished, directory and wrong-identity picks each get their own
    /// message; every refusal preserves the missing row.
    func testLocateFileFlowDistinctFailureMessages() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("distinct.txt")
        let sibling = root.appendingPathComponent("sibling.txt")
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        try Data("distinct".utf8).write(to: original)
        try Data("sibling".utf8).write(to: sibling)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([original, sibling])
        let pinnedID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: pinnedID)
        // Move the pinned file out of the recorded parent.
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: original, to: movedDir.appendingPathComponent("distinct.txt"))
        store.prune()
        let missing = try XCTUnwrap(store.items.first { $0.id == pinnedID })

        func message(for target: URL) -> String {
            guard case .message(let text) = TrayRelinkFlow.run(item: missing, in: store, pick: { _ in target })
            else { XCTFail("expected a message for \(target.path)"); return "" }
            return text.detail
        }

        // A pick that vanished between choosing and linking.
        let stalePick = root.appendingPathComponent("picked-then-deleted.txt")
        try Data("x".utf8).write(to: stalePick)
        try FileManager.default.removeItem(at: stalePick)
        XCTAssertFalse(message(for: stalePick).isEmpty)

        // A directory is not a file.
        XCTAssertFalse(message(for: folder).isEmpty)

        // The sibling file is a different file: identity rejects it.
        XCTAssertFalse(message(for: sibling).isEmpty)
        XCTAssertTrue(store.items.contains { $0.id == pinnedID && $0.isMissing() },
                      "every refusal preserves the missing row")
    }

    /// Relink is only for pinned direct references: unpinned missing rows
    /// are pruned before anyone can pick, and managed copies never qualify.
    func testRelinkRefusesUnpinnedAndManagedCopyRows() throws {
        let (root, copies) = try makeFolders()
        let file = root.appendingPathComponent("a.txt")
        let target = root.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: file)
        try Data("b".utf8).write(to: target)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"

        // Unpinned missing entry: prune drops it, so there is nothing to relink.
        let unpinned = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0")
        unpinned.add([file])
        let unpinnedID = try XCTUnwrap(unpinned.items.first?.id)
        try FileManager.default.removeItem(at: file)
        unpinned.prune()
        XCTAssertTrue(unpinned.items.isEmpty)
        XCTAssertEqual(unpinned.relink(id: unpinnedID, to: target), .notEligible)

        // A pinned managed copy is not a direct reference either, even
        // while its recorded path is missing.
        let goneCopy = root.appendingPathComponent("gone-copy.txt").path
        let managed = ShelfTrayStore.Item(path: goneCopy, source: file.path, pinned: true)
        defaults.set(try JSONEncoder().encode([managed]), forKey: "basket.slot1.v1")
        defaults.set("Forever", forKey: ShelfTrayStore.retentionKey)
        let managedStore = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                          key: "basket.slot1.v1", copiesFolderName: "BasketCopies1")
        XCTAssertTrue(managed.isMissing())
        XCTAssertFalse(managedStore.canRelink(managed))
    }

    // MARK: - Path replacement

    /// The original moves away and a *different* file takes its old path.
    /// Path existence alone would call the row healthy and hand the
    /// impostor to open/drag; with a recorded identity the row reports
    /// Missing, stays out of batch drags, refuses the impostor pick, and
    /// Locate File reconnects the real file — which then opens its own
    /// bytes after reopen.
    func testPinnedFileReplacedAtOldPathIsMissingUntilRelinked() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("swap.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("swap.txt")
        try Data("real-bytes".utf8).write(to: original)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([original])
        let itemID = try XCTUnwrap(store.items.first?.id)
        let added = try XCTUnwrap(store.items.first?.added)
        store.togglePin(id: itemID)

        // The original leaves, and an impostor with different bytes takes
        // the recorded path before the next prune/reopen.
        try FileManager.default.moveItem(at: original, to: moved)
        try Data("impostor-bytes".utf8).write(to: original)
        store.prune()

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        let row = try XCTUnwrap(reopened.items.first { $0.id == itemID },
                                "the pinned row survives the replacement")
        XCTAssertEqual(row.path, original.path, "the row keeps its recorded path until Locate File")
        XCTAssertEqual(row.added, added)
        XCTAssertTrue(row.pinned == true)
        XCTAssertTrue(row.isMissing(), "a same-path impostor is not this file")
        XCTAssertTrue(reopened.canRelink(row))
        XCTAssertTrue(reopened.massDragURLs().isEmpty,
                      "the impostor is never offered to a batch drag")

        // Picking the impostor itself is refused with feedback; the row
        // is byte-for-byte intact.
        let before = reopened.items
        guard case .message = TrayRelinkFlow.run(item: row, in: reopened, pick: { _ in original })
        else { return XCTFail("the impostor pick must explain itself") }
        XCTAssertEqual(reopened.items, before)

        // The real file relinks; after reopen it opens its own bytes.
        XCTAssertEqual(TrayRelinkFlow.run(item: row, in: reopened, pick: { _ in moved }), .cleared)
        let relinked = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        let linked = try XCTUnwrap(relinked.items.first { $0.id == itemID })
        XCTAssertEqual(linked.path, moved.path)
        XCTAssertEqual(try Data(contentsOf: linked.url), Data("real-bytes".utf8))
        XCTAssertFalse(linked.isMissing())
        XCTAssertEqual(try Data(contentsOf: original), Data("impostor-bytes".utf8),
                       "the impostor file itself is never touched")
        XCTAssertEqual(relinked.massDragURLs().map(\.path), [moved.path])
    }

    /// Same-directory auto-follow still works when an impostor sits on the
    /// recorded path: the parent scan matches identity, so the renamed
    /// original is claimed and the impostor is not.
    func testPinnedFileRenamedInPlaceWithImpostorAtOldPathAutoFollows() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("keep.txt")
        let renamed = root.appendingPathComponent("keep-renamed.txt")
        try Data("real".utf8).write(to: original)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0")
        store.add([original])
        let itemID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: itemID)

        try FileManager.default.moveItem(at: original, to: renamed)
        try Data("impostor".utf8).write(to: original)
        store.prune()

        let row = try XCTUnwrap(store.items.first { $0.id == itemID })
        XCTAssertEqual(row.path, renamed.path, "identity finds the rename beside the impostor")
        XCTAssertFalse(row.isMissing())
        XCTAssertEqual(try Data(contentsOf: row.url), Data("real".utf8))
    }

    /// The stricter check covers every direct reference with a recorded
    /// identity. Where the original can't be found again, both rows stay,
    /// marked missing: a launch can't tell a replacement from a safe-saved
    /// edit, so it never removes a row for that, and retention still applies.
    /// The replacements on disk are untouched. Legacy entries (no recorded
    /// identity) keep plain path-existence semantics.
    func testPathReplacementCheckCoversIdentifiedDirectReferences() throws {
        let (root, copies) = try makeFolders()
        let pinnedFile = root.appendingPathComponent("pinned.txt")
        let looseFile = root.appendingPathComponent("loose.txt")
        try Data("pinned".utf8).write(to: pinnedFile)
        try Data("loose".utf8).write(to: looseFile)
        let defaults = TestDefaults.make().defaults
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([pinnedFile, looseFile])
        let pinnedID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: pinnedID)

        // Move both originals away and replace both paths.
        let away = root.appendingPathComponent("Away", isDirectory: true)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: pinnedFile, to: away.appendingPathComponent("pinned.txt"))
        try FileManager.default.moveItem(at: looseFile, to: away.appendingPathComponent("loose.txt"))
        try Data("new".utf8).write(to: pinnedFile)
        try Data("new".utf8).write(to: looseFile)
        store.prune()

        let pinned = try XCTUnwrap(store.items.first { $0.id == pinnedID })
        XCTAssertTrue(pinned.isMissing(), "the pinned row is verified by identity")
        XCTAssertEqual(store.items.count, 2, "neither row is removed for it")
        let loose = try XCTUnwrap(store.items.first { $0.id != pinnedID })
        XCTAssertTrue(loose.isMissing(), "the unpinned row is verified too")
        XCTAssertEqual(try Data(contentsOf: looseFile), Data("new".utf8), "its replacement is left alone")

        // A legacy row (no recorded identity) is likewise unchanged.
        let legacy = ShelfTrayStore.Item(path: looseFile.path)
        XCTAssertFalse(legacy.isMissing())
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
