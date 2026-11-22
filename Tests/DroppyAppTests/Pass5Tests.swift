import XCTest
@testable import DroppyApp

/// Pass 5 — integration of passes 3 + 4: fixes found only on the combined
/// tree. Each regression gets a pinning test.
@MainActor
final class Pass5Tests: XCTestCase {

    private func makeFile(named name: String = "p5-\(UUID().uuidString).txt") throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pass5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent(name)
        try Data("x".utf8).write(to: file)
        return (root, file)
    }

    // MARK: - dead floating-tray machinery is gone

    /// The "Sync floating tray" switch fed `shelf.floatingTray.v1`, a store no
    /// surface has displayed since the Tray page was removed. A store mutation
    /// must now write only its own key — nothing mirrors anywhere.
    func testStoreMutationWritesOnlyItsOwnKey() throws {
        let (root, file) = try makeFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let copies = root.appendingPathComponent("Copies", isDirectory: true)
        let defaults = TestDefaults.make().defaults

        let slot = ShelfTrayStore(defaults: defaults, copiesFolder: copies,
                                  key: "basket.slot0.v1", copiesFolderName: "BasketCopies0")
        slot.add([file])

        XCTAssertNotNil(defaults.data(forKey: "basket.slot0.v1"))
        for dead in ["shelf.tray.v1", "shelf.floatingTray.v1",
                     "basket.slot0.v1.folders", "shelf.tray.v1.folders"] {
            XCTAssertNil(defaults.data(forKey: dead), "\(dead) must stay unwritten")
        }
    }

    /// Deliveries park in a slot and touch no floating/main tray key — this
    /// is what the URL command, Finder service, tracked folders and MCP reach.
    func testDeliveryWritesNoFloatingOrMainTrayKeys() throws {
        let (root, file) = try makeFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = TestDefaults.make().defaults

        _ = BasketDelivery.add([file], defaults: defaults)

        XCTAssertEqual(BasketDelivery.persistedItems(slot: 0, in: defaults).map(\.path), [file.path])
        XCTAssertNil(defaults.data(forKey: "shelf.tray.v1"))
        XCTAssertNil(defaults.data(forKey: "shelf.floatingTray.v1"))
        XCTAssertNil(defaults.data(forKey: "settings.shelf.traySync"))
    }

    /// The removed sync wrote copies under `FloatingTrayCopies` — leftovers
    /// stay cleanable like the legacy `TrayCopies` folder.
    func testCleanerStillOffersTheFloatingTrayCopiesFolder() {
        XCTAssertTrue(CleanerAllowList.isAllowed(relativePath: "FloatingTrayCopies", root: .applicationSupport))
        XCTAssertTrue(CleanerAllowList.isAllowed(relativePath: "TrayCopies", root: .applicationSupport))
    }

    // MARK: - basket screen pick includes every edge

    /// `NSMouseInRect` leaves out a rect's min-Y edge in y-up coordinates, so
    /// a pointer resting on the very bottom of a display matched no screen
    /// and the basket fell back to the main one — wrong display for the
    /// screen furthest down. The pick is the same inclusive `pointerHolds`
    /// the island's pointer tests use.
    func testScreenPickIncludesEveryDisplayEdge() {
        let main = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let side = NSRect(x: 1920, y: -120, width: 1920, height: 1200)
        // A pointer on the side display's bottom edge: bottom = minY in y-up.
        let bottomEdge = NSPoint(x: 2000, y: side.minY)
        XCTAssertEqual(BasketPanel.screenIndex(containing: bottomEdge, in: [main, side]), 1)
        XCTAssertFalse(NSMouseInRect(bottomEdge, side, false),
                       "the old test really did miss that edge — the seam matters")
        let inside = NSPoint(x: 5, y: 5)
        XCTAssertEqual(BasketPanel.screenIndex(containing: inside, in: [main, side]), 0)
    }
}
