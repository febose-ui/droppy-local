import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
final class DropRecipeReceiptTests: XCTestCase {
    /// The two-process relaunch probes communicate only through these JSON
    /// reports. Pin the process/activity contract independently of the long
    /// integration driver so split scenario files cannot drift silently.
    @MainActor
    func testRoundtripProbeReportWritesProcessContractAndPayload() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyRoundtripReport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let code = DropRecipeRelaunchProbe.writeBasketRoundtripReport(
            root: root,
            phase: "basket-roundtrip-resume",
            fields: ["passed": 7, "scopeOpened": true]
        )
        XCTAssertEqual(code, 0)
        let data = try Data(contentsOf: root.appendingPathComponent("basket-roundtrip-resume.json"))
        let report = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["passed"] as? Int, 7)
        XCTAssertEqual(report["scopeOpened"] as? Bool, true)
        XCTAssertEqual(report["pid"] as? Int, Int(ProcessInfo.processInfo.processIdentifier))
        XCTAssertNotNil(report["active"] as? Bool)
    }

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

    // MARK: - History removal gate (linked multipart confirmation)

    func report(_ sourceName: String,
                        source: URL? = nil,
                        status: DropRecipeItemReport.Status,
                        sourceIdentity: String? = nil,
                        outputIdentity: String? = nil) -> DropRecipeItemReport {
        DropRecipeItemReport(
            id: UUID(),
            sourceURL: source ?? URL(fileURLWithPath: "/tmp/\(sourceName)", isDirectory: false),
            sourceName: sourceName,
            sourceIdentity: sourceIdentity,
            outputIdentity: outputIdentity,
            status: status
        )
    }

    func batch(id: UUID = UUID(),
                       recipe: DropRecipe,
                       reports: [DropRecipeItemReport],
                       inputCount: Int? = nil,
                       omitInputCount: Bool = false,
                       summarizedSkips: [DropRecipeSkipReason: Int]? = nil,
                       unapprovedReadyCount: Int? = nil,
                       completion: DropRecipeBatchRecord.CompletionState = .completed,
                       finishedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
                       jobID: UUID? = nil,
                       jobPartIndex: Int? = nil) -> DropRecipeBatchRecord {
        DropRecipeBatchRecord(
            id: id,
            finishedAt: finishedAt,
            recipe: recipe,
            reports: reports,
            wasCancelled: completion == .cancelled,
            completionState: completion,
            destinationIdentity: FileIdentity.current(for: recipe.destinationURL ?? URL(fileURLWithPath: "/tmp")),
            inputCount: omitInputCount ? nil : (inputCount ?? reports.count),
            summarizedSkips: summarizedSkips,
            unapprovedReadyCount: unapprovedReadyCount,
            jobID: jobID,
            jobPartIndex: jobPartIndex
        )
    }

    func writeArchive(_ batches: [DropRecipeBatchRecord], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: batches)).write(to: url)
    }

    func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropRecipeReceipt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    func findTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for subview in view.subviews {
            if let found = findTextView(in: subview) { return found }
        }
        return nil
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

    func sha256(_ url: URL) throws -> String {
        let digest = SHA256.hash(data: try Data(contentsOf: url))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func writeImage(to url: URL, width: Int, height: Int,
                            type: UTType = .png, color: NSColor) throws {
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
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
