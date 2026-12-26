import AppKit
import Combine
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

    func testLazyContentPanelCloseUnmountsWithoutOrderOut() {
        let panel = LazyContentPanel(contentRect: NSRect(x: 0, y: 0, width: 160, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.makeContent = { NSHostingView(rootView: Text("content")) }
        panel.mountContent()
        XCTAssertTrue(panel.isContentMounted)
        panel.close()
        XCTAssertFalse(panel.isContentMounted, "direct close() must unmount lazy SwiftUI content")
    }

    func testTransformControllersReleaseAfterClose() throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lifecycle-transform-\(UUID().uuidString).txt")
        try Data("transform".utf8).write(to: fixture)
        defer { try? FileManager.default.removeItem(at: fixture) }
        var closedPanel: NSPanel?
        LifecycleProbe.assertReleased("transform window controller") {
            let controller = TransformWindowController()
            let panel = controller.prepare([fixture])
            XCTAssertNotNil(panel)
            XCTAssertNotNil(panel?.contentViewController)
            panel?.alphaValue = 0
            panel?.hasShadow = false
            panel?.ignoresMouseEvents = true
            panel?.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            panel?.orderBack(nil)
            closedPanel = panel
            return controller
        } close: { controller in
            controller.close()
        }
        XCTAssertNil(closedPanel?.contentViewController)
        XCTAssertNil(closedPanel?.delegate)
    }

    func testTransformControllerReopenAfterCloseRebuildsPanelAndReleases() throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lifecycle-transform-reopen-\(UUID().uuidString).txt")
        try Data("transform-reopen".utf8).write(to: fixture)
        defer { try? FileManager.default.removeItem(at: fixture) }
        var firstPanel: NSPanel?
        var secondPanel: NSPanel?
        LifecycleProbe.assertReleased("transform window controller reopen") {
            let controller = TransformWindowController()
            let first = controller.prepare([fixture])
            first?.alphaValue = 0
            first?.hasShadow = false
            first?.ignoresMouseEvents = true
            first?.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            first?.orderBack(nil)
            firstPanel = first
            controller.close()
            XCTAssertNil(first?.contentViewController)
            XCTAssertNil(first?.delegate)

            let second = controller.prepare([fixture])
            XCTAssertNotNil(second)
            XCTAssertFalse(second === first)
            XCTAssertNotNil(second?.contentViewController)
            second?.alphaValue = 0
            second?.hasShadow = false
            second?.ignoresMouseEvents = true
            second?.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            second?.orderBack(nil)
            secondPanel = second
            return controller
        } close: { controller in
            controller.close()
        }
        XCTAssertNil(firstPanel?.contentViewController)
        XCTAssertNil(secondPanel?.contentViewController)
        XCTAssertNil(secondPanel?.delegate)
    }

    func testTransformControllerIgnoresStaleWindowWillCloseNotification() throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lifecycle-transform-stale-\(UUID().uuidString).txt")
        try Data("transform-stale".utf8).write(to: fixture)
        defer { try? FileManager.default.removeItem(at: fixture) }
        LifecycleProbe.assertReleased("transform stale close guard") {
            let controller = TransformWindowController()
            let panel = controller.prepare([fixture])
            let unrelated = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
            unrelated.isReleasedWhenClosed = false
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: unrelated))
            XCTAssertNotNil(panel?.contentViewController, "unrelated close notifications must not tear down the active panel")
            unrelated.close()
            return controller
        } close: { controller in
            controller.close()
        }
    }

    func testTransformControllerRepeatedPrepareCloseAndUnorderedCloseRelease() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lifecycle-transform-repeat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sample.txt")
        try Data("transform".utf8).write(to: file)

        let controller = TransformWindowController()
        for cycle in 0..<5 {
            try LifecycleProbe.assertReleased("transform panel cycle \(cycle)") {
                let panel = try XCTUnwrap(controller.prepare([file]))
                if cycle.isMultiple(of: 2) {
                    panel.alphaValue = 0
                    panel.hasShadow = false
                    panel.ignoresMouseEvents = true
                    panel.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
                    panel.orderBack(nil)
                }
                return panel
            } close: { _ in
                controller.close()
            }
        }
    }

    func testTransformRunResetIgnoresStaleCompletion() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lifecycle-transform-run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("item.txt")
        try Data("hello".utf8).write(to: file)

        let run = TransformRun(urls: [file])
        let task = run.start(.zip, folder: folder)
        run.reset()
        await task.value
        XCTAssertTrue(run.phase.isIdle, "reset() must prevent a stale completion from overwriting idle phase")
        XCTAssertNil(run.progress)
        XCTAssertTrue(run.progressHistory.isEmpty)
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


    func testDropRecipesControllerReleasesAfterClose() {
        LifecycleProbe.assertReleased("drop recipes window controller") {
            let defaults = TestDefaults.make("drop-recipes-life").defaults
            let store = DropRecipeStore(defaults: defaults)
            let history = DropRecipeHistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("drop-recipes-life-\(UUID().uuidString).json"))
            let session = DropRecipeSession(store: store, historyStore: history, revealOutputs: { _ in })
            let controller = DropRecipesWindowController(store: store, session: session, historyStore: history, onOpenSettings: {})
            _ = controller.makeRootView()
            return controller
        } close: { controller in
            controller.close()
        }
    }

    func testDropRecipesPreparedPanelIgnoresStaleCloseAndReleases() {
        LifecycleProbe.assertReleased("drop recipes prepared panel") {
            let defaults = TestDefaults.make("drop-recipes-prepared").defaults
            let store = DropRecipeStore(defaults: defaults)
            let history = DropRecipeHistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("drop-recipes-prepared-\(UUID().uuidString).json"))
            let session = DropRecipeSession(store: store, historyStore: history, revealOutputs: { _ in })
            let controller = DropRecipesWindowController(store: store, session: session, historyStore: history, onOpenSettings: {})
            controller.prepare()
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: NSWindow()))
            controller.prepare()
            return controller
        } close: { controller in
            controller.close()
        }
    }

    func testPopoverAndHostingControllerReleaseAfterClose() {
        LifecycleProbe.assertReleased("popover") {
            let popover = NSPopover()
            popover.contentViewController = NSHostingController(rootView: Text("popover"))
            return popover
        } close: { popover in
            popover.close()
        }
        LifecycleProbe.assertReleased("hosting controller") {
            NSHostingController(rootView: Text("host"))
        }
    }

    func testCombineTimerDispatchSourceAndClosureOwnersReleaseAfterInvalidate() {
        final class CombineOwner {
            var token: AnyCancellable?
            var count = 0
            init() {
                token = NotificationCenter.default.publisher(for: .init("LifecycleProbeCombine")).sink { [self] _ in count += 1 }
            }
            func invalidate() { token?.cancel(); token = nil }
        }
        LifecycleProbe.assertReleased("combine observer owner") { CombineOwner() } close: { $0.invalidate() }

        final class TimerOwner: @unchecked Sendable {
            var timer: Timer?
            var count = 0
            init() {
                timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [self] _ in count += 1 }
            }
            func invalidate() { timer?.invalidate(); timer = nil }
        }
        LifecycleProbe.assertReleased("timer owner") { TimerOwner() } close: { $0.invalidate() }

        final class SourceOwner {
            var source: DispatchSourceTimer?
            var count = 0
            init() {
                let source = DispatchSource.makeTimerSource(queue: .main)
                source.setEventHandler { [self] in count += 1 }
                source.schedule(deadline: .now() + 60)
                source.resume()
                self.source = source
            }
            func invalidate() {
                source?.setEventHandler {}
                source?.cancel()
                source = nil
            }
        }
        LifecycleProbe.assertReleased("dispatch source owner") { SourceOwner() } close: { $0.invalidate() }

        final class ClosureOwner {
            var work: (() -> Void)?
            var count = 0
            init() { work = { [self] in count += 1 } }
            func invalidate() { work = nil }
        }
        LifecycleProbe.assertReleased("long-lived closure owner") { ClosureOwner() } close: { $0.invalidate() }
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

