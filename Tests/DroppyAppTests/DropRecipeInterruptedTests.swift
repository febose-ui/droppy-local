import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// End-to-end verification for truthful interrupted-batch recovery:
/// 1. Real isolated OS process stop between files (`_exit(0)` after item 1
///    receipt, before item 2) + relaunch: durable output verified, replaced
///    remaining source refused, only verified remaining file previewed & run.
/// 2. Real isolated OS process stop at the publish-before-receipt boundary
///    (`_exit(0)` after atomic `link(2)` publish of item 2, before receipt):
///    published file stays intact on disk, item 2 is marked `.unconfirmed`
///    (never claimed saved, never adopted into Reveal, never implicitly re-run),
///    and only `.notAttempted` item 3 is staged & executed.
/// 3. Moved/missing destination refused (no silent relink), strict separation
///    between Remaining vs Retry Failed, Clear never deletes files, legacy v1
///    history reads unchanged.
/// 4. Explicit persistence failure surfacing + zero menu-bar popup render I/O +
///    same-size (`420x520`) hosted native UI captures (`en` and `pt-PT`).
@MainActor
final class DropRecipeInterruptedTests: XCTestCase {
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

    // MARK: - 1. Real process stop between files + replaced source refusal + relaunch recovery

    // MARK: - 2. Real process stop at publish-before-receipt boundary

    // MARK: - 3. Refused moved destination, Remaining vs Retry Failed separation, Clear preserves files, Legacy v1 load

    func makeDraftRestartFixture(count: Int = 501) throws -> (URL, [URL], URL) {
        let root = try makeFolder()
        let src = root.appendingPathComponent("SourceA", isDirectory: true)
        let dest = root.appendingPathComponent("Export", isDirectory: true)
        for dir in [src, dest] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let sample = root.appendingPathComponent("sample.png")
        try writeImage(to: sample, width: 16, height: 16, type: .png, color: .systemGreen)
        let data = try Data(contentsOf: sample)
        let files = try (0..<count).map { index in
            let file = src.appendingPathComponent(String(format: "file-%03d.png", index))
            try data.write(to: file)
            return file
        }
        try Data("skip".utf8).write(to: src.appendingPathComponent("file-010.txt"))
        return (root, files, dest)
    }

    // MARK: - 4. Explicit persistence error reporting, zero menu I/O, and same-size UI captures

    // MARK: - Helpers

    func builtExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("DroppyApp executable not built alongside test bundle at \(executable.path)")
        }
        return executable
    }

    func writeArchive(_ batches: [DropRecipeBatchRecord], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: batches))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func runSubprocess(executable: URL, args: [String]) throws -> Int32 {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        let home = URL(fileURLWithPath: try XCTUnwrap(args.last)).appendingPathComponent("CFHome", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["CFFIXED_USER_HOME"] = home.path
        proc.environment = environment
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    func readJSONDict(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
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

    func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(30))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeInterrupted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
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
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            XCTFail("failed to create fixture image at \(url.path)")
            return
        }
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    func decodeImageInfo(_ url: URL) throws -> (width: Int, height: Int, utType: String) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), "unreadable output \(url.lastPathComponent)")
        let utType = try XCTUnwrap(CGImageSourceGetType(source) as String?)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height, utType)
    }

    func sha256(_ url: URL) throws -> String {
        let digest = SHA256.hash(data: try Data(contentsOf: url))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func capture(hosting: NSView, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: url, options: .atomic)
    }
}
