import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import DroppyApp

@MainActor
final class DropRecipeVisualPassTests: XCTestCase {
    private var folders: [URL] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testSyntheticRecentAndReceiptSurfacesRenderForVisualPass() async throws {
        let fixture = try makeVisualFixture()
        await fixture.history.ensureLoaded()
        let results = DropRecipeRecentSearch.search(batches: fixture.history.batches, query: "visual")
        XCTAssertEqual(results.totalMatchCount, 5)
        XCTAssertEqual(results.groups.count, 2)
        XCTAssertNotNil(DropRecipeJobReceipt.members(for: fixture.rootBatch, in: fixture.history.batches))

        let shotDir = ProcessInfo.processInfo.environment["DROPPY_VISUAL_PASS_SHOT_DIR"]
        let prefix = ProcessInfo.processInfo.environment["DROPPY_VISUAL_PASS_PREFIX"] ?? "visual"
        let dir = shotDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
        func output(_ name: String) -> URL? {
            dir?.appendingPathComponent("\(prefix)-\(name).png")
        }
        L10n.applyOverride("en")

        var surfaceShots: [String: URL] = [:]
        for scheme in [(name: "dark", appearance: NSAppearance(named: .darkAqua)),
                       (name: "light", appearance: NSAppearance(named: .aqua))] {
            let desktopName = "recent-desktop-\(scheme.name)"
            let desktopURL = output(desktopName)
            let desktop = recentSurface(session: fixture.session, history: fixture.history, compact: false)
            try await renderSurface(desktop, size: CGSize(width: 704, height: 700),
                                    appearance: scheme.appearance, to: desktopURL)
            if let desktopURL { surfaceShots[desktopName] = desktopURL }

            let narrowName = "recent-narrow-\(scheme.name)"
            let narrowURL = output(narrowName)
            let narrow = recentSurface(session: fixture.session, history: fixture.history, compact: true)
            try await renderSurface(narrow, size: CGSize(width: 420, height: 650),
                                    appearance: scheme.appearance, to: narrowURL)
            if let narrowURL { surfaceShots[narrowName] = narrowURL }
        }

        let members = try XCTUnwrap(DropRecipeJobReceipt.members(for: fixture.rootBatch, in: fixture.history.batches))
        let focus = DropRecipeReceiptRowFocus(batchID: fixture.rootBatch.id, reportID: fixture.failedReport.id)
        let request = DropRecipeReceiptRequest.job(root: members[0], members: Array(members.dropFirst()),
                                                   revision: fixture.history.archiveRevision, focusing: focus)
        for scheme in [(name: "dark", appearance: NSAppearance(named: .darkAqua)),
                       (name: "light", appearance: NSAppearance(named: .aqua))] {
            let receipt = DropRecipeReceiptPreviewView(historyStore: fixture.history, request: request)
            let desktopName = "receipt-desktop-\(scheme.name)"
            let desktopURL = output(desktopName)
            try await renderSurface(receipt, size: CGSize(width: 560, height: 620),
                                    appearance: scheme.appearance, to: desktopURL)
            if let desktopURL { surfaceShots[desktopName] = desktopURL }

            let narrowName = "receipt-narrow-\(scheme.name)"
            let narrowURL = output(narrowName)
            try await renderSurface(receipt, size: CGSize(width: 460, height: 560),
                                    appearance: scheme.appearance, to: narrowURL)
            if let narrowURL { surfaceShots[narrowName] = narrowURL }
        }

        for base in ["recent-desktop", "recent-narrow", "receipt-desktop", "receipt-narrow"] {
            guard let darkURL = surfaceShots["\(base)-dark"], let lightURL = surfaceShots["\(base)-light"] else { continue }
            let darkLuminance = try averageLuminance(pngAt: darkURL)
            let lightLuminance = try averageLuminance(pngAt: lightURL)
            XCTAssertGreaterThan(lightLuminance, darkLuminance + 0.05,
                                 "\(base) should visibly adapt instead of keeping a dark-only appearance")
        }
        L10n.applyOverride(nil)
    }

    private struct VisualFixture {
        let root: URL
        let session: DropRecipeSession
        let history: DropRecipeHistoryStore
        let rootBatch: DropRecipeBatchRecord
        let continuationBatch: DropRecipeBatchRecord
        let failedReport: DropRecipeItemReport
    }