@MainActor
final class IslandPageLifecycleTests: XCTestCase {
    @MainActor private struct PageFixture {
        let defaults = TestDefaults.make("island-page-life").defaults
        let store: DroppyStore
        let clipboard: ClipboardService
        let calendar: CalendarService
        let island: IslandState
        let recipeStore: DropRecipeStore

        init() {
            calendar = CalendarService()
            island = IslandState()
            store = DroppyStore(defaults: defaults)
            clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
            recipeStore = DropRecipeStore(defaults: defaults)
        }
    }

    private func assertHostingReleases<V: View>(_ label: String, _ root: V, width: CGFloat = 640, height: CGFloat = 360) {
        LifecycleProbe.assertReleased(label) {
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            return host
        }
    }

    func testPopulatedIslandPageHostingViewsRelease() {
        let fixture = PageFixture()
        SnapshotRenderer.addClipFixtures(to: fixture.clipboard)
        assertHostingReleases("usage page host", IslandUsageView(island: fixture.island, previewReport: .empty(window: .today)))
        assertHostingReleases("today page host", IslandTodayView(store: fixture.store, calendar: fixture.calendar, open: { _ in }))
        assertHostingReleases("homework page host", IslandHomeworkView(store: fixture.store, calendar: fixture.calendar, island: fixture.island))
        assertHostingReleases("notes page host", IslandNotesView(store: fixture.store, island: fixture.island))
        assertHostingReleases("files page host", IslandFilesView(clipboard: fixture.clipboard, island: fixture.island, recipeStore: fixture.recipeStore))
        assertHostingReleases("clips page host", IslandClipboardView(clipboard: fixture.clipboard, island: fixture.island, saveToNotes: { _ in }))
        assertHostingReleases("agents page host", IslandAgentsView(island: fixture.island))
        assertHostingReleases("shelf music page host", ShelfMusicPage(accent: DroppyUI.accent))
    }

