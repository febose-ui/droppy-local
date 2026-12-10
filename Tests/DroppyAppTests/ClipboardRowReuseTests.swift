import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class ClipboardRowReuseTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        windows.forEach { $0.close() }
        windows.removeAll()
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testInsertingOneClipDoesNotRebuildExistingRows() async throws {
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: TestDefaults.pasteboard())
        let base = Date()
        service.items = (0..<80).map { index in
            ClipboardItem(type: .all, text: "existing clip \(index)", date: base.addingTimeInterval(Double(80 - index)))
        }
        let probe = ClipRowBuildProbe()
        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        let root = AnyView(
            IslandClipboardView(clipboard: service, island: IslandState(), layoutOverride: "Classic")
                .padding(18)
                .environment(\.colorScheme, .dark)
                .environment(\.clipRowBuildProbe, probe)
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)

        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let initiallyBuilt = probe.counts.keys.sorted { probe.count(for: $0) < probe.count(for: $1) }
        XCTAssertFalse(initiallyBuilt.isEmpty, "the hosted classic list must build at least one visible row")
        probe.reset()

        let inserted = ClipboardItem(type: .all, text: "newest inserted clip", date: base.addingTimeInterval(200))
        service.recordCapture(inserted)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let rebuiltExisting = initiallyBuilt.filter { probe.count(for: $0) > 0 }
        print("CLIP_ROW_INSERT_PROOF initially_visible=\(initiallyBuilt.count) rebuilt_existing=\(rebuiltExisting.count) inserted_builds=\(probe.count(for: inserted.id)) total_builds=\(probe.total)")
        XCTAssertEqual(probe.count(for: inserted.id), 1, "the inserted row builds once")
        XCTAssertEqual(rebuiltExisting, [], "existing row identities and inputs are unchanged, so their bodies are not rebuilt")
    }

    func testCardHeaderChipDropsTheAgeBeforeItTruncatesAtLargeType() {
        let previous = DroppyUI.typeScale
        defer { DroppyUI.typeScale = previous }

        func chip(ago: String?, scale: CGFloat) -> ClipCardHeaderChip {
            ClipCardHeaderChip(label: "Text", ago: ago, icon: nil, ink: .white, fill: .white, scale: scale)
        }
        func size(_ view: some View) -> CGSize {
            NSHostingView(rootView: view.environment(\.colorScheme, .dark)).fittingSize
        }

        DroppyUI.typeScale = 1.0
        let defaultFull = size(chip(ago: "2 min. ago", scale: 1))
        XCTAssertLessThanOrEqual(defaultFull.width, ClipCardHeaderChip.availableWidth(),
                                 "at default type the full kind · age pill has to fit, as it does in the shipped cards")

        DroppyUI.typeScale = 1.47
        let xlargeFull = size(chip(ago: "2 min. ago", scale: 1.47))
        let xlargeKind = size(chip(ago: nil, scale: 1.47))
        let available = ClipCardHeaderChip.availableWidth()
        XCTAssertGreaterThan(xlargeFull.width, available,
                             "at accessibility type the timestamp cannot share the pill with the kind")
        XCTAssertLessThanOrEqual(xlargeKind.width, available,
                                 "the kind-only variant still fits, so ViewThatFits can fall back to it")
        XCTAssertGreaterThan(xlargeKind.height, defaultFull.height - 0.5,
                             "the pill grows with Dynamic Type instead of clipping its scaled caption")
    }

    func testClipCardGridInsertAndClipKindThroughput() async throws {
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: TestDefaults.pasteboard())
        let base = Date()
        service.items = (0..<500).map { index in
            ClipboardItem(type: .all, text: "existing card clip \(index) with enough text to test preview and link detection",
                          date: base.addingTimeInterval(Double(500 - index)))
        }
        let probe = ClipRowBuildProbe()
        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        let root = AnyView(
            IslandClipboardView(clipboard: service, island: IslandState(), layoutOverride: "New clipboard")
                .padding(18)
                .environment(\.colorScheme, .dark)
                .environment(\.clipRowBuildProbe, probe)
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)

        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let initiallyBuilt = probe.counts.keys.sorted { probe.count(for: $0) < probe.count(for: $1) }
        XCTAssertFalse(initiallyBuilt.isEmpty, "the hosted card grid must build visible cards")
        probe.reset()

        let insertStart = CFAbsoluteTimeGetCurrent()
        var insertedIDs: [UUID] = []
        for idx in 0..<20 {
            let item = ClipboardItem(type: .all, text: "inserted clip \(idx)", date: base.addingTimeInterval(Double(600 + idx)))
            insertedIDs.append(item.id)
            service.recordCapture(item)
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        let insertMs = (CFAbsoluteTimeGetCurrent() - insertStart) * 1_000
        let rebuiltExisting = initiallyBuilt.filter { probe.count(for: $0) > 0 }
        XCTAssertEqual(rebuiltExisting, [], "existing card identities and inputs are unchanged, so their bodies are not rebuilt")
        for id in insertedIDs {
            XCTAssertEqual(probe.count(for: id), 1, "each inserted card builds once")
        }

        let items5k = (0..<5_000).map { ClipboardItem(type: .all, text: "Sample text item number \($0) without any URL prefix", date: base) }
        var linkCount = 0
        let kindStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<5 {
            for item in items5k {
                if case .link = ClipKind.of(item) { linkCount += 1 }
            }
        }
        let kindMs = (CFAbsoluteTimeGetCurrent() - kindStart) * 1_000
        XCTAssertEqual(ClipKind.of(ClipboardItem(type: .all, text: "  HTTP://example.com/path  ")), .link)
        XCTAssertEqual(ClipKind.of(ClipboardItem(type: .all, text: "https://getdroppy.app")), .link)
        XCTAssertEqual(ClipKind.of(ClipboardItem(type: .all, text: "not a url")), .text)
        print(String(format: "CLIP_CARD_BENCH insert20_ms=%.2f clipkind_5x5k_ms=%.2f rebuilt_existing=%d linkCount=%d",
                     insertMs, kindMs, rebuiltExisting.count, linkCount))
    }
}