    private func makeVisualFixture() throws -> VisualFixture {
        let root = try makeFolder()
        let sourceA = root.appendingPathComponent("Long Folder Alpha", isDirectory: true)
        let sourceB = root.appendingPathComponent("Long Folder Beta", isDirectory: true)
        let exportA = root.appendingPathComponent("Exports Alpha", isDirectory: true)
        let exportB = root.appendingPathComponent("Exports Beta", isDirectory: true)
        for folder in [sourceA, sourceB, exportA, exportB] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func source(_ folder: URL, _ name: String, color: NSColor) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try writeImage(to: url, width: 96, height: 96, color: color)
            return url
        }
        func output(_ folder: URL, _ name: String, color: NSColor) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try writeImage(to: url, width: 48, height: 48, type: .jpeg, color: color)
            return url
        }

        let successSource = try source(sourceA, "visual-success.png", color: .systemBlue)
        let duplicateA = try source(sourceA, "visual-duplicate.png", color: .systemTeal)
        let duplicateB = try source(sourceB, "visual-duplicate.png", color: .systemPurple)
        let failedSource = try source(sourceA, "visual-failed-with-a-very-long-file-name.png", color: .systemOrange)
        let missingSource = try source(sourceB, "visual-missing-source.png", color: .systemGreen)
        let successOutput = try output(exportA, "visual-success-web.jpg", color: .systemGreen)
        let duplicateOutputA = try output(exportA, "visual-duplicate-web.jpg", color: .systemTeal)
        let duplicateOutputB = try output(exportB, "visual-duplicate-web.jpg", color: .systemPurple)
        let missingOutput = try output(exportB, "visual-missing-source-web.jpg", color: .systemGreen)

        let recipe = DropRecipe(name: "Visual Pass Fixture", maxEdge: 800, outputFormat: .jpeg,
                                quality: 0.82, suffix: "-web", destinationPath: exportA.path)
        func report(_ name: String, source: URL, output: URL?, status: DropRecipeItemReport.Status) -> DropRecipeItemReport {
            DropRecipeItemReport(id: UUID(), sourceURL: source, sourceName: name,
                                 sourceIdentity: FileIdentity.current(for: source),
                                 outputIdentity: output.flatMap { FileIdentity.current(for: $0) },
                                 status: status)
        }

        let successReport = report("visual-success.png", source: successSource, output: successOutput,
                                   status: .succeeded(outputURL: successOutput, width: 48, height: 48))
        let duplicateReportA = report("visual-duplicate.png", source: duplicateA, output: duplicateOutputA,
                                      status: .succeeded(outputURL: duplicateOutputA, width: 48, height: 48))
        let failedReport = report("visual-failed-with-a-very-long-file-name.png", source: failedSource, output: nil,
                                  status: .failed(reason: "The destination volume is full"))
        let missingReport = report("visual-missing-source.png", source: missingSource, output: missingOutput,
                                   status: .succeeded(outputURL: missingOutput, width: 48, height: 48))
        let duplicateReportB = report("visual-duplicate.png", source: duplicateB, output: duplicateOutputB,
                                      status: .succeeded(outputURL: duplicateOutputB, width: 48, height: 48))
        try FileManager.default.removeItem(at: missingSource)

        let destinationIdentity = FileIdentity.current(for: exportA)
        let rootBatch = DropRecipeBatchRecord(
            id: UUID(), finishedAt: Date(timeIntervalSince1970: 1_760_000_000), recipe: recipe,
            reports: [successReport, duplicateReportA, failedReport], wasCancelled: false,
            completionState: .completed, destinationIdentity: destinationIdentity,
            inputCount: 3, jobID: nil, jobPartIndex: nil
        )
        let continuationBatch = DropRecipeBatchRecord(
            id: UUID(), finishedAt: Date(timeIntervalSince1970: 1_760_000_120), recipe: recipe,
            reports: [missingReport, duplicateReportB], wasCancelled: false,
            completionState: .completed, destinationIdentity: destinationIdentity,
            inputCount: 2, jobID: rootBatch.id, jobPartIndex: 2
        )
        let historyFile = root.appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")
        try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(DropRecipeHistoryStorage.Envelope(schemaVersion: 1, batches: [rootBatch, continuationBatch]))
            .write(to: historyFile, options: .atomic)
        let defaults = TestDefaults.make().defaults
        let recipeStore = DropRecipeStore(defaults: defaults)
        let history = DropRecipeHistoryStore(fileURL: historyFile)
        let session = DropRecipeSession(store: recipeStore, historyStore: history, revealOutputs: { _ in })
        return VisualFixture(root: root, session: session, history: history,
                             rootBatch: rootBatch, continuationBatch: continuationBatch,
                             failedReport: failedReport)
    }

    private func recentSurface(session: DropRecipeSession, history: DropRecipeHistoryStore,
                               compact: Bool) -> some View {
        ScrollView {
            DropRecipeRecentSearchView(session: session, historyStore: history, compact: compact,
                                       initiallyOpen: true, initialQuery: "visual")
                .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func renderSurface<V: View>(_ view: V, size: CGSize, appearance: NSAppearance?, to url: URL?) async throws {
        let (window, host) = hostOffscreen(view, size: size, appearance: appearance)
        try await settle(host, in: window)
        let representation = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: representation)
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
            try png.write(to: url, options: .atomic)
        }
        window.close()
        if let index = windows.firstIndex(of: window) { windows.remove(at: index) }
    }

    private func averageLuminance(pngAt url: URL) throws -> Double {
        let data = try Data(contentsOf: url)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        let bytesPerRow = bitmap.bytesPerRow
        let pixelsWide = bitmap.pixelsWide
        let pixelsHigh = bitmap.pixelsHigh
        let samplesPerPixel = bitmap.samplesPerPixel
        guard let bytes = bitmap.bitmapData, samplesPerPixel >= 3 else {
            XCTFail("visual capture did not expose RGB pixels")
            return 0
        }
        var total = 0.0
        var count = 0
        let xStep = max(1, pixelsWide / 96)
        let yStep = max(1, pixelsHigh / 96)
        var y = 0
        while y < pixelsHigh {
            var x = 0
            while x < pixelsWide {
                let offset = y * bytesPerRow + x * samplesPerPixel
                let red = Double(bytes[offset])
                let green = Double(bytes[offset + 1])
                let blue = Double(bytes[offset + 2])
                total += (0.2126 * red + 0.7152 * green + 0.0722 * blue) / 255.0
                count += 1
                x += xStep
            }
            y += yStep
        }
        return count == 0 ? 0 : total / Double(count)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropRecipeVisualPass-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func hostOffscreen<V: View>(_ view: V, size: CGSize, appearance: NSAppearance?) -> (NSWindow, NSHostingView<V>) {
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 1
        window.ignoresMouseEvents = true
        window.appearance = appearance
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    private func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<7 {
            try await Task.sleep(for: .milliseconds(40))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func writeImage(to url: URL, width: Int, height: Int,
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
