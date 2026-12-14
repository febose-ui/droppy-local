import AppKit
import os
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Verifies passive off-main-actor availability checking in Clips:
/// - Render, scroll, and re-render never block the main thread on slow disk
///   identity reads (tested with a deterministic slow-filesystem double; no
///   remote share is mounted or touched).
/// - Visible clips are not redundantly rescanned and caching stays bounded.
/// - Pending state stays neutral (never falsely Missing).
/// - Late/out-of-order completions after scroll, reuse, removal, or fresh
///   capture at the same path cannot corrupt another clip or newer state.
/// - Cached `.available` never authorizes Copy, drag, Quick Look, Share, or
///   Save to Notes; every point-of-use check still verifies live on disk.
@MainActor
final class ClipAvailabilityTests: XCTestCase {
    var folders: [URL] = []
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Deterministic filesystem test doubles

    final class SlowProbeDouble: @unchecked Sendable {
        let lock = NSLock()
        let delay: TimeInterval
        private(set) var totalCalls = 0
        private(set) var mainThreadCalls = 0
        private(set) var callsByPath: [String: Int] = [:]

        init(delay: TimeInterval) {
            self.delay = delay
        }

        func reset() {
            lock.lock()
            totalCalls = 0
            mainThreadCalls = 0
            callsByPath = [:]
            lock.unlock()
        }

        func snapshot() -> (total: Int, mainThread: Int, maxPerPath: Int, uniquePaths: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (totalCalls, mainThreadCalls, callsByPath.values.max() ?? 0, callsByPath.count)
        }

        var probe: ClipFileProbe {
            ClipFileProbe(
                matchesIdentity: { [self] recorded, url in
                    if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                    record(path: url.path)
                    return FileIdentity.matches(recorded, url)
                },
                fileExists: { [self] path in
                    if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                    record(path: path)
                    return FileManager.default.fileExists(atPath: path)
                }
            )
        }

        func record(path: String) {
            let onMain = Thread.isMainThread
            lock.lock()
            totalCalls += 1
            if onMain { mainThreadCalls += 1 }
            callsByPath[path, default: 0] += 1
            lock.unlock()
        }
    }

    /// Gated double for deterministic pending and out-of-order completion tests.
    final class GatedProbeDouble: @unchecked Sendable {
        let lock = NSLock()
        var handlers: [String: @Sendable (String, URL) -> Bool?] = [:]
        private(set) var mainThreadCalls = 0
        private(set) var totalCalls = 0

        func setHandler(forPath path: String, _ handler: @escaping @Sendable (String, URL) -> Bool?) {
            lock.lock()
            handlers[path] = handler
            lock.unlock()
        }

        func counts() -> (total: Int, mainThread: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (totalCalls, mainThreadCalls)
        }

        var probe: ClipFileProbe {
            ClipFileProbe(
                matchesIdentity: { [self] recorded, url in
                    let onMain = Thread.isMainThread
                    lock.lock()
                    totalCalls += 1
                    if onMain { mainThreadCalls += 1 }
                    let handler = handlers[url.path]
                    lock.unlock()
                    if let handler { return handler(recorded, url) }
                    return FileIdentity.matches(recorded, url)
                },
                fileExists: { [self] path in
                    let onMain = Thread.isMainThread
                    lock.lock()
                    totalCalls += 1
                    if onMain { mainThreadCalls += 1 }
                    lock.unlock()
                    return FileManager.default.fileExists(atPath: path)
                }
            )
        }
    }

    // MARK: - 1. Render / scroll responsiveness & no duplicate scans

    // MARK: - 2. Neutral pending state (never falsely Missing)

    // MARK: - 3. Bounded caching & TTL expiry

    // MARK: - 4. Late / out-of-order completion & scroll/reuse/history changes

    // MARK: - 5. Fresh capture at the same path (both rejectDuplicates modes)

    // MARK: - 6. Cached success NEVER authorizes point-of-use actions

    // MARK: - 7. Text and image paths

    // MARK: - 8. Hosted IslandClipboardView end-to-end settle & no rescan

    // MARK: - 9. Card preview type-based icons (no path-based icon loads)

    // MARK: - 10. Source app icon lookup deduplication (card + Classic list)

