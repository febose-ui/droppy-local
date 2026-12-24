import AppKit
import PDFKit
import QuickLookUI
import XCTest
@testable import DroppyApp

/// Real-window lifecycle verification for `FilePreviewWindow` + `QLPreviewView`:
/// isolated `UserDefaults` and pasteboard, synthetic same-basename PDFs in two
/// folders, real AppKit `PreviewHostWindow`, Space fullscreen, same-basename
/// switch while fullscreen, settings reload while open, Escape exit/close, and reopen.
@MainActor
final class FilePreviewLifecycleTests: XCTestCase {
    private let scratchDir: String? = ProcessInfo.processInfo.environment["DROPPY_PREVIEW_CAPTURE_DIR"]

    override func tearDown() async throws {
        FilePreviewWindow.shared.window?.close()
        FilePreviewWindow.shared.defaults = .droppy
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    private func makePDF(at url: URL, banner: String, color: NSColor) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw NSError(domain: "PDFTest", code: 1)
        }
        var box = pageRect
        ctx.beginPage(mediaBox: &box)
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: 36, y: 520, width: 540, height: 220))
        ctx.endPage()
        ctx.closePDF()

        let doc = PDFDocument(data: data as Data)!
        let annotation = PDFAnnotation(bounds: CGRect(x: 60, y: 600, width: 480, height: 80), forType: .freeText, withProperties: nil)
        annotation.contents = banner
        annotation.font = .boldSystemFont(ofSize: 36)
        annotation.color = .clear
        annotation.fontColor = .white
        doc.page(at: 0)?.addAnnotation(annotation)
        XCTAssertTrue(doc.write(to: url))
    }

    private func pumpRunLoop(until predicate: () -> Bool, timeout: TimeInterval = 5.0) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate(), Date() < deadline {
            while let event = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    private func captureWindowIfRequested(_ window: NSWindow?, name: String) {
        guard let dir = scratchDir, let window else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (dir as NSString).appendingPathComponent(name)
        if let rootView = window.contentView?.superview ?? window.contentView,
           let rep = rootView.bitmapImageRepForCachingDisplay(in: rootView.bounds) {
            rootView.cacheDisplay(in: rootView.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    private func sendEscapeKey(to window: NSWindow) {
        let down = NSEvent.keyEvent(
            with: .keyDown,
            location: NSPoint(x: 10, y: 10),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        )!
        // Exercise the exact AppKit window event path (performKeyEquivalent -> keyDown -> cancelOperation).
        if !window.performKeyEquivalent(with: down) {
            window.sendEvent(down)
        }
    }

    private func requireRealWindowTests() throws {
        guard ProcessInfo.processInfo.environment["DROPPY_REAL_WINDOW_TESTS"] == "1" else {
            throw XCTSkip("Real AppKit fullscreen transitions are opt-in; set DROPPY_REAL_WINDOW_TESTS=1")
        }
    }

    func testPreviewWindowStateMachineEscapeTransitionsWithoutRealFullscreen() {
        let machine = PreviewWindowStateMachine()
        XCTAssertEqual(machine.phase, .windowed)
        XCTAssertEqual(machine.escapeAction(), .close)

        XCTAssertTrue(machine.beginPendingFullScreenEntry())
        XCTAssertEqual(machine.phase, .pendingFullScreenEntry)
        XCTAssertEqual(machine.escapeAction(), .cancelPendingFullScreenEntryAndClose)
        machine.cancelPendingFullScreenEntry()
        XCTAssertEqual(machine.phase, .windowed)

        XCTAssertTrue(machine.beginPendingFullScreenEntry())
        XCTAssertTrue(machine.finishPendingFullScreenEntry())
        XCTAssertEqual(machine.phase, .enteringFullScreen)
        machine.didEnterFullScreen()
        XCTAssertEqual(machine.phase, .fullScreen)
        XCTAssertEqual(machine.escapeAction(), .exitFullScreen)

        machine.willExitFullScreen()
        XCTAssertEqual(machine.phase, .exitingFullScreen)
        XCTAssertEqual(machine.escapeAction(), .waitForFullScreenExit)
        machine.didExitFullScreen()
        XCTAssertEqual(machine.phase, .windowed)
        XCTAssertEqual(machine.escapeAction(), .close)
    }

    func testPreviewWindowStateMachineFailureTransitionsWithoutRealFullscreen() {
        let machine = PreviewWindowStateMachine()
        machine.beginFullScreenEntry()
        XCTAssertEqual(machine.phase, .enteringFullScreen)
        machine.didFailToEnterFullScreen()
        XCTAssertEqual(machine.phase, .windowed)

        machine.beginFullScreenEntry()
        machine.didEnterFullScreen()
        machine.willExitFullScreen()
        machine.didFailToExitFullScreen()
        XCTAssertEqual(machine.phase, .fullScreen)
        XCTAssertEqual(machine.escapeAction(), .exitFullScreen)

        machine.willExitFullScreen()
        machine.didExitFullScreen()
        machine.close()
        XCTAssertEqual(machine.phase, .closed)
        XCTAssertFalse(machine.beginPendingFullScreenEntry(), "closed state stays closed until reset")
        machine.reset()
        XCTAssertEqual(machine.phase, .windowed)
        XCTAssertTrue(machine.beginPendingFullScreenEntry())
    }

    func testFilePreviewWindowIgnoresStaleWindowWillCloseNotification() {
        let dummy = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        FilePreviewWindow.shared.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: dummy))
        XCTAssertNil(FilePreviewWindow.shared.window)
    }

    func testRealPreviewWindowPDFSequenceFromTodaysFiles() throws {
        guard AppRuntime.review == nil else {
            throw XCTSkip("Requires non-ReviewTrayRoute runtime to instantiate live PreviewHostWindow")
        }
        try requireRealWindowTests()
        let app = NSApplication.shared
        let originalPolicy = app.activationPolicy()
        defer { app.setActivationPolicy(originalPolicy) }
        app.finishLaunching()

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("droppy-pdf-lifecycle-\(UUID().uuidString)", isDirectory: true)
        let pdfA = tempRoot.appendingPathComponent("folderA/shared-report.pdf")
        let pdfB = tempRoot.appendingPathComponent("folderB/shared-report.pdf")
        try makePDF(at: pdfA, banner: "PDF A — FOLDER A", color: .systemRed)
        try makePDF(at: pdfB, banner: "PDF B — FOLDER B", color: .systemBlue)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let defaults = TestDefaults.make().defaults
        let pasteboard = TestDefaults.pasteboard()
        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: pasteboard)
        clipboard.addFiles([pdfA, pdfB])

        // 0. Both PDFs appear in Today's Files (via IslandFilesView helper & view init)
        let filesView = IslandFilesView(clipboard: clipboard, island: IslandState())
        _ = filesView.body
        let todays = IslandFilesView.todaysFiles(from: clipboard.items)
        let fileURLs = Set(todays.flatMap(\.fileURLs).map(\.standardizedFileURL))
        XCTAssertTrue(fileURLs.contains(pdfA.standardizedFileURL))
        XCTAssertTrue(fileURLs.contains(pdfB.standardizedFileURL))
        XCTAssertEqual(todays.map { IslandFilesView.displayName(for: $0) }, ["shared-report.pdf", "shared-report.pdf"])

        // Start in Droppy's default .accessory policy with isolated defaults
        app.setActivationPolicy(.accessory)
        defaults.set(false, forKey: SettingsKey.dockIcon)
        FilePreviewWindow.shared.defaults = defaults

        // 1. Open PDF A from Today's Files
        FilePreviewWindow.shared.show(pdfA)
        let windowA = try XCTUnwrap(FilePreviewWindow.shared.window)
        pumpRunLoop(until: { windowA.isVisible && windowA.isKeyWindow }, timeout: 2.0)
        XCTAssertTrue(windowA.isVisible)
        XCTAssertTrue(windowA.isKeyWindow, "Opening PDF A must make preview window key")
        XCTAssertEqual(FilePreviewWindow.shared.previewItemURL?.standardizedFileURL, pdfA.standardizedFileURL)
        XCTAssertFalse(windowA.styleMask.contains(.fullScreen))
        XCTAssertEqual(NSApp.windows.filter { $0.className.contains("PreviewHostWindow") && $0.isVisible }.count, 1)
        captureWindowIfRequested(windowA, name: "01-open-pdf-a.png")

        // 2. Enter fullscreen
        var didEnterFullScreen = false
        var didExitFullScreen = false
        let enterToken = NotificationCenter.default.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: windowA, queue: nil) { _ in
            Task { @MainActor in didEnterFullScreen = true }
        }
        let exitToken = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: windowA, queue: nil) { _ in
            Task { @MainActor in didExitFullScreen = true }
        }
        defer {
            NotificationCenter.default.removeObserver(enterToken)
            NotificationCenter.default.removeObserver(exitToken)
        }
        windowA.toggleFullScreen(nil)
        pumpRunLoop(until: { didEnterFullScreen && windowA.styleMask.contains(.fullScreen) }, timeout: 6.0)
        // Allow QLPreviewView compositor frame to settle before screenshot
        pumpRunLoop(until: { false }, timeout: 0.4)
        XCTAssertTrue(didEnterFullScreen)
        XCTAssertTrue(windowA.styleMask.contains(.fullScreen), "Window must enter real macOS fullscreen")
        XCTAssertTrue(FilePreviewWindow.shared.isFullScreen)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)
        XCTAssertEqual(FilePreviewWindow.shared.previewItemURL?.standardizedFileURL, pdfA.standardizedFileURL)
        captureWindowIfRequested(windowA, name: "02-fullscreen-pdf-a.png")

        // 3. Switch to PDF B with the SAME basename from a different folder while fullscreen
        FilePreviewWindow.shared.show(pdfB)
        pumpRunLoop(until: { FilePreviewWindow.shared.previewItemURL?.standardizedFileURL == pdfB.standardizedFileURL }, timeout: 2.0)
        pumpRunLoop(until: { false }, timeout: 0.4)
        XCTAssertTrue(windowA === FilePreviewWindow.shared.window, "Switching PDFs must reuse the active preview window")
        XCTAssertEqual(FilePreviewWindow.shared.previewItemURL?.standardizedFileURL, pdfB.standardizedFileURL,
                       "Preview must switch cleanly from folderA/shared-report.pdf to folderB/shared-report.pdf")
        XCTAssertEqual(windowA.representedURL?.standardizedFileURL, pdfB.standardizedFileURL,
                       "Window representedURL must disambiguate same-basename switch")
        XCTAssertTrue(windowA.styleMask.contains(.fullScreen), "Switching PDFs must preserve fullscreen")
        XCTAssertEqual(NSApp.windows.filter { $0.className.contains("PreviewHostWindow") && $0.isVisible }.count, 1)
        captureWindowIfRequested(windowA, name: "03-fullscreen-pdf-b.png")

        // 4. Simulate Settings apply while preview is open & fullscreen
        defaults.set(true, forKey: SettingsKey.dockIcon)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        defaults.set(false, forKey: SettingsKey.dockIcon)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        pumpRunLoop(until: { false }, timeout: 0.2)
        XCTAssertTrue(windowA.styleMask.contains(.fullScreen))
        XCTAssertTrue(FilePreviewWindow.shared.isFullScreen)
        XCTAssertEqual(NSApp.activationPolicy(), .regular,
                       "Settings apply must not downgrade activation policy while preview is fullscreen")
        XCTAssertEqual(FilePreviewWindow.shared.previewItemURL?.standardizedFileURL, pdfB.standardizedFileURL)

        // 5. Exit fullscreen with Escape
        sendEscapeKey(to: windowA)
        pumpRunLoop(until: { didExitFullScreen && !windowA.styleMask.contains(.fullScreen) }, timeout: 6.0)
        XCTAssertTrue(didExitFullScreen, "Escape in fullscreen must complete fullscreen exit")
        XCTAssertFalse(windowA.styleMask.contains(.fullScreen), "Escape in fullscreen must exit fullscreen without closing")
        XCTAssertNotNil(FilePreviewWindow.shared.window, "Window remains open in windowed mode after Escape exits fullscreen")
        XCTAssertEqual(FilePreviewWindow.shared.previewItemURL?.standardizedFileURL, pdfB.standardizedFileURL)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory, "Exiting fullscreen must restore .accessory policy")
        pumpRunLoop(until: { windowA.isKeyWindow }, timeout: 1.0)
        XCTAssertTrue(windowA.isKeyWindow, "Preview window must keep key focus after exiting fullscreen")
        pumpRunLoop(until: { false }, timeout: 0.3)
        captureWindowIfRequested(windowA, name: "04-exited-fullscreen-pdf-b.png")

        // 6. Close with Escape in windowed mode
        sendEscapeKey(to: windowA)
        pumpRunLoop(until: { FilePreviewWindow.shared.window == nil }, timeout: 2.0)
        XCTAssertNil(FilePreviewWindow.shared.window, "Escape in windowed mode must close preview window")
        XCTAssertFalse(FilePreviewWindow.shared.isFullScreen)
        XCTAssertTrue(NSApp.windows.filter { $0.className.contains("PreviewHostWindow") && $0.isVisible }.isEmpty,
                      "No stale preview window may remain visible after close")

        // 7. Reopen PDF A and confirm clean windowed state & no duplicates
        FilePreviewWindow.shared.show(pdfA)
        let reopened = try XCTUnwrap(FilePreviewWindow.shared.window)
        pumpRunLoop(until: { reopened.isVisible && reopened.isKeyWindow }, timeout: 2.0)
        XCTAssertFalse(reopened === windowA, "Closed preview must allocate fresh window on reopen")
        XCTAssertTrue(reopened.isVisible)
        XCTAssertTrue(reopened.isKeyWindow)
        XCTAssertFalse(reopened.styleMask.contains(.fullScreen))
        XCTAssertEqual(FilePreviewWindow.shared.previewItemURL?.standardizedFileURL, pdfA.standardizedFileURL)
        XCTAssertEqual(FilePreviewWindow.shared.previewItemURL?.standardizedFileURL, reopened.representedURL?.standardizedFileURL)
        XCTAssertEqual(NSApp.windows.filter { $0.className.contains("PreviewHostWindow") && $0.isVisible }.count, 1)
        captureWindowIfRequested(reopened, name: "05-reopened-pdf-a.png")

        reopened.close()
        XCTAssertNil(FilePreviewWindow.shared.window)
    }

    func testEscapeMidFullscreenExitAndDockToggleWhileFullscreenRegressions() throws {
        guard AppRuntime.review == nil else {
            throw XCTSkip("Requires non-ReviewTrayRoute runtime to instantiate live PreviewHostWindow")
        }
        try requireRealWindowTests()
        let app = NSApplication.shared
        let originalPolicy = app.activationPolicy()
        defer { app.setActivationPolicy(originalPolicy) }
        app.finishLaunching()

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("droppy-pdf-reg-\(UUID().uuidString)", isDirectory: true)
        let pdfA = tempRoot.appendingPathComponent("folderA/shared-report.pdf")
        try makePDF(at: pdfA, banner: "PDF A", color: .systemGreen)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: SettingsKey.dockIcon)
        app.setActivationPolicy(.regular)
        FilePreviewWindow.shared.defaults = defaults

        FilePreviewWindow.shared.show(pdfA)
        let window = try XCTUnwrap(FilePreviewWindow.shared.window)
        var didEnter = false
        var didExit = false
        let enterTok = NotificationCenter.default.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: nil) { _ in
            Task { @MainActor in didEnter = true }
        }
        let exitTok = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: nil) { _ in
            Task { @MainActor in didExit = true }
        }
        defer {
            NotificationCenter.default.removeObserver(enterTok)
            NotificationCenter.default.removeObserver(exitTok)
        }

        window.toggleFullScreen(nil)
        pumpRunLoop(until: { didEnter && window.styleMask.contains(.fullScreen) }, timeout: 6.0)
        XCTAssertTrue(didEnter)

        // Toggle Dock icon OFF while fullscreen; window stays .regular until fullscreen exits
        defaults.set(false, forKey: SettingsKey.dockIcon)
        XCTAssertEqual(app.activationPolicy(), .regular)

        // Press Escape to begin exit, then immediately press Escape again mid-transition
        sendEscapeKey(to: window)
        sendEscapeKey(to: window)
        XCTAssertNotNil(FilePreviewWindow.shared.window, "Second Escape mid-exit transition must not close the preview prematurely")

        pumpRunLoop(until: { didExit && !window.styleMask.contains(.fullScreen) }, timeout: 6.0)
        XCTAssertTrue(didExit)
        XCTAssertNotNil(FilePreviewWindow.shared.window, "Window stays open after mid-exit transition settles")
        XCTAssertEqual(app.activationPolicy(), .accessory, "Exiting fullscreen must apply deferred dockIcon=false preference")

        // Now windowed & settled: Escape closes cleanly
        sendEscapeKey(to: window)
        pumpRunLoop(until: { FilePreviewWindow.shared.window == nil }, timeout: 2.0)
        XCTAssertNil(FilePreviewWindow.shared.window)
        XCTAssertTrue(NSApp.windows.filter { $0.className.contains("PreviewHostWindow") && $0.isVisible }.isEmpty)
    }
}
