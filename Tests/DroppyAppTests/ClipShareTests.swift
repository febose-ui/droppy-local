import AppKit
import XCTest
@testable import DroppyApp

/// Share… on a file clip is decided when it is chosen: the clip is looked up
/// by id and every file re-verified, so a context menu left open while a
/// file moves never hands the share sheet a stale or replaced file.
/// Disposable files, named pasteboards and an off-screen, mouse-ignoring
/// window only; `present` is captured, so no picker shows and nothing is
/// shared (the live picker check below is opt-in).
@MainActor
final class ClipShareTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Red before the fix (the menu's URLs were fixed when it opened)

    /// The menu opened while the file was the original; it was then replaced
    /// at its path. The menu's own URLs now point at the replacement, which
    /// is what `ShareLink(items:)` handed the picker. Share must not.
    func testOldMenuAfterReplacementNeverReachesThePicker() async throws {
        let fx = try await fixture(["report.txt"])
        let menuItem = fx.item
        let menuURLs = try XCTUnwrap(menuItem.verifiedFileURLs, "the menu offered Share")

        try replace(fx.files[0], in: fx.dir)
        XCTAssertEqual(try Data(contentsOf: menuURLs[0]), Data("REPLACEMENT".utf8),
                       "what the old menu would have shared")
        var presented: [[URL]] = []
        let outcome = ClipShare.share(menuItem, in: fx.service, anchor: fx.anchor) { urls, _ in presented.append(urls) }
        XCTAssertEqual(outcome, .blocked(.missing))
        XCTAssertEqual(presented, [], "the picker never opens")
        XCTAssertEqual(fx.board.string(forType: .string), "keep fixture", "the clipboard is untouched")
    }

    /// The clip was removed while its menu was open.
    func testRemovedClipIsNotShared() async throws {
        let fx = try await fixture(["report.txt"])
        let menuItem = fx.item
        fx.service.removeItem(menuItem)

        var presented: [[URL]] = []
        let outcome = ClipShare.share(menuItem, in: fx.service, anchor: fx.anchor) { urls, _ in presented.append(urls) }
        XCTAssertEqual(outcome, .blocked(.removed))
        XCTAssertEqual(presented, [])
        XCTAssertEqual(try Data(contentsOf: fx.files[0]), Data("ORIGINAL report.txt".utf8), "the file is untouched")
    }

    /// One member of a group replaced: nothing is shared, not the rest of
    /// the group and not the replacement.
    func testGroupWithOneMismatchSharesNothing() async throws {
        let fx = try await fixture(["a.txt", "b.txt", "c.txt"])
        let menuItem = fx.item
        XCTAssertEqual(menuItem.verifiedFileURLs, fx.files)

        try replace(fx.files[1], in: fx.dir)
        var presented: [[URL]] = []
        let outcome = ClipShare.share(menuItem, in: fx.service, anchor: fx.anchor) { urls, _ in presented.append(urls) }
        XCTAssertEqual(outcome, .blocked(.missing))
        XCTAssertEqual(presented, [], "no partial group, no stand-in")
    }

    // MARK: - Fresh clips

    /// The file at the path was replaced and then copied again: the clip
    /// (same id) now records that file, so the old menu's Share… offers it,
    /// once. The second-copy regression in `ClipboardFileIdentityTests` is
    /// the same capture path.
    func testFreshSamePathCaptureSharesTheCurrentFileOnce() async throws {
        let fx = try await fixture(["report.txt"])
        let menuItem = fx.item
        try replace(fx.files[0], in: fx.dir)
        let again = try await capture(fx.files, service: fx.service, board: fx.board)
        XCTAssertEqual(again.id, menuItem.id)
        XCTAssertEqual(again.fileIDs?.first, FileIdentity.current(for: fx.files[0]))

        var presented: [[URL]] = []
        var anchors: [NSView] = []
        let outcome = ClipShare.share(menuItem, in: fx.service, anchor: fx.anchor) { urls, view in
            presented.append(urls); anchors.append(view)
        }
        XCTAssertEqual(outcome, .presented)
        XCTAssertEqual(presented, [fx.files], "exactly once, the clip's current file")
        XCTAssertTrue(anchors.first === fx.anchor)
    }

    /// The control: an untouched group is offered whole, in order, once.
    func testValidGroupSharesEveryFileOnce() async throws {
        let fx = try await fixture(["a.txt", "b.txt"])
        var presented: [[URL]] = []
        let outcome = ClipShare.share(fx.item, in: fx.service, anchor: fx.anchor) { urls, _ in presented.append(urls) }
        XCTAssertEqual(outcome, .presented)
        XCTAssertEqual(presented, [fx.files])
    }

    /// Only a visible anchor armed for this clip is used.
    func testAnchorMustBeLiveAndForThisClip() async throws {
        let fx = try await fixture(["report.txt"])
        var calls = 0
        XCTAssertEqual(ClipShare.share(fx.item, in: fx.service, anchor: nil) { _, _ in calls += 1 },
                       .blocked(.anchorUnavailable))
        fx.anchor.clipID = UUID()
        XCTAssertEqual(ClipShare.share(fx.item, in: fx.service, anchor: fx.anchor) { _, _ in calls += 1 },
                       .blocked(.anchorUnavailable))
        fx.anchor.clipID = fx.item.id
        fx.anchor.isHidden = true
        XCTAssertEqual(ClipShare.share(fx.item, in: fx.service, anchor: fx.anchor) { _, _ in calls += 1 },
                       .blocked(.anchorUnavailable))
        XCTAssertEqual(calls, 0)

        let anchors = ClipShare.Anchors()
        let view = ClipShare.AnchorView()
        view.clipID = fx.item.id
        anchors.register(view, for: fx.item.id)
        XCTAssertTrue(anchors.view(for: fx.item.id) === view)
        view.clipID = UUID()   // the view was reused for another clip
        XCTAssertNil(anchors.view(for: fx.item.id))
    }

    // MARK: - Live picker (opt-in)

    /// The real `NSSharingServicePicker`, from an off-screen anchor in this
    /// test process: opens once with the clip's file, closes itself after a
    /// second, nothing chosen; for a replaced file it is never asked. No
    /// effect on the installed app, the active clipboard or focus beyond
    /// what the picker itself does.
    ///
    ///     DROPPY_LIVE_CLIPS=1 swift test --filter ClipShareTests/testLiveSharePickerOpensOnceForAFreshClipOnly
    func testLiveSharePickerOpensOnceForAFreshClipOnly() async throws {
        guard ProcessInfo.processInfo.environment["DROPPY_LIVE_CLIPS"] == "1" else {
            throw XCTSkip("live Mac check; set DROPPY_LIVE_CLIPS=1")
        }
        let fx = try await fixture(["a.txt", "b.txt"])
        let (fresh, freshCalls, freshProbe) = liveShare(fx.item, in: fx.service, anchor: fx.anchor)
        print("live clips (fresh): outcome:", fresh, "present calls:", freshCalls, "picker asked:", freshProbe.asked,
              "items:", freshProbe.items.map(\.lastPathComponent), "chosen:", freshProbe.chosen)
        XCTAssertEqual(fresh, .presented)
        XCTAssertEqual(freshCalls, 1)
        XCTAssertEqual(freshProbe.asked, 1)
        XCTAssertEqual(freshProbe.items, fx.files)
        XCTAssertTrue(freshProbe.chosen.allSatisfy { $0 == "none" }, "no service was chosen")

        try replace(fx.files[0], in: fx.dir)
        let (stale, staleCalls, staleProbe) = liveShare(fx.item, in: fx.service, anchor: fx.anchor)
        print("live clips (replaced): outcome:", stale, "present calls:", staleCalls, "picker asked:", staleProbe.asked)
        XCTAssertEqual(stale, .blocked(.missing))
        XCTAssertEqual(staleCalls, 0)
        XCTAssertEqual(staleProbe.asked, 0)
    }

    private func liveShare(_ item: ClipboardItem, in service: ClipboardService,
                           anchor: NSView) -> (ClipShare.Outcome, Int, ClipPickerProbe) {
        let probe = ClipPickerProbe()
        var calls = 0
        let outcome = ClipShare.share(item, in: service, anchor: anchor) { urls, view in
            calls += 1
            let picker = NSSharingServicePicker(items: urls)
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
        let dir: URL
        let files: [URL]
        let board: NSPasteboard
        let service: ClipboardService
        let item: ClipboardItem
        let anchor: ClipShare.AnchorView
    }

    /// Files copied on a named pasteboard and captured, plus an armed
    /// anchor in an ordered-in, transparent window far off screen.
    private func fixture(_ names: [String]) async throws -> Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipShare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        folders.append(dir)
        let files = names.map { dir.appendingPathComponent($0) }
        for file in files { try Data("ORIGINAL \(file.lastPathComponent)".utf8).write(to: file) }
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults, pasteboard: board)
        let item = try await capture(files, service: service, board: board)
        board.clearContents()
        board.setString("keep fixture", forType: .string)

        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 120, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        let anchor = ClipShare.AnchorView(frame: NSRect(x: 0, y: 0, width: 108, height: 108))
        anchor.clipID = item.id
        window.contentView?.addSubview(anchor)
        window.orderFrontRegardless()
        windows.append(window)
        return Fixture(dir: dir, files: files, board: board, service: service, item: item, anchor: anchor)
    }

    private func capture(_ urls: [URL], service: ClipboardService, board: NSPasteboard) async throws -> ClipboardItem {
        board.clearContents()
        XCTAssertTrue(board.writeObjects(urls as [NSURL]))
        service.checkPasteboard()
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.pendingCaptures, 0)
        return try XCTUnwrap(service.items.first)
    }

    /// Move the original away and put a different file at its path.
    private func replace(_ url: URL, in dir: URL) throws {
        let away = dir.appendingPathComponent("Away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: away.appendingPathComponent(url.lastPathComponent))
        try Data("REPLACEMENT".utf8).write(to: url)
    }
}

/// Records what the real share picker was asked to show; never picks.
private final class ClipPickerProbe: NSObject, NSSharingServicePickerDelegate {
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
