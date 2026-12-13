import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
enum LifecycleProbe {
    static func assertReleased<T: AnyObject>(
        _ label: String,
        make: () throws -> T,
        close: (T) -> Void = { _ in },
        file: StaticString = #filePath,
        line: UInt = #line
    ) rethrows {
        weak var weakObject: T?
        try autoreleasepool {
            let object = try make()
            weakObject = object
            close(object)
        }
        let deadline = Date().addingTimeInterval(2)
        while weakObject != nil, Date() < deadline {
            _ = autoreleasepool {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
        }
        XCTAssertNil(weakObject, "\(label) remained retained; inspect close observers, delegate references, tasks and view-controller parent/child edges", file: file, line: line)
    }
}

@MainActor
final class LifecycleProbeTests: XCTestCase {
    func testLazyContentPanelDropsContentAndReleases() {
        LifecycleProbe.assertReleased("lazy content panel") {
            let panel = LazyContentPanel(contentRect: NSRect(x: 0, y: 0, width: 160, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            panel.makeContent = { NSHostingView(rootView: Text("content")) }
            panel.mountContent()
            return panel
        } close: { panel in
            panel.orderOut(nil)
            panel.close()
        }
    }

    func testTransformControllersReleaseAfterClose() throws {
        LifecycleProbe.assertReleased("transform window controller") {
            TransformWindowController()
        } close: { controller in
            controller.close()
        }
    }

    func testNotificationObserverOwnerReleasesAfterInvalidate() {
        final class ObserverOwner: NSObject {
            var token: NSObjectProtocol?
            override init() {
                super.init()
                token = NotificationCenter.default.addObserver(forName: .init("LifecycleProbeTests"), object: nil, queue: nil) { _ in }
            }
            func invalidate() {
                if let token { NotificationCenter.default.removeObserver(token) }
                token = nil
            }
        }
        LifecycleProbe.assertReleased("notification observer owner") {
            ObserverOwner()
        } close: { owner in
            owner.invalidate()
        }
    }
}

@MainActor
final class WindowLifecycleExpansionTests: XCTestCase {
    private func host(_ text: String = "content") -> NSHostingView<Text> {
        NSHostingView(rootView: Text(text))
    }

    func testCommandCenterMenuPanelReleasesAfterClose() {
        LifecycleProbe.assertReleased("command center menu panel") {
            let panel = CommandCenterMenuPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.makeContent = { self.host() }
            panel.mountContent()
            return panel
        } close: { (panel: CommandCenterMenuPanel) in
            panel.orderOut(nil)
            panel.close()
        }
    }

    func testLauncherPanelReleasesAfterClose() {
        LifecycleProbe.assertReleased("launcher panel") {
            let center = LauncherCenter(defaults: TestDefaults.make("launcher-panel-life").defaults, appRecordsLoader: { [] })
            let panel = LauncherPanel(center: center)
            panel.mountContent()
            return panel
        } close: { (panel: LauncherPanel) in
            panel.orderOut(nil)
            panel.close()
        }
    }

    func testFloatingPlayerPanelReleasesAfterClose() {
        LifecycleProbe.assertReleased("floating player panel") {
            let panel = FloatingPlayerPanel()
            panel.mountContent()
            return panel
        } close: { (panel: FloatingPlayerPanel) in
            panel.orderOut(nil)
            panel.close()
        }
    }

    func testBasketPanelReleasesAfterClose() {
        LifecycleProbe.assertReleased("basket panel") {
            let model = BasketModel(store: ShelfTrayStore(defaults: TestDefaults.make("basket-panel-life").defaults, key: "basket.panel.lifecycle"))
            let panel = BasketPanel(model: model)
            panel.mountContent()
            return panel
        } close: { (panel: BasketPanel) in
            panel.orderOut(nil)
            panel.close()
        }
    }

    func testIntroControllerPanelReleasesAfterClose() {
        LifecycleProbe.assertReleased("intro panel") {
            IntroWindowController().prepare(openIsland: {}, openSettings: {})
        } close: { panel in
            panel.close()
        }
    }

    func testWhatsNewControllerPanelReleasesAfterClose() {
        LifecycleProbe.assertReleased("what's new panel") {
            WhatsNewWindowController().prepare(version: "test+1")
        } close: { panel in
            panel.close()
        }
    }

    func testNowPlayingLockControllerReleasesAfterHide() {
        LifecycleProbe.assertReleased("now playing lock controller") {
            let controller = NowPlayingLockWindowController()
            XCTAssertNotNil(controller.preparePanel().contentView)
            return controller
        } close: { controller in
            controller.hide()
        }
    }


    func testSettingsWindowControllerReleasesAfterOffscreenClose() {
        LifecycleProbe.assertReleased("settings window controller") {
            let controller = SettingsWindowController(store: DroppyStore(defaults: TestDefaults.make("settings-window-life").defaults))
            let window = controller.prepareWindow()
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            window.orderBack(nil)
            return controller
        } close: { controller in
            controller.prepareWindow().close()
        }
    }


    func testSettingsWindowItselfReleasesAfterOffscreenClose() {
        LifecycleProbe.assertReleased("settings window") {
            let controller = SettingsWindowController(store: DroppyStore(defaults: TestDefaults.make("settings-window-object-life").defaults))
            let window = controller.prepareWindow()
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            window.orderBack(nil)
            return window
        } close: { window in
            window.close()
        }
    }

    func testMCPApprovalControllerReleasesAfterFinish() {
        LifecycleProbe.assertReleased("MCP approval controller") {
            let controller = MCPApprovalController()
            controller.prepare("write test") { _ in }
            return controller
        } close: { controller in
            controller.finish(false)
        }
    }

    func testSharePanelControllerReleasesAfterDismiss() {
        LifecycleProbe.assertReleased("share panel controller") {
            SharePanelController()
        } close: { controller in
            controller.dismiss()
        }
    }

    func testCallPanelControllerReleasesAfterHide() {
        LifecycleProbe.assertReleased("call panel controller") {
            CallPanelController()
        } close: { controller in
            controller.hide()
        }
    }
}
