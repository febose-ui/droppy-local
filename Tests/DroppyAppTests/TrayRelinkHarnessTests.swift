import AppKit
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
                                   key: key, copiesFolderName: "BasketCopies0")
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
                                      key: key, copiesFolderName: "BasketCopies0")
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
                                      key: key, copiesFolderName: "BasketCopies0")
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
                                   key: key, copiesFolderName: "BasketCopies0")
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
                                      key: key, copiesFolderName: "BasketCopies0")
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
                                      key: key, copiesFolderName: "BasketCopies0")
        let row = try XCTUnwrap(relinked.items.first { $0.id == firstID })
        XCTAssertEqual(row.path, movedFirst.path)
        XCTAssertEqual(try Data(contentsOf: row.url), Data("alpha-bytes".utf8))
        print("live harness: all three panels behaved as expected")
    }

    /// The action boundary itself: a SourceView armed while the file was
    /// valid must not dispatch the old path after the file is moved and
    /// replaced — `actionURLs()` re-verifies through the provider. Healthy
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
                                   key: key, copiesFolderName: "BasketCopies0")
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
    /// exactly the current verified URL — the live path for healthy and
    /// relinked rows — and never the stale/replaced one. Quick Look,
    /// Share with Droppy and drag previews share the same resolver.
    func testSharePresentationReceivesOnlyVerifiedURL() throws {
        let (root, copies) = try makeFolders()
        let original = root.appendingPathComponent("share.txt")
        let movedDir = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let moved = movedDir.appendingPathComponent("share.txt")
        try Data("share-bytes".utf8).write(to: original)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)

        let (_, defaults) = TestDefaults.make("DroppyHarnessShare.\(UUID().uuidString)")
        let key = "basket.slot0.v1"
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                   key: key, copiesFolderName: "BasketCopies0")
        store.add([original])
        let itemID = try XCTUnwrap(store.items.first?.id)
        store.togglePin(id: itemID)
        // The rendered snapshot the menu was built from.
        let rendered = try XCTUnwrap(store.items.first)
        let anchor = NSView()
        var presented: [URL] = []

        // Healthy: the picker receives the verified URL.
        TrayShare.share(item: rendered, in: store, anchor: anchor) { url, _ in presented.append(url) }
        XCTAssertEqual(presented.map(\.path), [original.path])

        // Move the file away and replace the old path with different
        // bytes — the rendered item still points at the old path.
        try FileManager.default.moveItem(at: original, to: moved)
        try Data("impostor".utf8).write(to: original)
        TrayShare.share(item: rendered, in: store, anchor: anchor) { url, _ in presented.append(url) }
        XCTAssertEqual(presented.map(\.path), [original.path],
                       "a stale/replaced path is never presented")
        XCTAssertNil(TrayShare.verifiedURL(for: rendered, in: store),
                     "the shared resolver also gates Quick Look and Share with Droppy")

        // Relink the real file: the next share gets the fresh path even
        // though the rendered snapshot still holds the old one.
        let row = try XCTUnwrap(store.items.first { $0.id == itemID })
        XCTAssertEqual(TrayRelinkFlow.run(item: row, in: store, pick: { _ in moved }), .cleared)
        TrayShare.share(item: rendered, in: store, anchor: anchor) { url, _ in presented.append(url) }
        XCTAssertEqual(presented.map(\.path), [original.path, moved.path],
                       "a relinked row shares its current verified path")

        // Row removed entirely: nothing is presented.
        store.remove(try XCTUnwrap(store.items.first))
        TrayShare.share(item: rendered, in: store, anchor: anchor) { url, _ in presented.append(url) }
        XCTAssertEqual(presented.count, 2)
    }

    private func makeFolders() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copies = root.appendingPathComponent("copies", isDirectory: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        return (root, copies)
    }
}
