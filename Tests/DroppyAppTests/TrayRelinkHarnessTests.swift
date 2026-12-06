import AppKit
import Combine
import XCTest
@testable import DroppyApp

/// Isolated harness for the Locate File picker path. Everything runs
/// against a throwaway UserDefaults domain (TestDefaults) and a temporary
/// folder — no Droppy entry point, no real `local.febose.droppy` writes,
/// no hooks, sockets or menu registration.
///
/// `testScriptedPickerScenario` is fully deterministic: the picker is a
/// closure, so it runs in every `swift test`.
///
/// `testLivePickerScenario` exercises the *real* `TrayRelinkFlow.pickFile`
/// NSOpenPanel adapter. It only runs when `DROPPY_LIVE_PICKER=1` is set,
/// because it needs a human to click the panels — agents must not
/// automate the panel or drive the installed app. Run it with:
///
///     DROPPY_LIVE_PICKER=1 swift test --filter TrayRelinkHarnessTests/testLivePickerScenario
///
/// It prints each step; Cancel anywhere aborts that step as `.silent`.
@MainActor
final class TrayRelinkHarnessTests: XCTestCase {

    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    /// The scripted end-to-end scenario through the injectable picker:
    /// two pinned files with distinct bytes, the first moved away, then
    /// (1) a pick of the already-pinned second file is refused with both
    /// rows intact, (2) a reopen + cancelled picker stays silent and the
    /// retry remains available, (3) a pick of the moved first file links
    /// it — same pinned id after a store reopen, serving its own bytes.
    func testScriptedPickerScenario() throws {
        let (root, copies) = try makeFolders()
        let first = root.appendingPathComponent("first.txt")
        let second = root.appendingPathComponent("second.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let movedFirst = movedDir.appendingPathComponent("first.txt")
        try Data("alpha-bytes".utf8).write(to: first)
        try Data("beta-bytes".utf8).write(to: second)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let (_, defaults) = TestDefaults.make("DroppyHarness.\(UUID().uuidString)")
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([first, second])
        let firstID = try XCTUnwrap(store.items.first?.id)
        let secondID = try XCTUnwrap(store.items.last?.id)
        store.togglePin(id: firstID)
        store.togglePin(id: secondID)

        // The first file moves across folders; the row survives as Missing.
        try FileManager.default.moveItem(at: first, to: movedFirst)
        store.prune()
        XCTAssertTrue(store.items.first { $0.id == firstID }?.isMissing() == true)

        // Step 1: choose the already-pinned second file — refused, and
        // both rows are exactly as they were.
        let firstRow = try XCTUnwrap(store.items.first { $0.id == firstID })
        let before = store.items
        guard case .message = TrayRelinkFlow.run(item: firstRow, in: store, pick: { _ in second })
        else { return XCTFail("picking the other pinned file must be refused with feedback") }
        XCTAssertEqual(store.items, before, "a refused pick leaves every row intact")
        XCTAssertTrue(store.items.first { $0.id == firstID }?.isMissing() == true)
        XCTAssertTrue(store.items.first { $0.id == secondID }?.isMissing() == false)

        // Step 2: reopen the store, then cancel the picker — silent, and
        // the row is still a relink candidate for a retry.
        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        let missingRow = try XCTUnwrap(reopened.items.first { $0.id == firstID })
        XCTAssertEqual(TrayRelinkFlow.run(item: missingRow, in: reopened, pick: { _ in nil }), .silent)
        XCTAssertTrue(reopened.items.first { $0.id == firstID }?.isMissing() == true)
        XCTAssertTrue(reopened.canRelink(try XCTUnwrap(reopened.items.first { $0.id == firstID })),
                      "a cancelled picker leaves Locate File available")

        // Step 3: choose the moved first file — cleared, and after a
        // store reopen the same pinned id serves the original bytes.
        XCTAssertEqual(TrayRelinkFlow.run(item: missingRow, in: reopened, pick: { _ in movedFirst }),
                       .cleared)
        let relinked = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        let linked = try XCTUnwrap(relinked.items.first { $0.id == firstID })
        XCTAssertEqual(linked.path, movedFirst.path)
        XCTAssertTrue(linked.pinned == true)
        XCTAssertFalse(linked.isMissing())
        XCTAssertEqual(try Data(contentsOf: linked.url), Data("alpha-bytes".utf8))
        // The second row was never touched.
        let untouched = try XCTUnwrap(relinked.items.first { $0.id == secondID })
        XCTAssertEqual(untouched.path, second.path)
        XCTAssertEqual(try Data(contentsOf: untouched.url), Data("beta-bytes".utf8))
    }

    /// The same scenario against the real `TrayRelinkFlow.pickFile`
    /// NSOpenPanel. Human-driven: three panels appear in sequence —
    /// pick `second.txt` (expect refusal), reopen state then Cancel
    /// (expect silent), then pick the moved `first.txt` (expect link).
    /// The console prints PASS/FAIL per step. Requires
    /// `DROPPY_LIVE_PICKER=1`; skipped otherwise.
    func testLivePickerScenario() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DROPPY_LIVE_PICKER"] == "1",
                          "live NSOpenPanel harness — run manually with DROPPY_LIVE_PICKER=1")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let (root, copies) = try makeFolders()
        let first = root.appendingPathComponent("first.txt")
        let second = root.appendingPathComponent("second.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let movedFirst = movedDir.appendingPathComponent("first.txt")
        try Data("alpha-bytes".utf8).write(to: first)
        try Data("beta-bytes".utf8).write(to: second)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let (_, defaults) = TestDefaults.make("DroppyHarnessLive.\(UUID().uuidString)")
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([first, second])
        let firstID = try XCTUnwrap(store.items.first?.id)
        let secondID = try XCTUnwrap(store.items.last?.id)
        store.togglePin(id: firstID)
        store.togglePin(id: secondID)
        try FileManager.default.moveItem(at: first, to: movedFirst)
        store.prune()

        print("""
        \n=== Droppy live picker harness ===
        Panel 1: choose \(second.path)  → expect refusal (wrong file)
        Panel 2: press Cancel           → expect silent
        Panel 3: choose \(movedFirst.path) → expect link
        Fixture root: \(root.path)
        ================================
        """)

        let firstRow = try XCTUnwrap(store.items.first { $0.id == firstID })
        let refused = TrayRelinkFlow.run(item: firstRow, in: store,
                                       pick: { TrayRelinkFlow.pickFile(for: $0) })
        guard case .message(let refuseText) = refused else {
            return XCTFail("panel 1 should refuse the other pinned file, got \(refused)")
        }
        print("panel 1 refusal: \(refuseText)")
        XCTAssertEqual(store.items.filter { $0.id == secondID }.count, 1)
        XCTAssertTrue(store.items.first { $0.id == firstID }?.isMissing() == true)

        // Reopen, then cancel: silent and the retry remains.
        let reopened = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        let missingRow = try XCTUnwrap(reopened.items.first { $0.id == firstID })
        let cancelled = TrayRelinkFlow.run(item: missingRow, in: reopened,
                                         pick: { TrayRelinkFlow.pickFile(for: $0) })
        XCTAssertEqual(cancelled, .silent, "panel 2 should be a cancel")
        XCTAssertTrue(reopened.canRelink(try XCTUnwrap(reopened.items.first { $0.id == firstID })))

        // Correct pick: link, then reopen and verify id + bytes.
        let linked = TrayRelinkFlow.run(item: missingRow, in: reopened,
                                      pick: { TrayRelinkFlow.pickFile(for: $0) })
        XCTAssertEqual(linked, .cleared, "panel 3 should link the moved file")
        let relinked = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                      key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        let row = try XCTUnwrap(relinked.items.first { $0.id == firstID })
        XCTAssertEqual(row.path, movedFirst.path)
        XCTAssertEqual(try Data(contentsOf: row.url), Data("alpha-bytes".utf8))
        print("live harness: all three panels behaved as expected")
    }

