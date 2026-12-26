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

    func testCloseClearsTransientSheetAndToastWhilePreservingNavigationAndFilters() {
        controller.model.go(.store)
        controller.model.search = "clipboard"
        controller.model.storeQuery = "lyrics"
        controller.model.storeFilter = .droppy
        controller.model.shortcutSheet = .shelf
        controller.model.show("Saved")
        let first = prepareWindow()

        first.close()
        XCTAssertNil(controller.model.shortcutSheet)
        XCTAssertNil(controller.model.toast)
        XCTAssertEqual(controller.model.route, .store)
        XCTAssertEqual(controller.model.search, "clipboard")
        XCTAssertEqual(controller.model.storeQuery, "lyrics")
        XCTAssertEqual(controller.model.storeFilter, .droppy)
        XCTAssertTrue(controller.prepareWindow() === first)
    }

    func testProgrammaticCloseClearsTransientStateAndCancelsStaleToast() async {
        let first = prepareWindow()
        controller.model.shortcutSheet = .clipboard
        controller.model.show("First toast")

        controller.close()
        XCTAssertNil(controller.model.shortcutSheet)
        XCTAssertNil(controller.model.toast)

        // Closing cancels the previous toast task so it cannot clear a new toast
        // triggered immediately after reopening.
        controller.model.show("Second toast")
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(controller.model.toast, "Second toast")
        XCTAssertTrue(controller.prepareWindow() === first)
    }

    func testStaleWindowWillCloseNotificationDoesNotClearActiveTransientUI() {
        _ = prepareWindow()
        controller.model.shortcutSheet = .basket
        controller.model.show("Keep me")
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: other))
        XCTAssertEqual(controller.model.shortcutSheet, .basket)
        XCTAssertEqual(controller.model.toast, "Keep me")
        other.close()
    }

    func testBackStackRemainsBoundedAcrossRepeatedNavigation() {
        let routes = SettingsRoute.allCases
        for step in 0..<200 {
            controller.model.go(routes[step % routes.count])
        }
        XCTAssertLessThanOrEqual(controller.model.backHistoryCount, 64)
        XCTAssertTrue(controller.model.canGoBack)
    }

    @discardableResult
    private func prepareWindow() -> SettingsWindow {
        let window = controller.prepareWindow()
        window.setFrameAutosaveName("")
        return window
    }
}