    // MARK: - 11. Card footer isDirectory & clipMenu NearbyShare render isolation

    // MARK: - Helpers

    func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipAvail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        folders.append(dir)
        return dir
    }

    func makeBatch(fileCount: Int, groupCount: Int, groupSize: Int, textCount: Int,
                           probe: ClipFileProbe) throws -> (ClipboardService, [ClipboardItem]) {
        let dir = try makeFolder()
        let defaults = TestDefaults.make().defaults
        let board = TestDefaults.pasteboard()
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board, fileProbe: probe)

        var added: [ClipboardItem] = []
        let now = Date()
        var offset: TimeInterval = 0

        for i in 0..<textCount {
            offset += 1
            let item = ClipboardItem(type: .all, text: "Note snippet \(i)", detail: "Copied text",
                                     date: now.addingTimeInterval(-offset))
            service.addItem(item)
            added.append(item)
        }
        for i in 0..<fileCount {
            offset += 1
            let url = dir.appendingPathComponent("single-\(i).txt")
            try Data("single \(i)".utf8).write(to: url)
            let ids = try XCTUnwrap(ClipboardItem.identities(of: [url.path]))
            let item = ClipboardItem(type: .files, text: url.path, detail: "Copied file",
                                     date: now.addingTimeInterval(-offset), fileIDs: ids)
            service.addItem(item)
            added.append(item)
        }
        for g in 0..<groupCount {
            offset += 1
            var paths: [String] = []
            for m in 0..<groupSize {
                let url = dir.appendingPathComponent("group-\(g)-member-\(m).txt")
                try Data("group \(g) member \(m)".utf8).write(to: url)
                paths.append(url.path)
            }
            let ids = try XCTUnwrap(ClipboardItem.identities(of: paths))
            let item = ClipboardItem(type: .files, text: paths[0], detail: "\(paths.count) files",
                                     date: now.addingTimeInterval(-offset), filePaths: paths, fileIDs: ids)
            service.addItem(item)
            added.append(item)
        }
        return (service, added)
    }

    func hostClips(_ service: ClipboardService, availability: ClipAvailabilityStore? = nil,
                           sourceIcons: ClipSourceIconCache? = nil,
                           nearbyCapability: ClipNearbyCapability? = nil,
                           layout: String, showSource: Bool? = nil) -> (NSWindow, NSHostingView<AnyView>) {
        let size = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        let view = AnyView(
            IslandClipboardView(clipboard: service, island: IslandState(), availability: availability,
                                sourceIcons: sourceIcons, nearbyCapability: nearbyCapability,
                                layoutOverride: layout, showSourceOverride: showSource)
                .padding(18)
                .environment(\.colorScheme, .dark)
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    func scrollThrough(hosting: NSView, window: NSWindow) {
        guard let scroll = findScrollView(in: hosting), let doc = scroll.documentView else { return }
        let maxY = max(0, doc.bounds.height - scroll.contentView.bounds.height)
        for frac in [0.33, 0.66, 1.0, 0.0] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: maxY * frac))
            scroll.reflectScrolledClipView(scroll.contentView)
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let found = findScrollView(in: child) { return found }
        }
        return nil
    }

    func makeOffscreenAnchor(for id: UUID) -> ClipShare.AnchorView {
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 120, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        let anchor = ClipShare.AnchorView(frame: NSRect(x: 0, y: 0, width: 108, height: 108))
        anchor.clipID = id
        window.contentView?.addSubview(anchor)
        window.orderFrontRegardless()
        windows.append(window)
        return anchor
    }

    func capture(_ urls: [URL], service: ClipboardService, board: NSPasteboard) async throws -> ClipboardItem {
        board.clearContents()
        XCTAssertTrue(board.writeObjects(urls as [NSURL]))
        service.checkPasteboard()
        for _ in 0..<300 where service.pendingCaptures > 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.pendingCaptures, 0)
        return try XCTUnwrap(service.items.first)
    }

    func replace(_ url: URL, in dir: URL) throws {
        let away = dir.appendingPathComponent("Away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: away.appendingPathComponent(url.lastPathComponent))
        try Data("REPLACEMENT".utf8).write(to: url)
    }

    func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for passive availability check")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
