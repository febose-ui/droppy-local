import AppKit
import QuickLookUI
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

    /// Observed on this Mac: a bookmark resolves by path first, so once a
    /// different file sits at the old path it returns that impostor, and
    /// the moved original was never found. The recorded inode finds it.
    /// At launch and at action time the entry follows the original — same
    /// id, pin and order — Quick Look's URL is the original's bytes, and
    /// Share presents it exactly once.
    func testMoveWithAnImpostorAtTheOldPathFollowsTheOriginal() throws {
        let fx = try fixture()
        let second = fx.root.appendingPathComponent("second.txt")
        try Data("second".utf8).write(to: second)
        let tray = fx.store()
        tray.add([fx.original, second])
        let ids = tray.items.map(\.id)
        let id = try XCTUnwrap(tray.items.first { $0.path == fx.original.path }?.id)
        tray.togglePin(id: id)
        let menuSnapshot = try XCTUnwrap(tray.items.first { $0.id == id })
        let (window, anchor) = offscreenAnchor(for: id)
        defer { window.close() }

        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        // Action time, Basket still open.
        let quickLook = try XCTUnwrap(TrayShare.verifiedURL(for: menuSnapshot, in: tray))
        XCTAssertEqual(quickLook.resolvingSymlinksInPath().path, fx.moved.resolvingSymlinksInPath().path)
        XCTAssertEqual(try Data(contentsOf: try FilePreviewWindow.validatedURL(quickLook)), Data("move-me".utf8),
                       "Quick Look gets the original's bytes, not the impostor's")
        var presented: [URL] = []
        XCTAssertEqual(TrayShare.share(item: menuSnapshot, in: tray, anchor: anchor) { url, _ in presented.append(url) },
                       .presented)
        XCTAssertEqual(presented.map { $0.resolvingSymlinksInPath().path }, [fx.moved.resolvingSymlinksInPath().path])

        // Relaunch: same entries, order and pin.
        let reopened = fx.store()
        XCTAssertEqual(reopened.items.map(\.id), ids)
        let row = try XCTUnwrap(reopened.items.first { $0.id == id })
        XCTAssertTrue(row.pinned)
        XCTAssertFalse(row.isMissing())
        XCTAssertEqual(row.url.resolvingSymlinksInPath().path, fx.moved.resolvingSymlinksInPath().path)
        XCTAssertEqual(try Data(contentsOf: fx.original), Data("old-path-impostor".utf8), "the impostor is left alone")
    }

    /// The same impostor case found at launch, with no action in between.
    func testImpostorCaseIsFollowedAtLaunchToo() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let id = try XCTUnwrap(tray.items.first?.id)
        tray.togglePin(id: id)
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        let row = try XCTUnwrap(fx.store().items.first)
        XCTAssertEqual(row.id, id)
        XCTAssertEqual(row.url.resolvingSymlinksInPath().path, fx.moved.resolvingSymlinksInPath().path)
        XCTAssertFalse(row.isMissing())
    }

    // MARK: - Unpinned direct references with a recorded identity

    /// An unpinned file moved on the same volume with a different file left
    /// at its old path. Quick Look, drag and Share must all get the moved
    /// original, never the replacement; a normal unpinned file beside it is
    /// untouched. The entry stays unpinned and in place across a relaunch.
    func testUnpinnedMoveWithAnImpostorFollowsTheOriginalForEveryAction() throws {
        let fx = try fixture()
        let control = fx.root.appendingPathComponent("control.txt")
        try Data("control".utf8).write(to: control)
        let tray = fx.store()
        tray.add([fx.original, control])
        let ids = tray.items.map(\.id)
        let item = try XCTUnwrap(tray.items.first { $0.path == fx.original.path })
        let controlItem = try XCTUnwrap(tray.items.first { $0.path == control.path })
        XCTAssertFalse(item.pinned)
        let (window, anchor) = offscreenAnchor(for: item.id)
        defer { window.close() }
        let drag = TrayDragSource.SourceView()
        drag.url = fx.original
        drag.urlProvider = { TrayShare.verifiedURL(for: item, in: tray).map { [$0] } ?? [] }

        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        let moved = fx.moved.resolvingSymlinksInPath().path
        let quickLook = try XCTUnwrap(TrayShare.verifiedURL(for: item, in: tray))
        XCTAssertEqual(quickLook.resolvingSymlinksInPath().path, moved)
        XCTAssertEqual(try Data(contentsOf: try FilePreviewWindow.validatedURL(quickLook)), Data("move-me".utf8),
                       "Quick Look gets the original's bytes, not the replacement's")
        XCTAssertEqual(drag.actionURLs().map { $0.resolvingSymlinksInPath().path }, [moved])
        var presented: [URL] = []
        XCTAssertEqual(TrayShare.share(item: item, in: tray, anchor: anchor) { url, _ in presented.append(url) },
                       .presented)
        XCTAssertEqual(presented.map { $0.resolvingSymlinksInPath().path }, [moved], "presented once, the original")

        // The control: a normal unpinned file resolves to itself.
        XCTAssertEqual(TrayShare.verifiedURL(for: controlItem, in: tray)?.path, control.path)

        let reopened = fx.store()
        XCTAssertEqual(reopened.items.map(\.id), ids)
        let row = try XCTUnwrap(reopened.items.first { $0.id == item.id })
        XCTAssertFalse(row.pinned, "recovery never pins")
        XCTAssertFalse(row.isMissing())
        XCTAssertEqual(row.url.resolvingSymlinksInPath().path, moved)
        XCTAssertEqual(try Data(contentsOf: fx.original), Data("old-path-impostor".utf8), "the replacement is left alone")
    }

    /// The same unpinned case found at launch, with no action in between.
    func testUnpinnedImpostorCaseIsFollowedAtLaunch() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let id = try XCTUnwrap(tray.items.first?.id)
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        let row = try XCTUnwrap(fx.store().items.first)
        XCTAssertEqual(row.id, id)
        XCTAssertFalse(row.pinned)
        XCTAssertFalse(row.isMissing())
        XCTAssertEqual(row.url.resolvingSymlinksInPath().path, fx.moved.resolvingSymlinksInPath().path)
    }

    /// The unpinned original is gone for good (moved, then deleted) and a
    /// different file sits at its old path. While the Basket is open no
    /// action hands out the replacement, and the tile says it's unavailable
    /// (no Locate File: that stays for pinned rows). At the next launch the
    /// row is still there and still refused: a launch can't tell a
    /// replacement from an editor's safe-save, so it never removes a row for
    /// that, and ordinary retention decides when it goes. The replacement on
    /// disk is untouched and a normal unpinned file stays usable.
    func testUnrecoverableUnpinnedEntryNeverHandsOutTheReplacement() throws {
        let fx = try fixture()
        let control = fx.root.appendingPathComponent("control.txt")
        try Data("control".utf8).write(to: control)
        let tray = fx.store()
        tray.add([fx.original, control])
        let item = try XCTUnwrap(tray.items.first { $0.path == fx.original.path })
        let controlID = try XCTUnwrap(tray.items.first { $0.path == control.path }?.id)
        let (window, anchor) = offscreenAnchor(for: item.id)
        defer { window.close() }
        let drag = TrayDragSource.SourceView()
        drag.url = fx.original
        drag.urlProvider = { TrayShare.verifiedURL(for: item, in: tray).map { [$0] } ?? [] }

        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try FileManager.default.removeItem(at: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        XCTAssertFalse(tray.recoverMovedFile(id: item.id))
        XCTAssertTrue(try XCTUnwrap(tray.items.first { $0.id == item.id }).isMissing())
        XCTAssertNil(TrayShare.verifiedURL(for: item, in: tray), "no Quick Look")
        XCTAssertEqual(drag.actionURLs(), [], "no drag")
        var presented: [URL] = []
        let outcome = TrayShare.share(item: item, in: tray, anchor: anchor) { url, _ in presented.append(url) }
        XCTAssertEqual(outcome, .blocked(.missing(canRelink: false)))
        XCTAssertEqual(presented, [], "no Share picker")
        XCTAssertEqual(outcome.feedback?.offersLocate, false)

        let reopened = fx.store()
        XCTAssertEqual(Set(reopened.items.map(\.id)), [item.id, controlID], "kept, not dropped, at launch")
        let row = try XCTUnwrap(reopened.items.first { $0.id == item.id })
        XCTAssertFalse(row.pinned)
        XCTAssertTrue(row.isMissing(), "still refused after the launch")
        XCTAssertNil(TrayShare.verifiedURL(for: row, in: reopened))
        XCTAssertEqual(TrayShare.verifiedURL(for: try XCTUnwrap(reopened.items.first { $0.id == controlID }),
                                             in: reopened)?.path, control.path)
        XCTAssertEqual(try Data(contentsOf: fx.original), Data("old-path-impostor".utf8))
        XCTAssertEqual(try Data(contentsOf: control), Data("control".utf8))
    }

    // MARK: - Identity that survives a remount or reboot

    /// Fails before the fix: the stored identity's second half is the
    /// volume's per-mount identifier, so after a reboot or remount the same,
    /// untouched file read as a replacement. Simulated by changing only that
    /// half of the recorded value (measured: it changes across a remount of
    /// a disposable disk image while volume UUID and inode do not).
    func testAnIdentityRecordedBeforeARemountStillMatchesTheSameFile() throws {
        let fx = try fixture()
        var raw = Data(base64Encoded: try XCTUnwrap(ShelfTrayStore.legacyResourceIdentifier(for: fx.original)))!
        XCTAssertEqual(raw.count, 16)
        raw.replaceSubrange(8..<16, with: Data(repeating: 0x5A, count: 8))   // another mount's volume half
        let item = ShelfTrayStore.Item(path: fx.original.path, pinned: true, fileID: raw.base64EncodedString())
        XCTAssertFalse(item.isMissing(), "the same file after a remount")

        let tray = fx.store()
        tray.add([fx.original])
        let unpinned = try XCTUnwrap(tray.items.first)
        var shifted = Data(base64Encoded: try XCTUnwrap(ShelfTrayStore.legacyResourceIdentifier(for: fx.original)))!
        shifted.replaceSubrange(8..<16, with: Data(repeating: 0x5A, count: 8))
        let saved = [ShelfTrayStore.Item(id: unpinned.id, path: fx.original.path, fileID: shifted.base64EncodedString())]
        fx.defaults.set(try JSONEncoder().encode(saved), forKey: "basket.slot0.v1")
        let reopened = fx.store()
        XCTAssertEqual(reopened.items.map(\.id), [unpinned.id], "kept at launch")
        XCTAssertFalse(try XCTUnwrap(reopened.items.first).isMissing())
        XCTAssertEqual(TrayShare.verifiedURL(for: unpinned, in: reopened)?.path, fx.original.path)
        // A verified older identity is rewritten in the stable form.
        let upgraded = try XCTUnwrap(reopened.items.first?.fileID)
        XCTAssertTrue(upgraded.hasPrefix("v2:"))
        XCTAssertEqual(upgraded, ShelfTrayStore.fileIdentifier(for: fx.original))
        let stored = try XCTUnwrap(fx.defaults.data(forKey: "basket.slot0.v1"))
        XCTAssertEqual(try JSONDecoder().decode([ShelfTrayStore.Item].self, from: stored).first?.fileID, upgraded)
    }

    /// An older identity whose file number names another file stays a
    /// mismatch: the upgrade never adopts the file at the path.
    func testAnOlderIdentityForAnotherFileIsNotUpgraded() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let id = try XCTUnwrap(tray.items.first?.id)
        let legacy = try XCTUnwrap(ShelfTrayStore.legacyResourceIdentifier(for: fx.original))
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try FileManager.default.removeItem(at: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)
        let saved = [ShelfTrayStore.Item(id: id, path: fx.original.path, pinned: true, fileID: legacy)]
        fx.defaults.set(try JSONEncoder().encode(saved), forKey: "basket.slot0.v1")

        let row = try XCTUnwrap(fx.store().items.first)
        XCTAssertTrue(row.isMissing())
        XCTAssertEqual(row.fileID, legacy, "never rewritten from the file now at the path")
    }

    /// Fails before the fix: an unpinned file saved by an editor that writes
    /// a new file and renames it into place (a new inode at the same path)
    /// was dropped from the tray at the next launch. Inode identity can't
    /// tell that from a different file, so the row is kept and blocked, never
    /// removed for it.
    func testUnpinnedFileSafeSavedByAnEditorIsNotDroppedAtLaunch() throws {
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let id = try XCTUnwrap(tray.items.first?.id)
        try "edited".write(to: fx.original, atomically: true, encoding: .utf8)

        let reopened = fx.store()
        XCTAssertEqual(reopened.items.map(\.id), [id], "the row is not removed")
        // Known limit, failing closed: the edited document has a new file
        // number, so actions refuse it until it is added again.
        XCTAssertTrue(try XCTUnwrap(reopened.items.first).isMissing())
        XCTAssertEqual(try String(contentsOf: fx.original, encoding: .utf8), "edited")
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

    /// Opt-in check on this Mac, still in the test process (no app launch,
    /// no Finder automation, no input): a pinned fixture is moved with
    /// rename(2) — what a same-volume Finder move performs — and a different
    /// file is left at its old path. The resolved URL is loaded into a real
    /// QLPreviewView in an invisible off-screen window and rendered to
    /// `DROPPY_LIVE_TRAY_OUT`; the real share picker opens once from an
    /// off-screen anchor and is closed without choosing a service; a second
    /// disposable pinned file goes to the real Trash with
    /// `FileManager.trashItem`, is checked not to be followed, and only that
    /// exact trashed item is removed again. Run with:
    ///
    ///     DROPPY_LIVE_TRAY=1 DROPPY_LIVE_TRAY_OUT=<folder> swift test --filter TrayMoveRecoveryTests/testLiveMacMoveQuickLookShareAndTrash
    func testLiveMacMoveQuickLookShareAndTrash() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["DROPPY_LIVE_TRAY"] == "1" else { throw XCTSkip("live Mac check; set DROPPY_LIVE_TRAY=1") }
        let fx = try fixture()
        let second = fx.root.appendingPathComponent("second.txt")
        try Data("second".utf8).write(to: second)
        let tray = fx.store()
        tray.add([fx.original, second])
        let ids = tray.items.map(\.id)
        let id = try XCTUnwrap(tray.items.first { $0.path == fx.original.path }?.id)
        tray.togglePin(id: id)
        let menuSnapshot = try XCTUnwrap(tray.items.first { $0.id == id })
        print("live tray: volume same for original and destination:",
              try fx.original.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                == (try fx.moved.deletingLastPathComponent().resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject))

        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        // Quick Look: the URL the tile's action would hand over, rendered.
        let url = try FilePreviewWindow.validatedURL(try XCTUnwrap(TrayShare.verifiedURL(for: menuSnapshot, in: tray)))
        print("live tray: quick look url:", url.path, "bytes:", String(decoding: try Data(contentsOf: url), as: UTF8.self))
        XCTAssertEqual(url.resolvingSymlinksInPath().path, fx.moved.resolvingSymlinksInPath().path)
        let frame = NSRect(x: 0, y: 0, width: 360, height: 220)
        let qlWindow = NSWindow(contentRect: frame.offsetBy(dx: -30000, dy: -30000), styleMask: .borderless,
                                backing: .buffered, defer: false)
        qlWindow.isReleasedWhenClosed = false
        qlWindow.alphaValue = 0
        qlWindow.ignoresMouseEvents = true
        let preview = try XCTUnwrap(QLPreviewView(frame: frame, style: .normal))
        qlWindow.contentView = preview
        qlWindow.orderFrontRegardless()
        preview.previewItem = url as NSURL
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        XCTAssertEqual((preview.previewItem as? NSURL)?.path, url.path)
        if let out = env["DROPPY_LIVE_TRAY_OUT"], let rep = preview.bitmapImageRepForCachingDisplay(in: preview.bounds) {
            preview.cacheDisplay(in: preview.bounds, to: rep)
            let file = URL(fileURLWithPath: out).appendingPathComponent("live-quicklook.png")
            try rep.representation(using: .png, properties: [:])?.write(to: file)
            print("live tray: quick look render:", file.path)
        }
        preview.previewItem = nil
        preview.close()
        qlWindow.close()

        // Share: the real picker, opened once, closed without a choice.
        let (window, anchor) = offscreenAnchor(for: id)
        defer { window.close() }
        let (outcome, presentCalls, probe) = liveShare(menuSnapshot, in: tray, anchor: anchor)
        print("live tray: share outcome:", outcome, "present calls:", presentCalls, "picker asked:", probe.asked,
              "items:", probe.items.map(\.path), "chosen:", probe.chosen)
        XCTAssertEqual(outcome, .presented)
        XCTAssertEqual(presentCalls, 1)
        XCTAssertEqual(probe.items.map { $0.resolvingSymlinksInPath().path }, [fx.moved.resolvingSymlinksInPath().path])
        XCTAssertTrue(probe.chosen.allSatisfy { $0 == "none" }, "no service was chosen")

        // Relaunch: same entries, order and pin.
        let reopened = fx.store()
        print("live tray: after reopen ids same order:", reopened.items.map(\.id) == ids,
              "pinned:", reopened.items.first { $0.id == id }?.pinned as Any,
              "path:", reopened.items.first { $0.id == id }?.path as Any)
        XCTAssertEqual(reopened.items.map(\.id), ids)
        XCTAssertEqual(reopened.items.first { $0.id == id }?.pinned, true)

        // The real Trash, with one uniquely named disposable file.
        let trashName = "DroppyTrayTrashProbe-\(UUID().uuidString).txt"
        let doomed = fx.root.appendingPathComponent(trashName)
        try Data("trash-probe".utf8).write(to: doomed)
        let trashTray = fx.store()
        trashTray.add([doomed])
        let trashID = try XCTUnwrap(trashTray.items.first { $0.path == doomed.path }?.id)
        trashTray.togglePin(id: trashID)
        var trashed: NSURL?
        try FileManager.default.trashItem(at: doomed, resultingItemURL: &trashed)
        let inTrash = try XCTUnwrap(trashed as URL?)
        print("live tray: trashed to:", inTrash.path)
        let afterTrash = fx.store()
        let row = try XCTUnwrap(afterTrash.items.first { $0.id == trashID })
        print("live tray: trashed row path:", row.path, "missing:", row.isMissing(), "canRelink:", afterTrash.canRelink(row),
              "resolve:", TrayShare.resolve(row, in: afterTrash))
        XCTAssertEqual(row.path, doomed.path, "never followed into the Trash")
        XCTAssertTrue(row.isMissing())
        XCTAssertTrue(afterTrash.canRelink(row))
        // Remove only the exact disposable item, by its unique name.
        if inTrash.lastPathComponent.hasPrefix("DroppyTrayTrashProbe-") {
            do { try FileManager.default.removeItem(at: inTrash); print("live tray: removed trashed probe") }
            catch { print("live tray: could not remove trashed probe (\(error.localizedDescription)); left at", inTrash.path) }
        }
    }

    /// Opt-in, same rules as the live check above: an unpinned file moved
    /// with a different file left at its old path gets the real picker once,
    /// for the moved original; once the original is gone, the real picker is
    /// never shown and the tile would say it's unavailable. Nothing is chosen.
    ///
    ///     DROPPY_LIVE_TRAY=1 swift test --filter TrayMoveRecoveryTests/testLiveUnpinnedSharePickerGetsOnlyTheOriginal
    func testLiveUnpinnedSharePickerGetsOnlyTheOriginal() throws {
        guard ProcessInfo.processInfo.environment["DROPPY_LIVE_TRAY"] == "1" else {
            throw XCTSkip("live Mac check; set DROPPY_LIVE_TRAY=1")
        }
        let fx = try fixture()
        let tray = fx.store()
        tray.add([fx.original])
        let item = try XCTUnwrap(tray.items.first)
        XCTAssertFalse(item.pinned)
        let (window, anchor) = offscreenAnchor(for: item.id)
        defer { window.close() }
        try FileManager.default.moveItem(at: fx.original, to: fx.moved)
        try Data("old-path-impostor".utf8).write(to: fx.original)

        let (moved, movedCalls, movedProbe) = liveShare(item, in: tray, anchor: anchor)
        print("live tray (unpinned, moved): outcome:", moved, "present calls:", movedCalls, "picker asked:", movedProbe.asked,
              "items:", movedProbe.items.map(\.path), "chosen:", movedProbe.chosen)
        XCTAssertEqual(moved, .presented)
        XCTAssertEqual(movedCalls, 1)
        XCTAssertEqual(movedProbe.items.map { $0.resolvingSymlinksInPath().path }, [fx.moved.resolvingSymlinksInPath().path])
        XCTAssertTrue(movedProbe.chosen.allSatisfy { $0 == "none" }, "no service was chosen")

        try FileManager.default.removeItem(at: tray.items[0].url)   // the moved original, now gone for good
        let (gone, goneCalls, goneProbe) = liveShare(item, in: tray, anchor: anchor)
        print("live tray (unpinned, gone): outcome:", gone, "present calls:", goneCalls, "picker asked:", goneProbe.asked,
              "feedback:", gone.feedback?.short as Any)
        XCTAssertEqual(gone, .blocked(.missing(canRelink: false)))
        XCTAssertEqual(goneCalls, 0)
        XCTAssertEqual(goneProbe.asked, 0, "the real picker never saw the replacement")
        XCTAssertEqual(try Data(contentsOf: fx.original), Data("old-path-impostor".utf8))
    }

    /// Shares through `TrayShare` with the real picker, which closes itself
    /// after a second without a service being chosen.
    private func liveShare(_ item: ShelfTrayStore.Item, in tray: ShelfTrayStore,
                           anchor: NSView) -> (TrayShare.Outcome, Int, LivePickerProbe) {
        let probe = LivePickerProbe()
        var calls = 0
        let outcome = TrayShare.share(item: item, in: tray, anchor: anchor) { url, view in
            calls += 1
            let picker = NSSharingServicePicker(items: [url])
            picker.delegate = probe
            let close = Timer(timeInterval: 1.0, repeats: false) { _ in picker.close() }
            RunLoop.main.add(close, forMode: .common)
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        return (outcome, calls, probe)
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
                           moveTracker: followsMoves ? .live : .none)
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

/// Records what the real share picker was asked to show and whether a
/// service was chosen; it never picks one.
private final class LivePickerProbe: NSObject, NSSharingServicePickerDelegate {
    var asked = 0
    var items: [URL] = []
    var chosen: [String] = []
    func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                              proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
        asked += 1
        self.items = items.compactMap { $0 as? URL }
        return proposed
    }
    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        chosen.append(service?.title ?? "none")
    }
}
