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
