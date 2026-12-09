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
}
