import AppKit
import XCTest
@testable import DroppyApp

/// Scripted drop/geometry checks for Lane 3 (2026-11-17 gap pass).
///
/// The pure geometry/hit-testing helpers live in `Windows/NotchPanel+Pointer.swift`
/// and `Windows/NotchPanel.swift`; everything here is driven in-process against a
/// NAMED pasteboard and a temporary folder. The general pasteboard is never used,
/// no window is shown, and no pointer/keyboard is driven. Multi-file load order is
/// already covered by `BugHuntRegressionTests.testDroppedFilesKeepTheirDropOrderWhateverOrderTheyLoad`
/// (the `DropLoads` helper); this file covers the drop-accept path feeding it.
@MainActor
final class DropAutomationTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    // MARK: - Geometry / hit testing (NotchPanel+Pointer.swift)

    /// `pointerHolds` is inclusive on every edge: the pointer pushed against the
    /// top of the screen sits exactly on the window's top edge, which `NSRect.contains`
    /// leaves out. That off-by-one made the island flicker open/closed.
    func testPointerHoldsIncludesEveryEdge() {
        let frame = NSRect(x: 100, y: 100, width: 200, height: 40)
        let onEdges = [
            NSPoint(x: 100, y: 100), NSPoint(x: 300, y: 140),
            NSPoint(x: 100, y: 140), NSPoint(x: 300, y: 100),
            NSPoint(x: 200, y: 120),
        ]
        for point in onEdges {
            XCTAssertTrue(NotchPanel.pointerHolds(point, frame: frame, margin: 0), "\(point) sits on the frame")
        }
        XCTAssertFalse(NotchPanel.pointerHolds(NSPoint(x: 99.5, y: 120), frame: frame, margin: 0))
        XCTAssertFalse(NotchPanel.pointerHolds(NSPoint(x: 200, y: 140.5), frame: frame, margin: 0))
    }

    /// The default margin keeps a pointer that wobbles just past an edge on the
    /// island, while a pointer clearly off it is still let go.
    func testPointerHoldsDefaultMarginKeepsAWobblingPointer() {
        let frame = NSRect(x: 100, y: 100, width: 200, height: 40)
        let margin = NotchPanel.leaveMargin
        XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: 100 - margin + 1, y: 120), frame: frame))
        XCTAssertFalse(NotchPanel.pointerHolds(NSPoint(x: 100 - margin - 1, y: 120), frame: frame))
    }

    /// A card that just shrank only holds the pointer for a moment after a tab
    /// switch, so an invisible area cannot keep the island open forever.
    func testVacatedAreaHoldsOnlyDirectlyAfterATabChange() {
        let now = Date()
        XCTAssertTrue(NotchPanel.vacatedAreaHolds(lastInteraction: now, now: now))
        XCTAssertTrue(NotchPanel.vacatedAreaHolds(lastInteraction: now.addingTimeInterval(-0.5), now: now))
        XCTAssertFalse(NotchPanel.vacatedAreaHolds(lastInteraction: now.addingTimeInterval(-1), now: now))
    }

    /// A hidden (external-display or hidden-in-app) pill must ignore clicks, yet
    /// the global pointer/hover geometry must still resolve so the visible island
    /// works. The click-through truth table is also covered in
    /// `BugHuntRegressionTests.testHiddenIslandsStopTakingClicks`.
    func testHiddenPillTakesNoClicksWhileHoverGeometryStillWorks() {
        XCTAssertTrue(NotchPanel.passesClicksThrough(hiddenForApp: true, hiddenOnExternal: false))
        XCTAssertTrue(NotchPanel.passesClicksThrough(hiddenForApp: false, hiddenOnExternal: true))
        XCTAssertFalse(NotchPanel.passesClicksThrough(hiddenForApp: false, hiddenOnExternal: false))

        let pill = NSRect(x: 700, y: 1040, width: 200, height: 40)
        XCTAssertTrue(NotchPanel.pointerHolds(NSPoint(x: 800, y: 1060), frame: pill, margin: 0),
                      "hover geometry is still computable for a hidden pill")
    }

    // MARK: - Finder-like drop (named pasteboard + temporary folder)

    private func makeDropFiles(count: Int = 4) throws -> (folder: URL, urls: [URL]) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyDrop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = (0..<count).map { folder.appendingPathComponent("file-\($0).txt") }
        for (index, url) in urls.enumerated() {
            try Data("file \(index)".utf8).write(to: url)
        }
        return (folder, urls)
    }

    /// Several file URLs on a named pasteboard round-trip in order, with no
    /// duplicates. This is the Finder-copy shape the drop-accept path consumes.
    func testNamedPasteboardCarriesSeveralFileURLsInOrderWithoutDuplicates() throws {
        let (folder, urls) = try makeDropFiles()
        defer { try? FileManager.default.removeItem(at: folder) }

        let board = TestDefaults.pasteboard()
        board.clearContents()
        XCTAssertTrue(board.writeObjects(urls as [NSURL]))
        let read = (board.readObjects(forClasses: [NSURL.self], options: nil) as? [NSURL]) ?? []
        XCTAssertEqual(read.map(\.path), urls.map(\.path))
        XCTAssertEqual(Set(read.map(\.path)).count, urls.count, "no duplicate paths")
    }

    /// The ordered drop-accept helper (`[NSItemProvider].loadFileURLs`, backed by
    /// `DropLoads`) yields every file in drop order. This is the path Quick Actions
    /// and the Converter use for a multi-file drop.
    func testDropProvidersLoadEveryFileURLInOrder() async throws {
        let (folder, urls) = try makeDropFiles()
        defer { try? FileManager.default.removeItem(at: folder) }

        let providers = try urls.map { try XCTUnwrap(NSItemProvider(contentsOf: $0)) }
        let done = expectation(description: "file URLs loaded")
        var loaded: [URL]?
        _ = providers.loadFileURLs { loaded = $0; done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
        // loadObject can return a symlink-resolved path (/var -> /private/var);
        // the unique file names still verify order and completeness.
        XCTAssertEqual(loaded?.map(\.lastPathComponent), urls.map(\.lastPathComponent))
    }

    /// `ClipboardService.acceptDrop` is the island/Clips drop path. Driven with a
    /// named pasteboard and a temporary folder (no live window), it accepts every
    /// distinct file and never stores a repeated file twice.
    ///
    /// Note: `acceptDrop` appends each URL as its load completes, so the *stored*
    /// order is not guaranteed; order is preserved by the `DropLoads` helper above
    /// and in `BugHuntRegressionTests`. Wiring `acceptDrop` through that helper is
    /// a gap in `ClipboardService.swift` (not owned by this lane).
    func testAcceptDropSeesEveryFileOnceWithNoDuplicates() async throws {
        let (folder, urls) = try makeDropFiles()
        defer { try? FileManager.default.removeItem(at: folder) }

        let defaults = TestDefaults.make().defaults
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        // A repeated URL simulates the same file arriving twice in one drop; the
        // accept path must not add a second clip for it.
        let dropped = urls + [urls[1]]
        let providers = try dropped.map { try XCTUnwrap(NSItemProvider(contentsOf: $0)) }

        XCTAssertTrue(service.acceptDrop(providers))
        for _ in 0..<200 where service.items.count < urls.count {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(Set(service.items.map { ($0.fileURLs.first?.lastPathComponent) ?? $0.text }),
                       Set(urls.map(\.lastPathComponent)), "every distinct file is accepted")
        XCTAssertEqual(service.items.count, urls.count, "a repeated file is not stored twice")
    }
}
