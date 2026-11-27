import XCTest
@testable import DroppyApp

@MainActor
final class SmallWinsTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testWhatsNewShowsOnlyForAnUnseenVersion() {
        XCTAssertTrue(WhatsNewCenter.shouldShow(current: "1.1+2", seen: nil))
        XCTAssertTrue(WhatsNewCenter.shouldShow(current: "1.1+2", seen: "1.0+1"))
        XCTAssertFalse(WhatsNewCenter.shouldShow(current: "1.1+2", seen: "1.1+2"))
        XCTAssertEqual(WhatsNewCenter.versionString(shortVersion: "1.1", build: "2"), "1.1+2")
    }

    func testClipboardClearCanUndoAndKeepsPinnedClips() {
        let domain = TestDefaults.make()
        let service = ClipboardService(startMonitoring: false, defaults: domain.defaults)
        let pinned = ClipboardItem(type: .all, text: "pin", isPinned: true)
        let gone = ClipboardItem(type: .all, text: "gone")
        service.addItem(pinned)
        service.addItem(gone)
        service.clearAll()
        XCTAssertTrue(service.canUndoClear)
        XCTAssertEqual(service.items.map(\.text), ["pin"])
        service.undoClear()
        XCTAssertFalse(service.canUndoClear)
        XCTAssertTrue(service.items.contains { $0.id == gone.id })
        XCTAssertTrue(service.items.contains { $0.id == pinned.id })
    }

    func testTrayClearCanUndoWithoutDeletingCopiesImmediately() {
        let domain = TestDefaults.make()
        let store = ShelfTrayStore(defaults: domain.defaults, key: "test.tray.undo")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8))
        defer { try? FileManager.default.removeItem(at: file) }
        store.add([file])
        XCTAssertEqual(store.items.count, 1)
        store.clear()
        XCTAssertTrue(store.canUndoClear)
        XCTAssertTrue(store.items.isEmpty)
        store.undoClear()
        XCTAssertFalse(store.canUndoClear)
        XCTAssertEqual(store.items.count, 1)
    }
}