extension ClipboardRowReuseTests {
    /// Escape in the Clips search should clear a live query before it leaves
    /// the field; the next Escape then reaches the island root and closes it.
    func testEscapeInTheClipSearchClearsTheQueryFirst() async throws {
        XCTAssertEqual(IslandClipboardView.escapeAction(query: "alpha"), .clearQuery)
        XCTAssertEqual(IslandClipboardView.escapeAction(query: ""), .resignFocus)

        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: TestDefaults.pasteboard())
        service.items = [ClipboardItem(type: .all, text: "alpha clip")]
        service.searchQuery = "alpha"

        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        let hosting = NSHostingView(rootView: IslandClipboardView(clipboard: service, island: IslandState())
            .padding(18)
            .environment(\.colorScheme, .dark))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))

        guard let field = Self.firstTextField(in: hosting) else {
            return XCTFail("the Clips search must be a real NSTextField")
        }
        window.makeFirstResponder(field)
        try await Task.sleep(for: .milliseconds(60))
        Self.sendEscape(to: window)
        try await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(service.searchQuery, "", "Escape clears the live search instead of closing the island")
        window.orderOut(nil)
    }

    private static func firstTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField { return field }
        for subview in view.subviews {
            if let field = firstTextField(in: subview) { return field }
        }
        return nil
    }

    private static func sendEscape(to window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false, keyCode: 53
        ) else { return }
        window.sendEvent(event)
    }
}

extension ClipboardRowReuseTests {
    /// ⌘F on the Clips page focuses the search field, so keyboard-only use
    /// doesn't have to click it.
    func testCommandFFocusesTheClipSearchField() async throws {
        let service = ClipboardService(startMonitoring: false, defaults: TestDefaults.make().defaults,
                                       pasteboard: TestDefaults.pasteboard())
        service.items = [ClipboardItem(type: .all, text: "alpha clip")]
        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        let hosting = NSHostingView(rootView: IslandClipboardView(clipboard: service, island: IslandState())
            .padding(18)
            .environment(\.colorScheme, .dark))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))

        guard let field = Self.firstTextField(in: hosting) else {
            return XCTFail("the Clips search must be a real NSTextField")
        }
        window.makeFirstResponder(hosting)
        try await Task.sleep(for: .milliseconds(40))

        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            characters: "f", charactersIgnoringModifiers: "f",
            isARepeat: false, keyCode: 3
        ) else { return XCTFail("could not build ⌘F") }
        XCTAssertTrue(window.performKeyEquivalent(with: event), "the Clips page answers ⌘F")
        try await Task.sleep(for: .milliseconds(120))

        XCTAssertTrue(window.firstResponder is NSTextView,
                      "⌘F makes the search field's editor the first responder")
        XCTAssertTrue((window.firstResponder as? NSTextView)?.delegate === field,
                      "the focused editor belongs to the Clips search field")
        window.orderOut(nil)
    }
}
