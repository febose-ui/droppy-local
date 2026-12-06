import AppKit
import XCTest
@testable import DroppyApp

/// Pure checks for the tray upgrades. Everything uses temporary paths and a
/// throwaway preference domain; the lead does the live drag/render check.
@MainActor
final class TrayUpgradeTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Fixtures

    private func tempRoot(_ label: String = "TrayUpgrade") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func file(_ name: String, in folder: URL, contents: String = "data") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func directory(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func store(_ defaults: UserDefaults, root: URL, key: String = "shelf.tray.v1") -> ShelfTrayStore {
        ShelfTrayStore(defaults: defaults,
                       copiesFolder: root.appendingPathComponent("copies-\(key)", isDirectory: true),
                       key: key)
    }

    // MARK: - Backward compatibility

    func testLegacyTrayJSONLoadsWithNewFieldsDefaulted() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try file("old.txt", in: root)
        let legacy = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","path":"\(old.path)","added":0}]
        """
        let data = Data(legacy.utf8)

        let decoded = try JSONDecoder().decode([ShelfTrayStore.Item].self, from: data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].id, UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        XCTAssertFalse(decoded[0].pinned)
        XCTAssertNil(decoded[0].folderID)

        defaults.set(data, forKey: "shelf.tray.v1")
        defaults.set("Forever", forKey: ShelfTrayStore.retentionKey)
        let tray = store(defaults, root: root)
        XCTAssertEqual(tray.items.map(\.path), [old.path])
        XCTAssertFalse(tray.items[0].pinned)
        XCTAssertNil(tray.items[0].folderID)
    }

    // MARK: - Pinning

    func testPinnedItemsSurvivePruneWithTheirPrivateCopies() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let copies = try directory("copies", in: root)

        func protectedCopy(_ name: String) throws -> (copy: URL, source: URL) {
            let source = try file("source-\(name)", in: root)
            let dir = copies.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appendingPathComponent(name)
            try Data(name.utf8).write(to: copy)
            return (copy, source)
        }

        let pinned = try protectedCopy("pinned.txt")
        let plain = try protectedCopy("plain.txt")
        defaults.set("1 hour", forKey: ShelfTrayStore.retentionKey)
        defaults.set(try JSONEncoder().encode([
            ShelfTrayStore.Item(path: pinned.copy.path, added: .distantPast, source: pinned.source.path, pinned: true),
            ShelfTrayStore.Item(path: plain.copy.path, added: .distantPast, source: plain.source.path),
        ]), forKey: "shelf.tray.v1")

        let tray = ShelfTrayStore(defaults: defaults, copiesFolder: copies)

        XCTAssertEqual(tray.items.map(\.path), [pinned.copy.path], "only the pinned item outlives retention")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pinned.copy.path), "its private copy is kept too")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.copy.path), "an expired copy is swept")

        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies)
        XCTAssertEqual(reopened.items.count, 1)
        XCTAssertTrue(reopened.items[0].pinned, "the pin survives a reload")

        tray.togglePin(id: try XCTUnwrap(tray.items.first?.id))
        XCTAssertFalse(tray.items[0].pinned)
    }

    // MARK: - Folders

    func testFolderGroupingGathersDistinctPaths() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try file("a.txt", in: root)
        let b = try file("b.txt", in: root)
        let folder = ShelfTrayStore.newFolder(name: "Work", path: "/tmp/work")
        let items = [
            ShelfTrayStore.Item(path: a.path, pinned: true, folderID: folder.id),
            ShelfTrayStore.Item(path: a.path, folderID: folder.id),   // duplicate path
            ShelfTrayStore.Item(path: b.path, folderID: folder.id),
            ShelfTrayStore.Item(path: b.path),                        // same path, no folder
        ]

        XCTAssertEqual(ShelfTrayStore.members(inFolder: folder.id, from: items).map(\.path), [a.path, b.path])
        var gathered: [ShelfTrayStore.Item] = []
        ShelfTrayStore.gather(ids: [folder.id], from: items, into: &gathered)
        XCTAssertEqual(gathered.map(\.path), [a.path, b.path])
        XCTAssertTrue(gathered[0].pinned, "the pin travels with the item")

        var folders = [folder, ShelfTrayStore.newFolder(name: "Elsewhere", path: "/tmp/other")]
        var mutable = items
        let removed = ShelfTrayStore.removeFolder(folder.id, folders: &folders, from: &mutable)
        XCTAssertEqual(removed.map(\.path), [a.path, b.path])
        XCTAssertEqual(folders.map(\.name), ["Elsewhere"])
        XCTAssertTrue(mutable.allSatisfy { $0.folderID == nil })
    }

    func testItemsInsidePinnedFolderSurvivePrune() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pinnedDir = try directory("Pinned", in: root)
        let otherDir = try directory("Other", in: root)
        let inside = try file("inside.txt", in: pinnedDir)
        let outside = try file("outside.txt", in: otherDir)

        defaults.set("1 hour", forKey: ShelfTrayStore.retentionKey)
        defaults.set(try JSONEncoder().encode([
            ShelfTrayStore.Item(path: inside.path, added: .distantPast),
            ShelfTrayStore.Item(path: outside.path, added: .distantPast),
        ]), forKey: "shelf.tray.v1")
        defaults.set(try JSONEncoder().encode([pinnedDir.path]),
                     forKey: ShelfTrayStore.pinnedFoldersKey(forStore: "shelf.tray.v1"))

        let tray = store(defaults, root: root)
        XCTAssertEqual(tray.items.map(\.path), [inside.path])
        XCTAssertTrue(tray.isUnderPinnedFolder(inside.path))
        XCTAssertFalse(tray.isUnderPinnedFolder(outside.path))

        tray.togglePinnedFolder(pinnedDir.path)
        XCTAssertTrue(tray.pinnedFolders.isEmpty)
        tray.prune()
        XCTAssertTrue(tray.items.isEmpty, "without the pin, retention applies again")
    }

    func testDroppingFolderRegistersPinnedFolderAndSettledFiles() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let dropped = try directory("Dropped", in: root)
        let good = try file("good.txt", in: dropped)
        _ = try file("half.pdf.crdownload", in: dropped)
        _ = try file("~$lock.docx", in: dropped)
        let nested = try directory("Nested", in: dropped)
        _ = try file("nested.txt", in: nested)

        let tray = store(defaults, root: root)
        tray.add([dropped])

        XCTAssertEqual(tray.items.map(\.path), [good.path], "only settled top-level files are listed")
        XCTAssertEqual(tray.folders.map(\.name), ["Dropped"])
        XCTAssertEqual(tray.pinnedFolders, [dropped.standardizedFileURL.path])
        let item = try XCTUnwrap(tray.items.first)
        XCTAssertTrue(item.pinned)
        XCTAssertEqual(item.folderID, tray.folders[0].id)
        XCTAssertEqual(tray.items(inFolder: tray.folders[0].id).map(\.path), [good.path])
    }

    // MARK: - Optional floating-tray sync

    func testSyncUnionKeepsDistinctPathsAndPins() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try file("a.txt", in: root)
        let b = try file("b.txt", in: root)
        let c = try file("c.txt", in: root)

        let main = [
            ShelfTrayStore.Item(path: a.path, pinned: true),
            ShelfTrayStore.Item(path: b.path),
        ]
        let floating = [
            ShelfTrayStore.Item(path: a.path),
            ShelfTrayStore.Item(path: c.path, pinned: true),
            ShelfTrayStore.Item(path: b.path),
        ]
        let merged = ShelfTrayStore.union(main, floating)
        XCTAssertEqual(merged.map(\.path), [a.path, b.path, c.path])
        XCTAssertTrue(merged[0].pinned, "a pin on either side is kept")
        XCTAssertTrue(merged[2].pinned)
        XCTAssertEqual(ShelfTrayStore.union(main, floating, limit: 1).count, 1, "the union is bounded")

        // A protected copy and its original are one file, in either order.
        let copy = ShelfTrayStore.Item(path: "/copies/uuid/c.txt", source: c.path)
        let direct = ShelfTrayStore.Item(path: c.path)
        XCTAssertEqual(ShelfTrayStore.union([copy], [direct]).count, 1)
        XCTAssertEqual(ShelfTrayStore.union([direct], [copy]).count, 1)

        XCTAssertEqual(ShelfTrayStore.unionPaths(["/a", "/b"], ["/b", "/c"]), ["/a", "/b", "/c"])
    }

    // MARK: - Tracked folder destinations

    func testDownloadSuffixFilterIsPreserved() {
        XCTAssertFalse(TrackedFolders.isSettled("report.pdf.crdownload"))
        XCTAssertFalse(TrackedFolders.isSettled("report.pdf.download"))
        XCTAssertFalse(TrackedFolders.isSettled("report.pdf.part"))
        XCTAssertFalse(TrackedFolders.isSettled("notes.CRDOWNLOAD"))
        XCTAssertFalse(TrackedFolders.isSettled("~$Plan.docx"))
        XCTAssertTrue(TrackedFolders.isSettled("report.pdf"))
        XCTAssertTrue(TrackedFolders.isSettled("notes.txt"))
    }

    func testTrackedFoldersCanFeedTheTrayWhenEnabled() async throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let watched = try directory("Watched", in: root)
        defaults.set(true, forKey: "settings.general.trackedFolders")
        defaults.set(watched.path, forKey: SettingsKey.trackedFolderList)
        defaults.set(true, forKey: TrackedFolders.trayDestinationKey)

        var clips: [URL] = []
        var trayFiles: [URL] = []
        let watcher = TrackedFolders(defaults: defaults, onTrayFiles: { trayFiles += $0 }, onFiles: { clips += $0 })
        defer { watcher.stop() }
        watcher.applySettings()
        for _ in 0..<200 where watcher.watchedPaths.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(watcher.watchedPaths, [watched.path])

        let partial = try file("movie.mp4.part", in: watched)
        let done = try file("movie.mp4", in: watched)
        for _ in 0..<200 where !clips.contains(done) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(clips, [done])
        XCTAssertEqual(trayFiles, [done], "the same settled files reach the tray when enabled")
        XCTAssertFalse(trayFiles.contains(partial))
    }

    // MARK: - Folders

    /// Folder sections come first and keep store order inside each group; an
    /// item whose folderID names a folder that no longer exists renders loose.
    func testFolderGroupingPutsFoldersFirstThenLoose() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let group = try directory("Docs", in: root)
        let a = try file("a.txt", in: group)
        let b = try file("b.txt", in: group)
        let loose = try file("loose.txt", in: root)

        let folder = ShelfTrayStore.newFolder(name: "Docs", path: group.path)
        let items = [
            ShelfTrayStore.Item(path: a.path, folderID: folder.id),
            ShelfTrayStore.Item(path: loose.path),
            ShelfTrayStore.Item(path: b.path, folderID: folder.id),
            ShelfTrayStore.Item(path: "/gone.txt", folderID: "folder-missing"),
        ]
        let sections = TrayFolderGrouping.sections(folders: [folder], items: items)
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].folder?.id, folder.id)
        XCTAssertEqual(sections[0].items.map(\.path), [a.path, b.path])
        XCTAssertNil(sections[1].folder)
        XCTAssertEqual(sections[1].items.map(\.path), [loose.path, "/gone.txt"],
                       "an orphaned folderID renders loose")
    }

    /// Files dropped onto a folder header join that group — and survive a
    /// reload — while a target that vanished beforehand leaves them loose.
    func testAddIntoFolderGroupsMembersAndSurvivesReload() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let group = try directory("Docs", in: root)
        try file("inner.txt", in: group)
        let extra = try file("extra.txt", in: root)
        let stray = try file("stray.txt", in: root)

        let store = self.store(defaults, root: root)
        store.add([group])
        let folderID = try XCTUnwrap(store.folders.first?.id)
        store.add([extra], intoFolder: folderID)
        XCTAssertTrue(store.items(inFolder: folderID).map(\.path).contains(extra.path))
        XCTAssertTrue(store.items.allSatisfy { $0.folderID == folderID || $0.folderID == nil })

        let reopened = self.store(defaults, root: root)
        XCTAssertEqual(reopened.folders.first?.id, folderID)
        XCTAssertEqual(reopened.items(inFolder: folderID).map(\.path),
                       store.items(inFolder: folderID).map(\.path))

        reopened.add([stray], intoFolder: "folder-gone")
        XCTAssertNil(reopened.items.first { $0.path == stray.path }?.folderID,
                     "dropping into a removed folder lands the file loose")
    }

    /// A directory dropped onto a folder header stays its own folder rather
    /// than nesting inside the target.
    func testDirectoryDroppedIntoFolderStaysItsOwnFolder() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outer = try directory("Outer", in: root)
        let nested = try directory("Inner", in: root)
        try file("o.txt", in: outer)
        try file("i.txt", in: nested)

        let store = self.store(defaults, root: root)
        store.add([outer])
        let outerID = try XCTUnwrap(store.folders.first?.id)
        store.add([nested], intoFolder: outerID)
        XCTAssertEqual(store.folders.count, 2, "a directory becomes its own folder, never a nested member")
        XCTAssertFalse(store.items(inFolder: outerID).map(\.path).contains(nested.path))
    }

    // MARK: - Rename relinking

    /// A Finder rename keeps the file's volume+ID identity. The entry must
    /// follow the file through prune — same id, pin and folder — instead of
    /// being dropped as missing (upstream Dec 2: "Fixed File Tray renames").
    func testRenamedFileIsRelinkedOnPrune() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try file("before.txt", in: root)

        let tray = store(defaults, root: root)
        tray.add([original])
        let item = try XCTUnwrap(tray.items.first)
        XCTAssertNotNil(item.fileID, "a drop records the file's identity")
        tray.togglePin(id: item.id)

        let renamed = root.appendingPathComponent("after.txt")
        try FileManager.default.moveItem(at: original, to: renamed)
        tray.prune()

        XCTAssertEqual(tray.items.count, 1, "the rename must not drop the entry")
        XCTAssertEqual(tray.items[0].id, item.id)
        XCTAssertEqual(tray.items[0].path, renamed.path)
        XCTAssertEqual(tray.items[0].name, "after.txt")
        XCTAssertTrue(tray.items[0].pinned, "the pin survives the relink")

        let reopened = store(defaults, root: root)
        XCTAssertEqual(reopened.items.map(\.path), [renamed.path], "the new path is what gets saved")
    }

    /// A file moved to another folder is followed through its bookmark and
    /// keeps its entry; an entry saved before bookmarks keeps the old
    /// boundary — the parent scan can't see the move, so it is pruned.
    /// Either way the file itself is untouched.
    func testMovedFileIsFollowedByBookmarkButNotWithoutOne() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try file("move-me.txt", in: root)
        let elsewhere = try directory("Elsewhere", in: root)
        let moved = elsewhere.appendingPathComponent("move-me.txt")

        let tray = store(defaults, root: root)
        tray.add([original])
        let id = try XCTUnwrap(tray.items.first?.id)
        try FileManager.default.moveItem(at: original, to: moved)
        tray.prune()
        XCTAssertEqual(tray.items.map(\.id), [id], "the same entry, not a new one")
        XCTAssertEqual(tray.items.first?.path, moved.path)

        let (_, oldDefaults) = TestDefaults.make()
        let legacyOriginal = try file("old-entry.txt", in: root)
        let legacyMoved = elsewhere.appendingPathComponent("old-entry.txt")
        let legacy = ShelfTrayStore(defaults: oldDefaults,
                                    copiesFolder: root.appendingPathComponent("copies-legacy", isDirectory: true),
                                    key: "shelf.tray.v1", moveTracker: .none)
        legacy.add([legacyOriginal])
        try FileManager.default.moveItem(at: legacyOriginal, to: legacyMoved)
        legacy.prune()
        XCTAssertTrue(legacy.items.isEmpty, "without a bookmark a moved file is not found by a same-directory scan")
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyMoved.path), "the file itself is untouched")
    }

    /// Two entries never collapse onto one path: a candidate another entry
    /// already records is never claimed.
    func testRelocatedPathSkipsAnOccupiedCandidate() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try file("occupied.txt", in: root)
        let fileID = try XCTUnwrap(ShelfTrayStore.fileIdentifier(for: original))
        let renamed = root.appendingPathComponent("occupied-renamed.txt")
        try FileManager.default.moveItem(at: original, to: renamed)

        let item = ShelfTrayStore.Item(path: original.path, fileID: fileID)
        XCTAssertEqual(ShelfTrayStore.relocatedPath(for: item, occupiedPaths: []), renamed.path)
        XCTAssertNil(ShelfTrayStore.relocatedPath(for: item, occupiedPaths: [renamed.path]),
                     "a path another entry holds is never claimed")
    }

    /// A pinned managed copy is not a direct reference: when its private
    /// copy file is gone the entry still leaves on prune.
    func testPinnedManagedCopyLeavesOnceItsFileIsGone() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try file("source.txt", in: root)
        let copyDir = try directory("TrayCopies", in: root)
        let goneCopy = copyDir.appendingPathComponent("gone-copy.txt")

        defaults.set(try JSONEncoder().encode([
            ShelfTrayStore.Item(path: goneCopy.path, source: source.path, pinned: true),
        ]), forKey: "shelf.tray.v1")
        defaults.set("Forever", forKey: ShelfTrayStore.retentionKey)

        let tray = self.store(defaults, root: root)
        XCTAssertTrue(tray.items.isEmpty,
                      "a managed copy is never kept as a missing direct reference")
    }
    func testPinnedDirectItemStaysOnceItsFileIsGone() throws {
        let (_, defaults) = TestDefaults.make()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = try file("keep.txt", in: root)

        let store = self.store(defaults, root: root)
        store.add([kept])
        let item = try XCTUnwrap(store.items.first)
        store.togglePin(id: item.id)
        XCTAssertTrue(store.items.first?.pinned == true)

        try FileManager.default.removeItem(at: kept)
        store.prune()
        XCTAssertEqual(store.items.map(\.id), [item.id], "a pinned direct reference stays recoverable")
        XCTAssertEqual(store.items.first?.path, kept.path)
    }

}
