import AppKit
import XCTest
@testable import DroppyApp

/// Files moved to another folder in Finder are followed through the entry's
/// bookmark — at launch and at the moment an action needs the file — while
/// the recorded identity still has the last word. Temporary folders and
/// throwaway preference domains only.
@MainActor
final class TrayMoveRecoveryTests: XCTestCase {
    private var roots: [URL] = []

    override func tearDown() {
        roots.forEach { try? FileManager.default.removeItem(at: $0) }
        roots = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    /// A pinned file moved to another folder comes back on the next launch
    /// as the same entry: same id, still pinned, new path, not missing.
    func testPinnedFileMovedElsewhereIsFollowedAtLaunch() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let id = try XCTUnwrap(tray.items.first?.id)
        tray.togglePin(id: id)
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)

        let reopened = fx.store()
        let row = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(row.id, id)
        XCTAssertTrue(row.pinned)
        XCTAssertEqual(row.path, fx.moved.path)
        XCTAssertFalse(row.isMissing())
        XCTAssertFalse(reopened.canRelink(row), "nothing left to locate")
    }

    /// The Basket is open when Finder moves the file: Share goes ahead with
    /// the new path, once, with no Locate File step, and the new path is
    /// saved.
    func testShareFollowsAMoveWithoutLocateFile() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let id = try XCTUnwrap(tray.items.first?.id)
        tray.togglePin(id: id)
        let menuSnapshot = try XCTUnwrap(tray.items.first)
        let (window, anchor) = offscreenAnchor(for: id)
        defer { window.close() }

        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        var presented: [URL] = []
        let outcome = TrayShare.share(item: menuSnapshot, in: tray, anchor: anchor) { url, _ in presented.append(url) }
        XCTAssertEqual(outcome, .presented)
        XCTAssertEqual(presented.map(\.path), [fx.moved.path])
        XCTAssertEqual(fx.store().items.first?.path, fx.moved.path, "the followed path is saved")
    }

    /// Quick Look and drag go through the same resolver and follow the move.
    func testQuickLookAndDragFollowAMove() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let item = try XCTUnwrap(tray.items.first)
        let view = TrayDragSource.SourceView()
        view.url = fx.original
        view.urlProvider = { TrayShare.verifiedURL(for: item, in: tray).map { [$0] } ?? [] }

        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        XCTAssertEqual(view.actionURLs().map(\.path), [fx.moved.path])
        XCTAssertEqual(TrayShare.verifiedURL(for: item, in: tray)?.path, fx.moved.path)
    }

    /// Moving a file to the Trash is a decision, not a move to follow: a
    /// pinned entry stays missing with Locate File offered, an unpinned one
    /// leaves as before.
    func testTrashedFileIsNeverReclaimed() throws {
        let fx = try fixture()
        let trash = fx.root.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let loose = fx.root.appendingPathComponent("loose.txt")
        try Data("loose".utf8).write(to: loose)

        let tray = fx.store()
        tray.add([fx.original, loose])
        let pinnedID = try XCTUnwrap(tray.items.first { $0.path == fx.original.path }?.id)
        tray.togglePin(id: pinnedID)
        try FileManager.default.moveItem(at: fx.original, to: trash.appendingPathComponent("move-me.txt"))
        try FileManager.default.moveItem(at: loose, to: trash.appendingPathComponent("loose.txt"))

        let reopened = fx.store()
        XCTAssertEqual(reopened.items.map(\.id), [pinnedID], "the unpinned entry leaves; the pinned one stays")
        let row = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(row.path, fx.original.path, "never repointed into the Trash")
        XCTAssertTrue(row.isMissing())
        XCTAssertTrue(reopened.canRelink(row))
        XCTAssertEqual(TrayShare.resolve(row, in: reopened), .failure(.missing(canRelink: true)))
    }

    /// The moved file is then deleted and a different file takes its new
    /// name, while another different file appears at the old path. Neither
    /// is this entry: nothing is followed and the pinned row stays missing.
    func testImpostorsAtOldAndNewPathsAreRefused() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let id = try XCTUnwrap(tray.items.first?.id)
        tray.togglePin(id: id)
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try FileManager.default.removeItem(at: fx.moved)
        try Data("new-name-impostor".utf8).write(to: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        XCTAssertFalse(tray.recoverMovedFile(id: id))
        let reopened = fx.store()
        let row = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(row.path, fx.original.path)
        XCTAssertTrue(row.isMissing(), "a replacement is never this entry")
        XCTAssertNil(TrayShare.verifiedURL(for: row, in: reopened))
    }

    /// An entry saved before bookmarks gets one at launch from its verified
    /// file, and a later move is then followed.
    func testOlderEntryIsBackfilledAndThenFollowsAMove() throws {
        let fx = try fixture()
        let old = fx.store(followsMoves: false)
        old.add([fx.original])
        let id = try XCTUnwrap(old.items.first?.id)
        XCTAssertNil(old.items.first?.bookmark)

        let upgraded = fx.store()
        XCTAssertNotNil(upgraded.items.first?.bookmark, "backfilled from the verified file")
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)

        let later = fx.store()
        XCTAssertEqual(later.items.map(\.id), [id])
        XCTAssertEqual(later.items.first?.path, fx.moved.path)
    }

    /// Backfill never bookmarks a replacement: a pinned older entry whose
    /// path now holds a different file keeps no bookmark and stays missing.
    func testBackfillNeverBookmarksAReplacement() throws {
        let fx = try fixture()
        let old = fx.store(followsMoves: false)
        old.add([fx.original])
        let id = try XCTUnwrap(old.items.first?.id)
        old.togglePin(id: id)
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try Data("impostor".utf8).write(to: fx.original)

        let upgraded = fx.store()
        let row = try XCTUnwrap(upgraded.items.first)
        XCTAssertNil(row.bookmark)
        XCTAssertTrue(row.isMissing())
        XCTAssertEqual(row.path, fx.original.path)
    }

    // MARK: - Fixtures

    private struct Fixture {
        let root: URL
        let original: URL
        let moved: URL
        let copies: URL
        let defaults: UserDefaults

        @MainActor func store(followsMoves: Bool = true) -> ShelfTrayStore {
            ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: "basket.slot0.v1",
                           copiesFolderName: "BasketCopies0",
                           makeBookmark: followsMoves ? ShelfTrayStore.bookmark(for:) : { _ in nil })
        }
    }

    private func fixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrayMove-\(UUID().uuidString)", isDirectory: true)
        roots.append(root)
        let copies = root.appendingPathComponent("copies", isDirectory: true)
        let elsewhere = root.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let original = root.appendingPathComponent("move-me.txt")
        try Data("move-me".utf8).write(to: original)
        return Fixture(root: root, original: original, moved: elsewhere.appendingPathComponent("move-me.txt"),
                       copies: copies, defaults: TestDefaults.make().defaults)
    }

    /// Ordered-in, transparent, far off screen and ignoring the mouse, so
    /// anchor checks are real while nothing appears or takes input.
    private func offscreenAnchor(for id: UUID) -> (NSWindow, TrayDragSource.SourceView) {
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 80, height: 80),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        let view = TrayDragSource.SourceView(frame: NSRect(x: 0, y: 0, width: 72, height: 78))
        view.representedItemID = id
        window.contentView?.addSubview(view)
        window.orderFrontRegardless()
        return (window, view)
    }
}
