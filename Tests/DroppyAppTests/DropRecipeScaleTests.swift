import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Same fixture as the baseline at 0340a2e9c: 7,600 archived reports and 30 real PNGs.
@MainActor
final class DropRecipeScaleTests: XCTestCase {
    var folders: [URL] = []
    var windows: [NSWindow] = []

    override func tearDown() {
        DropRecipeFS.setAccessProbe(nil)
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { folder in
            try? FileManager.default.removeItem(at: folder)
        }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func hash(_ url: URL) throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: url)) }

    final class Measurements: @unchecked Sendable {
        struct Totals {
            var archiveReads = 0
            var archiveWrites = 0
            var archiveBytesWritten = 0
            var journalWrites = 0
            var journalBytes = 0
            var fileChecks = 0
            var draftReads = 0
            var draftWrites = 0
            var transferReads = 0
            var transferWrites = 0
            var transferBytes = 0
        }
        let lock = NSLock()
        var counts = Totals()
        var totals: Totals { lock.withLock { counts } }
        func recordFileCheck() { lock.withLock { counts.fileChecks += 1 } }
        func record(_ event: DropRecipeHistoryStorage.IOEvent) {
            lock.withLock {
                switch event {
                case .archiveRead:
                    counts.archiveReads += 1
                case .archiveWrite(let bytes):
                    counts.archiveWrites += 1
                    counts.archiveBytesWritten += bytes
                case .journalWrite(let bytes):
                    counts.journalWrites += 1
                    counts.journalBytes += bytes
                case .draftRead: counts.draftReads += 1
                case .draftWrite: counts.draftWrites += 1
                case .transferRead: counts.transferReads += 1
                case .transferWrite(let bytes):
                    counts.transferWrites += 1
                    counts.transferBytes += bytes
                }
            }
        }
    }

    final class Gate: @unchecked Sendable {
        let ready = DispatchGroup()
        let lock = NSLock()
        var signaled = false

        init() { ready.enter() }

        func signal() {
            lock.withLock {
                guard !signaled else { return }
                signaled = true
                ready.leave()
            }
        }

        func wait() -> Bool { ready.wait(timeout: .now() + 10) == .success }

        func waitAsync() async -> Bool {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: self.wait()) }
            }
        }
    }

    func capture(_ host: NSView, named name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SCALE_SHOT_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent(name + ".png"))
    }

    func captureSurface(_ controller: DropRecipesWindowController, tab: DropRecipesQuickView.Tab, named name: String) async throws {
        guard ProcessInfo.processInfo.environment["DROPPY_RECIPE_SCALE_SHOT_DIR"] != nil else { return }
        let (window, host) = hostOffscreen(controller.makeRootView(initialTab: tab), size: CGSize(width: 420, height: 520))
        for _ in 0..<3 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        try capture(host, named: name)
    }

    func hostOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeScale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    func smallImages(in root: URL, count: Int, collisionAtEnd: Bool = false) throws -> [URL] {
        let sample = root.appendingPathComponent("sample.png")
        try writeImage(to: sample, width: 16, height: 16, type: .png, color: .systemBlue)
        let data = try Data(contentsOf: sample)
        return try (0..<count).map { index in
            let file: URL
            if collisionAtEnd && index == count - 1 {
                let nested = root.appendingPathComponent("Other", isDirectory: true)
                try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
                file = nested.appendingPathComponent("ready-000.png")
            } else {
                file = root.appendingPathComponent(String(format: "ready-%03d.png", index))
            }
            try data.write(to: file)
            return file
        }
    }

    func writeImage(to url: URL, width: Int, height: Int, type: UTType, color: NSColor) throws {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = rep.cgImage,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
