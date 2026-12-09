import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

/// Snapshot-only Find in Recent coverage: exact matching/grouping semantics,
/// identity-gated actions, large-archive filtering cost, clear/relaunch behavior,
/// and offscreen quick-runner/Settings captures. Filtering itself must never touch disks.
@MainActor
final class DropRecipeRecentSearchTests: XCTestCase {
    var folders: [URL] = []
    var windows: [NSWindow] = []

    override func tearDown() {
        DropRecipeFS.setAccessProbe(nil)
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }


    // MARK: - Fixture helpers

    func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DropRecipeRecentSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    func makeRecipe(destination: URL? = nil) -> DropRecipe {
        DropRecipe(name: "Search Fixture", maxEdge: 800, outputFormat: .jpeg, quality: 0.8, suffix: "-web",
                   destinationPath: (destination ?? URL(fileURLWithPath: "/tmp/search-fixture-dest", isDirectory: true)).path)
    }

    func report(_ sourceName: String, source: URL? = nil, output: URL? = nil,
                        status: DropRecipeItemReport.Status) -> DropRecipeItemReport {
        let sourceURL = source ?? URL(fileURLWithPath: "/sources/\(sourceName)")
        return DropRecipeItemReport(id: UUID(), sourceURL: sourceURL, sourceName: sourceName,
                                    sourceIdentity: source.map { FileIdentity.current(for: $0) } ?? nil,
                                    outputIdentity: output.map { FileIdentity.current(for: $0) } ?? nil,
                                    status: status)
    }

    func batch(recipe: DropRecipe, reports: [DropRecipeItemReport],
                       completion: DropRecipeBatchRecord.CompletionState = .completed,
                       inputCount: Int? = nil, destinationIdentity: String? = nil) -> DropRecipeBatchRecord {
        DropRecipeBatchRecord(id: UUID(), finishedAt: Date(timeIntervalSince1970: 1_760_000_000), recipe: recipe,
                              reports: reports, wasCancelled: completion == .cancelled, completionState: completion,
                              destinationIdentity: destinationIdentity ?? recipe.destinationURL.flatMap { FileIdentity.current(for: $0) },
                              inputCount: inputCount ?? reports.count)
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
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(30))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    func capture(hosting: NSView, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }

    func builtExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("DroppyApp executable not built alongside test bundle at \(executable.path)")
        }
        return executable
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
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    func readJSONDict(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func writeImage(to url: URL, width: Int, height: Int, color: NSColor) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let cg = try XCTUnwrap(rep.cgImage)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}

extension Duration {
    static func continuousGetTimeOffset(to start: ContinuousClock.Instant) -> Duration {
        ContinuousClock.now - start
    }
    var milliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}
