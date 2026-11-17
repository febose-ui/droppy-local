import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class ClipboardFileGroupTests: XCTestCase {
    override func tearDown() { TestDefaults.removeAll(); super.tearDown() }

    private func fixture() throws -> (URL, [URL]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = [folder.appendingPathComponent("first.txt"), folder.appendingPathComponent("second.txt")]
        for url in urls { try Data(url.lastPathComponent.utf8).write(to: url) }
        return (folder, urls)
    }

    func testCapturePersistsAndRecopiesEveryFileWithoutChangingOriginals() async throws {
        let (folder, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)
        board.clearContents(); XCTAssertTrue(board.writeObjects(urls as [NSURL]))
        service.checkPasteboard()
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.pendingCaptures, 0)
        let item = try XCTUnwrap(service.items.first)
        XCTAssertEqual(item.fileURLs, urls)
        XCTAssertEqual(item.previewText, "2 files")
        service.searchQuery = "second.txt"
        XCTAssertEqual(service.filteredItems.map(\.id), [item.id])
        let restored = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board)
        XCTAssertEqual(restored.items.first?.fileURLs, urls)
        restored.copyToClipboard(item)
        XCTAssertEqual(board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], urls)
        XCTAssertEqual(restored.items.first?.fileURLs, urls, "touching the clip must preserve the group")
        for url in urls { XCTAssertEqual(try Data(contentsOf: url), Data(url.lastPathComponent.utf8)) }
        XCTAssertTrue(ClipboardSync.shareable(restored.items).isEmpty, "file groups must not enter text sync")
    }

    func testGroupsSharingTheFirstFileDoNotDeduplicateEachOther() {
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        let first = ClipboardItem(type: .files, text: "/fixture/a", filePaths: ["/fixture/a", "/fixture/b"])
        let second = ClipboardItem(type: .files, text: "/fixture/a", filePaths: ["/fixture/a", "/fixture/c"])
        service.recordCapture(first)
        service.recordCapture(second)
        XCTAssertEqual(service.items.count, 2)
        service.recordCapture(first)
        XCTAssertEqual(service.items.count, 2)
        service.removeItem(first)
        XCTAssertEqual(service.items.map(\.filePaths), [second.filePaths])
    }

    func testMissingGroupMemberLeavesNamedClipboardUntouched() throws {
        let (folder, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let group = ClipboardItem(type: .files, text: urls[0].path, filePaths: urls.map(\.path))
        try FileManager.default.removeItem(at: urls[1])
        XCTAssertTrue(service.isMissing(group))
        board.clearContents(); board.setString("keep fixture", forType: .string)
        service.copyToClipboard(group)
        XCTAssertEqual(board.string(forType: .string), "keep fixture")
    }

    func testLegacyFileEntryDecodesWithoutGroupAndNativeDragIncludesAllItems() throws {
        let item = ClipboardItem(type: .files, text: "/fixture/a")
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(ClipboardItem.self, from: data)
        XCTAssertNil(decoded.filePaths)
        XCTAssertEqual(decoded.fileURLs, [URL(fileURLWithPath: "/fixture/a")])
        let urls = [URL(fileURLWithPath: "/fixture/a"), URL(fileURLWithPath: "/fixture/b")]
        let dragging = TrayDragSource.SourceView.draggingItems(urls: urls, bounds: .init(x: 0, y: 0, width: 100, height: 100), image: NSImage(size: .init(width: 44, height: 44)))
        XCTAssertEqual(dragging.compactMap { ($0.item as? NSURL).map { $0 as URL } }, urls)
        XCTAssertEqual(TrayDragSource.activeDrags, 0, "building drag items must not start a drag")
    }

    /// Fails before the fix: a repeated path used to stay in the group and copy/drag twice.
    func testRepeatedPathsInOneGroupCollapseAndSingleRemainderIsAFile() {
        let a = "/fixture/a", b = "/fixture/b"
        let group = ClipboardItem(type: .files, text: a, filePaths: [a, b, a])
        XCTAssertEqual(group.filePaths, [a, b])
        XCTAssertEqual(group.fileURLs.map(\.path), [a, b])
        XCTAssertEqual(group.previewText, "2 files")

        let single = ClipboardItem(type: .files, text: a, filePaths: [a, a])
        XCTAssertNil(single.filePaths, "one distinct file is not a group")
        XCTAssertEqual(single.fileURLs.map(\.path), [a])
        XCTAssertEqual(single.previewText, "a")
    }

    /// Fails before the fix: a drag built from a repeated path started two items for one file.
    func testDraggingRepeatedPathStartsOneItemPerFile() {
        let a = URL(fileURLWithPath: "/fixture/a"), b = URL(fileURLWithPath: "/fixture/b")
        let items = TrayDragSource.SourceView.draggingItems(urls: [a, b, a], bounds: .init(x: 0, y: 0, width: 100, height: 100), image: NSImage(size: .init(width: 44, height: 44)))
        XCTAssertEqual(items.compactMap { ($0.item as? NSURL).map { $0 as URL } }, [a, b])
    }

    /// Fails before the fix: dropping a file that was already pinned replaced it with an unpinned copy.
    func testDroppingAnAlreadyPinnedFileKeepsItsPinAndFavorite() throws {
        let (folder, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        service.addFiles([urls[0], urls[1]])
        let pinned = try XCTUnwrap(service.items.first { $0.text == urls[0].path })
        service.togglePin(pinned)
        service.toggleStar(pinned)
        service.addFiles([urls[0]])
        XCTAssertEqual(service.items.count, 2, "a repeat drop must not duplicate the clip")
        let kept = try XCTUnwrap(service.items.first)
        XCTAssertEqual(kept.text, urls[0].path)
        XCTAssertTrue(kept.isPinned)
        XCTAssertTrue(kept.isStarred)
    }

    /// Guards the main-thread rule: classifying a file must not depend on reading it.
    /// The file here does not exist; the image type comes from its name alone.
    func testDroppedFileIsClassifiedByNameWithoutReadingIt() {
        let missing = URL(fileURLWithPath: "/fixture/not-on-disk-\(UUID().uuidString).png")
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        service.addFiles([missing])
        XCTAssertEqual(service.items.first?.type, .images)
        XCTAssertEqual(service.items.first?.text, missing.path)
    }

    /// Guard: an entry saved before file groups existed (no filePaths key) still loads.
    func testSavedEntryWithoutGroupFieldsLoadsAsSingleFile() throws {
        let defaults = TestDefaults.make().defaults
        let legacy = #"[{"id":"6F1C3F0E-0000-4000-8000-000000000001","type":"files","text":"/fixture/old.txt","detail":"Copied file","date":700000000,"isStarred":true,"isPinned":false}]"#
        defaults.set(Data(legacy.utf8), forKey: "droppy.clipboard.v1")
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        let item = try XCTUnwrap(service.items.first)
        XCTAssertNil(item.filePaths)
        XCTAssertEqual(item.fileURLs.map(\.path), ["/fixture/old.txt"])
        XCTAssertTrue(item.isStarred)
        XCTAssertEqual(item.previewText, "old.txt")
    }

    /// Guard: pinning and removing one group never touches a neighbouring clip.
    func testPinnedGroupSurvivesRemovalOfAnotherClip() {
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: TestDefaults.pasteboard())
        let group = ClipboardItem(type: .files, text: "/fixture/a", filePaths: ["/fixture/a", "/fixture/b"])
        let other = ClipboardItem(type: .all, text: "neighbour")
        service.recordCapture(group)
        service.recordCapture(other)
        service.togglePin(group)
        service.removeItem(other)
        XCTAssertEqual(service.items.map(\.id), [group.id])
        XCTAssertTrue(service.items[0].isPinned)
        XCTAssertEqual(service.items[0].fileURLs.count, 2)
    }
}