    /// The action boundary itself: a SourceView armed while the file was
    /// valid must not dispatch the old path after the file is moved and
    /// replaced (an entry saved before moves were tracked, so the move
    /// itself can't be followed) — `actionURLs()` re-verifies through the provider. Healthy
    /// and correctly relinked files still dispatch.
    func testActionTimeGuardRejectsStaleDispatch() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("guard.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("guard.txt")
        try Data("real".utf8).write(to: original)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let (_, defaults) = TestDefaults.make("DroppyHarnessGuard.\(UUID().uuidString)")
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0",
                                   moveTracker: .none)
        store.add([original])
        let itemID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: itemID)

        // Arm the view exactly like the tile does: render-time snapshot of
        // the then-valid file plus the fresh provider.
        let view = TrayDragSource.SourceView()
        view.fileAvailable = true
        view.url = original
        view.urlProvider = {
            guard let live = store.items.first(where: { $0.id == itemID }),
                  !live.isMissing() else { return [] }
            return [live.url]
        }
        XCTAssertEqual(view.actionURLs().map(\.path), [original.path],
                       "a healthy file dispatches while armed")

        // Finder moves the original away and drops different bytes at the
        // recorded path. The render-time snapshot still says available.
        try FileManager.default.moveItem(at: original, to: moved)
        try Data("impostor".utf8).write(to: original)
        XCTAssertEqual(view.actionURLs(), [],
                       "the stale snapshot must not dispatch the impostor path")

        // Locate File reconnects the real file; the same armed view now
        // dispatches the fresh path — no re-render required.
        let row = try XCTUnwrap(store.items.first { $0.id == itemID })
        XCTAssertEqual(TrayRelinkFlow.run(item: row, in: store, pick: { _ in moved }), .cleared)
        XCTAssertEqual(view.actionURLs().map(\.path), [moved.path],
                       "a correctly relinked file dispatches its new path")

        // Provider-less callers keep the old contract: fileAvailable gates.
        let plain = TrayDragSource.SourceView()
        plain.url = moved
        plain.fileAvailable = false
        XCTAssertEqual(plain.actionURLs(), [])
        plain.fileAvailable = true
        XCTAssertEqual(plain.actionURLs().map(\.path), [moved.path])
    }

    /// The share boundary: state is constructed while the pinned file is
    /// valid, then the file moves and its old path is replaced before the
    /// share action is invoked. The injected presentation must receive
    /// exactly the current verified URL — once — for healthy and relinked
    /// rows, and never the stale/replaced one. Quick Look, Share with
    /// Droppy and drag previews share the same resolver.
    func testSharePresentationReceivesOnlyVerifiedURL() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("share.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("share.txt")
        try Data("share-bytes".utf8).write(to: original)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let store = makeStore(copies, "DroppyHarnessShare", followsMoves: false)
        store.add([original])
        let itemID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: itemID)
        // The rendered snapshot the menu was built from.
        let rendered = try XCTUnwrap(store.items.first)
        let (window, anchor) = offscreenAnchor(for: itemID)
        defer { window.close() }
        var presented: [URL] = []
        let capture: (URL, NSView) -> Void = { url, view in
            XCTAssertTrue(view === anchor, "presents only from this row's own surface")
            presented.append(url)
        }

        // Healthy: the picker receives the verified URL, once.
        XCTAssertEqual(TrayShare.share(item: rendered, in: store, anchor: anchor, present: capture), .presented)
        XCTAssertEqual(presented.map(\.path), [original.path])

        // Move the file away and replace the old path with different
        // bytes — the rendered item still points at the old path.
        try FileManager.default.moveItem(at: original, to: moved)
        try Data("impostor".utf8).write(to: original)
        let outcome = TrayShare.share(item: rendered, in: store, anchor: anchor, present: capture)
        XCTAssertEqual(outcome, .blocked(.missing(canRelink: true)))
        XCTAssertEqual(presented.map(\.path), [original.path],
                       "a stale/replaced path is never presented")
        XCTAssertNil(TrayShare.verifiedURL(for: rendered, in: store),
                     "the shared resolver also gates Quick Look and Share with Droppy")

        // Relink the real file: the next share gets the fresh path even
        // though the rendered snapshot still holds the old one.
        let row = try XCTUnwrap(store.items.first { $0.id == itemID })
        XCTAssertEqual(TrayRelinkFlow.run(item: row, in: store, pick: { _ in moved }), .cleared)
        XCTAssertEqual(TrayShare.share(item: rendered, in: store, anchor: anchor, present: capture), .presented)
        XCTAssertEqual(presented.map(\.path), [original.path, moved.path],
                       "a relinked row shares its current verified path, once")

        // Row removed entirely: nothing is presented.
        store.remove(try XCTUnwrap(store.items.first))
        XCTAssertEqual(TrayShare.share(item: rendered, in: store, anchor: anchor, present: capture),
                       .blocked(.removed))
        XCTAssertEqual(presented.count, 2)
        XCTAssertFalse(TrayShare.canShowFeedback(on: anchor, for: rendered, in: store),
                       "a removed row cannot show feedback even before its view unmounts")
    }

    /// The menu opens while the pinned file is healthy; Finder then moves it
    /// before Share is chosen. The entry predates bookmarks, so the move
    /// can't be followed automatically. Share must say why (Locate File) instead of
    /// doing nothing, keep the pin and row exactly as they were, and never
    /// present. Detached, hidden and unrelated anchors present nothing and
    /// have no visible surface for feedback. Neighbours: Quick Look and
    /// drag resolve the same way, and recover after a relink.
    func testBlockedShareExplainsAndNeverPresents() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("blocked.txt")
        let loose = root.appendingPathComponent("loose.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("blocked.txt")
        try Data("blocked-bytes".utf8).write(to: original)
        try Data("loose-bytes".utf8).write(to: loose)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let store = makeStore(copies, "DroppyHarnessBlocked", followsMoves: false)
        store.add([original, loose])
        let pinnedID = try XCTUnwrap(store.items.first { $0.path == original.path }?.id)
        let looseID = try XCTUnwrap(store.items.first { $0.path == loose.path }?.id)
        store.togglePin(id: pinnedID)
        let menuSnapshot = try XCTUnwrap(store.items.first { $0.id == pinnedID })
        let looseSnapshot = try XCTUnwrap(store.items.first { $0.id == looseID })
        let (window, anchor) = offscreenAnchor(for: pinnedID)
        defer { window.close() }
        var presented: [URL] = []
        let capture: (URL, NSView) -> Void = { url, _ in presented.append(url) }

        // The tile's own drag surface, armed exactly like TrayFileTile.
        anchor.url = original
        anchor.fileAvailable = true
        anchor.urlProvider = { TrayShare.verifiedURL(for: menuSnapshot, in: store).map { [$0] } ?? [] }
        XCTAssertEqual(anchor.actionURLs().map(\.path), [original.path])

        // Moved after the menu opened (no impostor this time).
        try FileManager.default.moveItem(at: original, to: moved)
        let before = store.items
        let outcome = TrayShare.share(item: menuSnapshot, in: store, anchor: anchor, present: capture)
        XCTAssertEqual(outcome, .blocked(.missing(canRelink: true)))
        XCTAssertEqual(outcome.feedback?.detail, L10n.s("This file is missing. Choose Locate File… from the menu."))
        XCTAssertEqual(outcome.feedback?.short, L10n.s("Locate"), "the tile line names the recovery")
        XCTAssertTrue(TrayShare.canShowFeedback(on: anchor, for: menuSnapshot, in: store),
                      "the tile is on screen, so feedback shows")
        XCTAssertTrue(presented.isEmpty)
        XCTAssertEqual(store.items, before, "share never touches the row")
        XCTAssertEqual(store.items.first { $0.id == pinnedID }?.pinned, true, "the pin stays")
        XCTAssertTrue(store.canRelink(try XCTUnwrap(store.items.first { $0.id == pinnedID })),
                      "Locate File remains the recovery")
        // Neighbours resolve the same way: no Quick Look URL, no drag.
        XCTAssertEqual(TrayShare.resolve(menuSnapshot, in: store), .failure(.missing(canRelink: true)))
        XCTAssertEqual(anchor.actionURLs(), [])

        // An unpinned missing row has no Locate File: a plain message.
        let (looseWindow, looseAnchor) = offscreenAnchor(for: looseID)
        defer { looseWindow.close() }
        try FileManager.default.removeItem(at: loose)
        let looseOutcome = TrayShare.share(item: looseSnapshot, in: store, anchor: looseAnchor, present: capture)
        XCTAssertEqual(looseOutcome, .blocked(.missing(canRelink: false)))
        XCTAssertEqual(looseOutcome.feedback?.detail, L10n.s("This file is no longer available."))

        // Relink, then check every anchor failure with a healthy file.
        let row = try XCTUnwrap(store.items.first { $0.id == pinnedID })
        XCTAssertEqual(TrayRelinkFlow.run(item: row, in: store, pick: { _ in moved }), .cleared)

        let detached = TrayDragSource.SourceView()
        detached.representedItemID = pinnedID
        XCTAssertEqual(TrayShare.share(item: menuSnapshot, in: store, anchor: detached, present: capture),
                       .blocked(.anchorUnavailable))
        XCTAssertEqual(TrayShare.share(item: menuSnapshot, in: store, anchor: nil, present: capture),
                       .blocked(.anchorUnavailable), "the weak anchor box already emptied")
        XCTAssertFalse(TrayShare.canShowFeedback(on: detached, for: menuSnapshot, in: store),
                       "no visible surface for feedback")

        // Another row's surface, on screen: never borrowed.
        XCTAssertEqual(TrayShare.share(item: menuSnapshot, in: store, anchor: looseAnchor, present: capture),
                       .blocked(.anchorUnavailable))
        XCTAssertFalse(TrayShare.canShowFeedback(on: looseAnchor, for: menuSnapshot, in: store),
                       "another row cannot show this row's notice")

        // The tile's window was hidden (island collapsed) after the menu opened.
        window.orderOut(nil)
        XCTAssertEqual(TrayShare.share(item: menuSnapshot, in: store, anchor: anchor, present: capture),
                       .blocked(.anchorUnavailable))
        XCTAssertFalse(TrayShare.canShowFeedback(on: anchor, for: menuSnapshot, in: store))
        window.orderFrontRegardless()

        // Removed from its window (tile unmounted).
        let unmounted = anchor.superview
        anchor.removeFromSuperview()
        XCTAssertEqual(TrayShare.share(item: menuSnapshot, in: store, anchor: anchor, present: capture),
                       .blocked(.anchorUnavailable))
        XCTAssertTrue(presented.isEmpty, "no blocked case presents anything")
        unmounted?.addSubview(anchor)

        // Back on screen and relinked: exactly one presentation of the
        // moved path; Quick Look and drag get the same path.
        XCTAssertEqual(TrayShare.share(item: menuSnapshot, in: store, anchor: anchor, present: capture), .presented)
        XCTAssertEqual(presented.map(\.path), [moved.path])
        XCTAssertEqual(TrayShare.verifiedURL(for: menuSnapshot, in: store)?.path, moved.path)
        XCTAssertEqual(anchor.actionURLs().map(\.path), [moved.path])
        XCTAssertEqual(store.items.first { $0.id == pinnedID }?.pinned, true)
    }

    func testShareRejectsUnownedAndScrolledOutAnchors() throws {
        let (root, copies) = try makeFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("share.txt")
        try Data("disposable".utf8).write(to: file)
        let store = makeStore(copies, "DroppyHarnessAnchor")
        store.add([file])
        let item = try XCTUnwrap(store.items.first)
        let (window, anchor) = offscreenAnchor(for: item.id)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        var presented: [URL] = []
        let capture: (URL, NSView) -> Void = { url, _ in presented.append(url) }

        let unrelated = NSView(frame: anchor.frame)
        content.addSubview(unrelated)
        XCTAssertEqual(TrayShare.share(item: item, in: store, anchor: unrelated, present: capture),
                       .blocked(.anchorUnavailable), "a visible view without this row's identity is not an anchor")
        XCTAssertFalse(TrayShare.canShowFeedback(on: unrelated, for: item, in: store))

        let scroll = NSScrollView(frame: content.bounds)
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 240))
        scroll.documentView = document
        content.addSubview(scroll)
        anchor.removeFromSuperview()
        anchor.frame.origin.y = 160
        document.addSubview(anchor)
        scroll.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)

        XCTAssertTrue(anchor.window === window, "the tile is still mounted")
        XCTAssertFalse(scroll.documentVisibleRect.intersects(anchor.frame),
                       "\(anchor.frame) should be outside the scroll viewport \(scroll.documentVisibleRect)")
        XCTAssertEqual(TrayShare.share(item: item, in: store, anchor: anchor, present: capture),
                       .blocked(.anchorUnavailable))
        XCTAssertFalse(TrayShare.canShowFeedback(on: anchor, for: item, in: store))
        XCTAssertTrue(presented.isEmpty)

        scroll.contentView.scroll(to: anchor.frame.origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertTrue(TrayShare.canShowFeedback(on: anchor, for: item, in: store))
        XCTAssertEqual(TrayShare.share(item: item, in: store, anchor: anchor, present: capture), .presented)
        XCTAssertEqual(presented.map(\.path), [file.path])
    }

    func testShareRejectsAnAnchorDetachedDuringMoveRecovery() throws {
        let (root, copies) = try makeFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("before.txt")
        let renamed = root.appendingPathComponent("after.txt")
        let bytes = Data("disposable original".utf8)
        try bytes.write(to: original)
        let store = makeStore(copies, "DroppyHarnessAnchorRecovery", followsMoves: false)
        store.add([original])
        let id = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: id)
        let snapshot = try XCTUnwrap(store.items.first)
        let (window, anchor) = offscreenAnchor(for: id)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        var presented: [URL] = []
        let capture: (URL, NSView) -> Void = { url, _ in presented.append(url) }

        // Move recovery publishes a new row. Simulate its tile unmounting as
        // that update arrives, after the first check but before presentation.
        let observation = store.$items.sink { items in
            if items.contains(where: { $0.id == id && $0.path == renamed.path }) {
                anchor.removeFromSuperview()
            }
        }
        try FileManager.default.moveItem(at: original, to: renamed)
        XCTAssertEqual(TrayShare.share(item: snapshot, in: store, anchor: anchor, present: capture),
                       .blocked(.anchorUnavailable))
        XCTAssertNil(anchor.window)
        XCTAssertFalse(TrayShare.canShowFeedback(on: anchor, for: snapshot, in: store))
        XCTAssertTrue(presented.isEmpty)
        XCTAssertEqual(store.items.first?.path, renamed.path, "the move was recovered")
        XCTAssertEqual(store.items.first?.pinned, true)

        observation.cancel()
        content.addSubview(anchor)
        XCTAssertEqual(TrayShare.share(item: snapshot, in: store, anchor: anchor, present: capture), .presented)
        XCTAssertEqual(presented.map(\.path), [renamed.path])
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(presented.last)), bytes)
    }

    /// Opt-in smoke for the real `NSSharingServicePicker`: shows it from an
    /// invisible off-screen window, waits until AppKit asks for services
    /// (the picker opened), then closes it. Nothing is shared. Run with:
    ///
    ///     DROPPY_LIVE_SHARE=1 swift test --filter TrayRelinkHarnessTests/testLiveSharePickerOpensAndCloses
    func testLiveSharePickerOpensAndCloses() throws {
        guard ProcessInfo.processInfo.environment["DROPPY_LIVE_SHARE"] == "1" else {
            throw XCTSkip("native share picker smoke; set DROPPY_LIVE_SHARE=1")
        }
        let (root, copies) = try makeFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("smoke.txt")
        try Data("smoke".utf8).write(to: file)
        let store = makeStore(copies, "DroppyHarnessSmoke")
        store.add([file])
        let item = try XCTUnwrap(store.items.first)
        let (window, anchor) = offscreenAnchor(for: item.id)
        defer { window.close() }

        final class Probe: NSObject, NSSharingServicePickerDelegate {
            var asked = false
            var choseService = false
            func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                                      proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
                asked = true
                return proposed
            }
            func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
                if service != nil { choseService = true }
            }
        }
        let probe = Probe()
        var picker: NSSharingServicePicker?
        var presentations = 0
        let outcome = TrayShare.share(item: item, in: store, anchor: anchor) { url, view in
            presentations += 1
            let p = NSSharingServicePicker(items: [url])
            p.delegate = probe
            picker = p
            let close = Timer(timeInterval: 1.0, repeats: false) { _ in p.close() }
            RunLoop.main.add(close, forMode: .common)
            p.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }
        XCTAssertEqual(outcome, .presented)
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        picker?.close()
        print("live share smoke: presentations = \(presentations), asked for services = \(probe.asked), chose service = \(probe.choseService)")
        XCTAssertEqual(presentations, 1)
        XCTAssertTrue(probe.asked, "the native picker opened")
        XCTAssertFalse(probe.choseService, "the probe only opens and dismisses the picker")
    }

    /// Share is blocked because the pinned file moved (an entry from before
    /// bookmarks, so not followed automatically); the tile's notice offers
    /// Locate File. Cancel and a wrong pick resume nothing; a good
    /// pick resumes Share exactly once, through the identity-checked
    /// resolver, with the moved path. A file swapped again before the
    /// resume is still refused — the pick itself is never trusted.
    func testLocateFromNoticeResumesTheBlockedActionOnce() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("resume.txt")
        let other = root.appendingPathComponent("other.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("resume.txt")
        try Data("resume-bytes".utf8).write(to: original)
        try Data("other-bytes".utf8).write(to: other)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let store = makeStore(copies, "DroppyHarnessResume", followsMoves: false)
        store.add([original])
        let itemID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: itemID)
        let menuSnapshot = try XCTUnwrap(store.items.first)
        let (window, anchor) = offscreenAnchor(for: itemID)
        defer { window.close() }
        var presented: [URL] = []
        var resumed: [TrayFileAction] = []
        let resume: (TrayFileAction) -> Void = { action in
            resumed.append(action)
            XCTAssertEqual(action, .share)
            TrayShare.share(item: menuSnapshot, in: store, anchor: anchor) { url, _ in presented.append(url) }
        }

        try FileManager.default.moveItem(at: original, to: moved)
        let blocked = TrayShare.share(item: menuSnapshot, in: store, anchor: anchor) { url, _ in presented.append(url) }
        XCTAssertEqual(blocked, .blocked(.missing(canRelink: true)))
        XCTAssertEqual(blocked.feedback?.offersLocate, true, "the notice offers Locate File")
        for reason: TrayShare.Blocked in [.missing(canRelink: false), .removed, .anchorUnavailable] {
            XCTAssertFalse(TrayShare.feedback(for: reason).offersLocate, "\(reason) has nothing to locate")
        }

        // Cancelled picker: nothing resumes, the row is untouched.
        XCTAssertEqual(TrayRelinkFlow.locate(item: menuSnapshot, in: store, pick: { _ in nil },
                                             thenResume: .share, perform: resume), .silent)
        // Wrong file: refused with its own notice, nothing resumes.
        guard case .message(let refusal) = TrayRelinkFlow.locate(item: menuSnapshot, in: store, pick: { _ in other },
                                                                 thenResume: .share, perform: resume)
        else { return XCTFail("a wrong pick must be refused") }
        XCTAssertFalse(refusal.offersLocate)
        XCTAssertTrue(resumed.isEmpty)
        XCTAssertTrue(presented.isEmpty)
        XCTAssertTrue(try XCTUnwrap(store.items.first { $0.id == itemID }).isMissing())

        // The real file: linked, then Share resumes once with the moved path.
        XCTAssertEqual(TrayRelinkFlow.locate(item: menuSnapshot, in: store, pick: { _ in moved },
                                             thenResume: .share, perform: resume), .cleared)
        XCTAssertEqual(resumed, [.share])
        XCTAssertEqual(presented.map(\.path), [moved.path])
        XCTAssertEqual(store.items.first { $0.id == itemID }?.pinned, true)

        // A plain Locate File (no blocked action) resumes nothing.
        XCTAssertEqual(TrayRelinkFlow.locate(item: menuSnapshot, in: store, pick: { _ in moved },
                                             thenResume: nil, perform: resume), .message(TrayRelinkFlow.notice(for: .notEligible)!),
                       "an already linked row is not eligible again")
        XCTAssertEqual(resumed.count, 1)

        // Resume re-verifies: the file is swapped between link and resume.
        let (_, copies2) = try makeFolders()
        let store2 = makeStore(copies2, "DroppyHarnessResume2", followsMoves: false)
        let second = root.appendingPathComponent("second.txt")
        let secondMoved = movedDir.appendingPathComponent("second.txt")
        try Data("second-bytes".utf8).write(to: second)
        store2.add([second])
        let secondID = try XCTUnwrap(store2.items.first?.id)
        store2.togglePin(id: secondID)
        let secondSnapshot = try XCTUnwrap(store2.items.first)
        let (window2, anchor2) = offscreenAnchor(for: secondID)
        defer { window2.close() }
        try FileManager.default.moveItem(at: second, to: secondMoved)
        var swappedPresented: [URL] = []
        XCTAssertEqual(TrayRelinkFlow.locate(item: secondSnapshot, in: store2, pick: { _ in secondMoved },
                                             thenResume: .share, perform: { _ in
            // Finder replaces the just-located file before the share runs.
            try? FileManager.default.removeItem(at: secondMoved)
            try? Data("impostor".utf8).write(to: secondMoved)
            let outcome = TrayShare.share(item: secondSnapshot, in: store2, anchor: anchor2) { url, _ in swappedPresented.append(url) }
            XCTAssertEqual(outcome, .blocked(.missing(canRelink: true)))
        }), .cleared)
        XCTAssertTrue(swappedPresented.isEmpty, "a resumed share still checks identity")
    }

    /// The tile's message line is one 66pt line of 7pt text: every full
    /// sentence used to be cut to its first few words. Each notice's
    /// headline must fit (shrinking at most to `minimumScale`) in English
    /// and pt-PT, and keep a non-empty full sentence for the tooltip and
    /// VoiceOver.
    func testEveryTileNoticeFitsItsLine() {
        let refusals: [ShelfTrayStore.RelinkResult] = [.wrongFile, .vanished, .alreadyInTray, .notAFile, .notEligible]
        let blocks: [TrayShare.Blocked] = [.missing(canRelink: true), .missing(canRelink: false), .removed, .anchorUnavailable]
        XCTAssertNil(TrayRelinkFlow.notice(for: .linked))
        defer { L10n.applyOverride(nil) }
        for locale in ["en", "pt-PT"] {
            L10n.applyOverride(locale)
            let notices = refusals.compactMap { TrayRelinkFlow.notice(for: $0) } + blocks.map { TrayShare.feedback(for: $0) }
            XCTAssertEqual(notices.count, refusals.count + blocks.count)
            for notice in notices {
                XCTAssertTrue(notice.fitsTile, "[\(locale)] too wide for the tile: \(notice.short)")
                XCTAssertFalse(notice.detail.isEmpty)
                XCTAssertNotEqual(notice.short, notice.detail, "[\(locale)] headline repeats the sentence: \(notice.short)")
            }
        }
        // The old behaviour, for contrast: a full sentence does not fit.
        XCTAssertFalse(TrayTileNotice(short: L10n.s("This file is missing. Choose Locate File… from the menu."),
                                      detail: "").fitsTile)
    }

    /// `followsMoves: false` stands in for entries saved before bookmarks,
    /// whose cross-folder moves still need Locate File.
    private func makeStore(_ copies: URL, _ domain: String, followsMoves: Bool = true) -> ShelfTrayStore {
        let (_, defaults) = TestDefaults.make("\(domain).\(UUID().uuidString)")
        return ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                              key: "basket.slot0.v1", copiesFolderName: "BasketCopies0",
                              moveTracker: followsMoves ? .live : .none)
    }

    /// A real, ordered-in window far off screen, fully transparent and
    /// ignoring the mouse: anchor visibility checks run for real while
    /// nothing appears or takes input.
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

    private func makeFolders() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copies = root.appendingPathComponent("copies", isDirectory: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        return (root, copies)
    }
}