    func testTransformBasketLauncherAndCommandCenterHostingViewsRelease() {
        let fixture = PageFixture()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lifecycle-transform.txt")
        try? Data("transform".utf8).write(to: file)
        assertHostingReleases("transform sheet host", TransformSheet(urls: [file], onClose: {}), width: 480, height: 560)
        assertHostingReleases("basket host", BasketView(model: BasketModel(store: ShelfTrayStore(defaults: fixture.defaults, key: "basket.host.lifecycle"))), width: 264, height: 180)
        assertHostingReleases("launcher host", LauncherView(center: LauncherCenter(defaults: fixture.defaults, appRecordsLoader: { [] }), onClose: {}), width: 520, height: 340)
        assertHostingReleases("command center host", CommandCenterBoard(store: fixture.store), width: 680, height: 400)
    }

    func testResourceServicesDeinitCleanlyWithoutExplicitStop() {
        let fixture = PageFixture()
        LifecycleProbe.assertReleased("DownloadObserver") {
            DownloadObserver { _, _, _ in }
        }
        LifecycleProbe.assertReleased("TrackedFolders") {
            TrackedFolders(defaults: fixture.defaults, onTrayFiles: { _ in }, onFiles: { _ in })
        }
        LifecycleProbe.assertReleased("BreatherService") {
            BreatherService(defaults: fixture.defaults)
        }
        LifecycleProbe.assertReleased("LauncherFileSearch") {
            LauncherFileSearch()
        }
        LifecycleProbe.assertReleased("MCPLoopbackListener") {
            let listener = MCPLoopbackListener { data in data }
            _ = listener.start()
            return listener
        }
    }
}
