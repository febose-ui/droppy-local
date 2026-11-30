import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class SettingsWindowLifecycleTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var controller: SettingsWindowController!
    private var queuedMainWork: [SettingsWindowController.MainWork] = []
    private var windows: [SettingsWindow] = []

    override func setUp() {
        super.setUp()
        (suiteName, defaults) = TestDefaults.make()
        queuedMainWork = []
        windows = []
        controller = SettingsWindowController(
            store: DroppyStore(defaults: defaults),
            enqueueOnMain: { [weak self] work in self?.queuedMainWork.append(work) }
        )
    }

    override func tearDown() {
        for window in windows { window.close() }
        runQueuedMainWork()
        controller = nil
        windows = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testImmediateReopenBeforeDeferredCloseCleanupUsesReplacementAndKeepsModel() {
        controller.model.go(.clipboard)
        controller.model.search = "haptic"
        let first = prepareWindow()
        XCTAssertNotNil(first.contentViewController)

        first.close()
        XCTAssertEqual(queuedMainWork.count, 1, "willClose arrived synchronously and deferred one teardown")
        let second = prepareWindow()

        XCTAssertFalse(second === first, "reopening before deferred cleanup must build a replacement")
        XCTAssertNotNil(second.contentViewController)
        runQueuedMainWork()
        XCTAssertNil(first.contentViewController, "the deferred teardown still belongs to the closed window")
        XCTAssertNotNil(second.contentViewController, "the replacement keeps its live host")
        XCTAssertTrue(controller.prepareWindow() === second)
        XCTAssertEqual(controller.model.route, .clipboard)
        XCTAssertEqual(controller.model.search, "haptic")
    }

    func testStaleCloseCleanupCannotDetachReopenedWindow() {
        let first = prepareWindow()
        first.close()
        let second = prepareWindow()
        XCTAssertFalse(second === first)

        runQueuedMainWork()
        XCTAssertNil(first.contentViewController)
        XCTAssertNotNil(second.contentViewController)
        XCTAssertTrue(controller.prepareWindow() === second)
    }

    func testNormalCloseDefersThenTearsDownExactlyOnce() {
        let first = prepareWindow()
        first.close()
        XCTAssertEqual(queuedMainWork.count, 1)
        XCTAssertNotNil(first.contentViewController, "the pane tree survives the close callback itself")

        runQueuedMainWork()
        XCTAssertNil(first.contentViewController)
        XCTAssertTrue(queuedMainWork.isEmpty)

        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: first)
        XCTAssertTrue(queuedMainWork.isEmpty, "a repeated close notification for the old window is ignored")

        let replacement = prepareWindow()
        XCTAssertFalse(replacement === first)
        replacement.close()
        XCTAssertEqual(queuedMainWork.count, 1, "the replacement's ordinary close schedules its own single teardown")
        runQueuedMainWork()
        XCTAssertNil(replacement.contentViewController)
    }

    @discardableResult
    private func prepareWindow() -> SettingsWindow {
        let window = controller.prepareWindow()
        window.setFrameAutosaveName("")
        if !windows.contains(where: { $0 === window }) { windows.append(window) }
        return window
    }

    private func runQueuedMainWork() {
        while !queuedMainWork.isEmpty {
            queuedMainWork.removeFirst()()
        }
    }
}
