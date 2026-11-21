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

    private func seedFloatingTray(_ defaults: UserDefaults, with url: URL) throws {
        defaults.set(true, forKey: ShelfTrayStore.traySyncKey)
        let data = try JSONEncoder().encode([ShelfTrayStore.Item(path: url.path, pinned: true)])
        defaults.set(data, forKey: ShelfTrayStore.floatingTrayKey)
    }

    func testSyncedRemovalAndUnpinSurviveTheNextLaunch() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, defaults) = TestDefaults.make()
        let kept = try file("kept.txt", in: root)
        try seedFloatingTray(defaults, with: try file("gone.txt", in: root))

        let tray = store(defaults, root: root)
        tray.add([kept])
        let synced = try XCTUnwrap(tray.items.first { $0.name == "gone.txt" })
        tray.remove(synced)

        let reopened = store(defaults, root: root)
        XCTAssertEqual(reopened.items.map(\.name), ["kept.txt"], "the union must not restore a removed file")

        try seedFloatingTray(defaults, with: kept)
        let pinned = store(defaults, root: root)
        let item = try XCTUnwrap(pinned.items.first)
        XCTAssertTrue(item.pinned)
        pinned.togglePin(id: item.id)
        XCTAssertEqual(store(defaults, root: root).items.map(\.pinned), [false])
    }

    func testBasketSlotsDoNotJoinTheFloatingTraySync() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, defaults) = TestDefaults.make()
        try seedFloatingTray(defaults, with: try file("tray.txt", in: root))

        XCTAssertTrue(store(defaults, root: root, key: "basket.slot0.v1").items.isEmpty)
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
}
