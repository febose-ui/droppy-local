import AppKit
import XCTest
@testable import DroppyApp

@MainActor
final class SettingsWindowLifecycleTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var controller: SettingsWindowController!

    override func setUp() {
        super.setUp()
        (suiteName, defaults) = TestDefaults.make()
        controller = SettingsWindowController(store: DroppyStore(defaults: defaults))
    }

    override func tearDown() {
        controller?.prepareWindow().close()
        controller = nil
        TestDefaults.removeAll()
        super.tearDown()
    }

    /// Settings is the app's one reusable ordinary window, not a transient
    /// panel. Reopening uses the same native window and hosting tree; otherwise
    /// every close/open cycle pays (and fragments) the cost of rebuilding the
    /// full navigation and pane graph.
    func testCloseAndReopenReusesWindowHostingTreeAndModel() {
        controller.model.go(.clipboard)
        controller.model.search = "haptic"
        let first = prepareWindow()
        let firstHost = first.contentViewController

        first.close()
        let second = prepareWindow()

        XCTAssertTrue(second === first)
        XCTAssertNotNil(second.contentViewController)
        XCTAssertTrue(second.contentViewController === firstHost)
        XCTAssertEqual(controller.model.route, .clipboard)
        XCTAssertEqual(controller.model.search, "haptic")
    }

    func testRepeatedCloseDoesNotCreateReplacementOrDuplicateObservers() {
        let first = prepareWindow()
        first.close()
        first.close()
        XCTAssertTrue(controller.prepareWindow() === first)
        XCTAssertNotNil(first.contentViewController)
    }

    @discardableResult
    private func prepareWindow() -> SettingsWindow {
        let window = controller.prepareWindow()
        window.setFrameAutosaveName("")
        return window
    }
}
