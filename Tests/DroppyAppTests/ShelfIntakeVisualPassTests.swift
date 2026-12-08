import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class ShelfIntakeVisualPassTests: XCTestCase {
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

    func testSyntheticLegacyAndEvidenceRowsRenderAcrossWidthsAndAppearances() async throws {
        let fixture = try makeFixture()
        XCTAssertEqual(fixture.group.fileURLs.count, 3)
        XCTAssertEqual(fixture.group.fileIDs?.count, 3)
        XCTAssertNil(fixture.legacy.fileIDs, "the legacy row intentionally has no recorded identity")
        XCTAssertTrue(fixture.service.canLocateOriginal(fixture.missingModern),
                      "the unavailable modern source must keep its strict evidence-based repair path")
        XCTAssertFalse(fixture.service.canLocateOriginal(fixture.legacy),
                       "a legacy path-only row must not gain repair eligibility by inference")
        XCTAssertEqual(fixture.board.string(forType: .string), "untouched")
        L10n.applyOverride("en")
        XCTAssertEqual(ClipIntakePresentation.title(for: fixture.group), "annual-report.pdf + 2 more")
        XCTAssertEqual(ClipIntakePresentation.context(for: fixture.alpha, availability: .available),
                       "Alpha Assets With A Long Folder Name · verified original")
        XCTAssertEqual(ClipIntakePresentation.context(for: fixture.beta, availability: .available),
                       "Beta Assets · verified original")
        XCTAssertEqual(ClipIntakePresentation.context(for: fixture.legacy, availability: .available),
                       "Legacy Imports · legacy path record")
        XCTAssertEqual(ClipIntakePresentation.context(for: fixture.missingModern, availability: .missing),
                       "Originals No Longer At This Location · original unavailable")
        XCTAssertFalse(ClipIntakePresentation.context(for: fixture.missingModern, availability: .missing)?
            .contains("Recovered Elsewhere") ?? true,
                       "the unavailable row must show its stored last location, never infer the moved path")
        XCTAssertEqual(ClipIntakePresentation.context(for: fixture.copiedImage, availability: .available),
                       "Cached copy · not the live original")
        XCTAssertTrue(ClipIntakePresentation.accessibilityLabel(for: fixture.missingModern, availability: .missing, copied: false)
            .contains("Missing"))

        await warmAvailability(fixture.availability, items: fixture.service.items)
        XCTAssertEqual(fixture.availability.status(for: fixture.alpha), .available)
        XCTAssertEqual(fixture.availability.status(for: fixture.beta), .available)
        XCTAssertEqual(fixture.availability.status(for: fixture.missingModern), .missing)

        let shotDir = ProcessInfo.processInfo.environment["DROPPY_SHELF_INTAKE_SHOT_DIR"]
        let prefix = ProcessInfo.processInfo.environment["DROPPY_SHELF_INTAKE_PREFIX"] ?? "shelf-intake"
        let dir = shotDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
        func output(_ name: String) -> URL? {
            dir?.appendingPathComponent("\(prefix)-\(name).png")
        }
        L10n.applyOverride("en")
        var narrowListLuminance: [String: CGFloat] = [:]

        for scheme in [(name: "dark", colorScheme: ColorScheme.dark, appearance: NSAppearance(named: .darkAqua)),
                       (name: "light", colorScheme: ColorScheme.light, appearance: NSAppearance(named: .aqua))] {
            for size in [(name: "narrow", value: CGSize(width: 380, height: 420)),
                         (name: "comfortable", value: CGSize(width: 560, height: 500))] {
                for layout in [(name: "list", setting: "Classic list"),
                               (name: "grid", setting: "New clipboard")] {
                    let name = "\(layout.name)-\(size.name)-\(scheme.name)"
                    let view = shelfSurface(service: fixture.service, availability: fixture.availability,
                                            layout: layout.setting, colorScheme: scheme.colorScheme)
                    let rep = try await renderSurface(view, size: size.value, appearance: scheme.appearance, to: output(name))
                    if layout.name == "list", size.name == "narrow" {
                        narrowListLuminance[scheme.name] = meanLuminance(rep)
                    }
                }

                let emptyName = "empty-\(size.name)-\(scheme.name)"
                let emptyView = shelfSurface(service: fixture.emptyService, availability: fixture.emptyAvailability,
                                             layout: "Classic list", colorScheme: scheme.colorScheme)
                try await renderSurface(emptyView, size: size.value, appearance: scheme.appearance, to: output(emptyName))
            }
        }
        let lightMean = try XCTUnwrap(narrowListLuminance["light"])
        let darkMean = try XCTUnwrap(narrowListLuminance["dark"])
        XCTAssertGreaterThan(lightMean - darkMean, 0.20,
                             "the standalone intake surface must adapt natively instead of staying dark-only")
        XCTAssertEqual(fixture.board.string(forType: .string), "untouched", "rendering must never copy a clip or mutate the pasteboard")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.alphaURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.betaURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.missingOriginalURL.path),
                       "the harness must never infer or recreate the unavailable original path")
        L10n.applyOverride(nil)
    }

    private struct Fixture {
        let root: URL
        let board: NSPasteboard
        let service: ClipboardService
        let availability: ClipAvailabilityStore
        let emptyService: ClipboardService
        let emptyAvailability: ClipAvailabilityStore
        let alpha: ClipboardItem
        let beta: ClipboardItem
        let group: ClipboardItem
        let copiedImage: ClipboardItem
        let legacy: ClipboardItem
        let missingModern: ClipboardItem
        let alphaURL: URL
        let betaURL: URL
        let missingOriginalURL: URL
    }

    private func makeFixture() throws -> Fixture {
        let root = try makeFolder()
        let board = TestDefaults.pasteboard()
        board.clearContents()
        board.setString("untouched", forType: .string)
        let defaults = TestDefaults.make().defaults
        let emptyDefaults = TestDefaults.make().defaults
        let images = root.appendingPathComponent("ClipImages", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: board,
                                       imagesDirectory: images)
        let emptyService = ClipboardService(startMonitoring: false, defaults: emptyDefaults,
                                            pasteboard: TestDefaults.pasteboard(),
                                            imagesDirectory: root.appendingPathComponent("EmptyClipImages", isDirectory: true))

        func folder(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func file(_ folder: URL, _ name: String, _ contents: String = "fixture") throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data(contents.utf8).write(to: url)
            return url
        }
        func identity(_ url: URL) throws -> String {
            try XCTUnwrap(FileIdentity.current(for: url))
        }

        let alphaFolder = try folder("Alpha Assets With A Long Folder Name")
        let betaFolder = try folder("Beta Assets")
        let legacyFolder = try folder("Legacy Imports")
        let missingFolder = try folder("Originals No Longer At This Location")
        let movedFolder = try folder("Recovered Elsewhere")

        let alphaURL = try file(alphaFolder, "annual-report.pdf", "alpha bytes")
        let betaURL = try file(betaFolder, "annual-report.pdf", "beta bytes")
        let notesURL = try file(alphaFolder, "release-notes.txt", "notes")
        let legacyURL = try file(legacyFolder, "old-export.csv", "legacy bytes")
        let missingOriginalURL = try file(missingFolder, "missing-source.pdf", "original bytes")
        let missingID = try identity(missingOriginalURL)
        let copiedImageURL = try file(images, "cached-image.png", "cached image bytes")
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }

        // Move the original after capturing its identity. The row's stored path
        // is now unavailable; nothing in the fixture records or infers the new path.
        try FileManager.default.moveItem(at: missingOriginalURL,
                                         to: movedFolder.appendingPathComponent("missing-source.pdf"))

        let group = ClipboardItem(type: .files, text: alphaURL.path, detail: "Copied files", date: ago(20),
                                  filePaths: [alphaURL.path, betaURL.path, notesURL.path],
                                  fileIDs: [try identity(alphaURL), try identity(betaURL), try identity(notesURL)])
        let alpha = ClipboardItem(type: .files, text: alphaURL.path, detail: "Added file", date: ago(40),
                                  fileIDs: [try identity(alphaURL)])
        let beta = ClipboardItem(type: .files, text: betaURL.path, detail: "Added file", date: ago(60),
                                 fileIDs: [try identity(betaURL)])
        let copiedImage = ClipboardItem(type: .images, text: copiedImageURL.path,
                                        detail: ClipboardService.copiedImageDetail, date: ago(80))
        let legacy = ClipboardItem(type: .files, text: legacyURL.path, detail: "Copied file", date: ago(100))
        let missingModern = ClipboardItem(type: .files, text: missingOriginalURL.path, detail: "Added file",
                                          date: ago(120), fileIDs: [missingID])

        for item in [missingModern, legacy, copiedImage, beta, alpha, group] {
            service.recordCapture(item)
        }
        let availability = ClipAvailabilityStore(probe: service.fileProbe, ttl: 300,
                                                 currentItems: { [weak service] in service?.items ?? [] })
        let emptyAvailability = ClipAvailabilityStore(probe: emptyService.fileProbe, ttl: 300,
                                                      currentItems: { [weak emptyService] in emptyService?.items ?? [] })
        return Fixture(root: root, board: board, service: service, availability: availability,
                       emptyService: emptyService, emptyAvailability: emptyAvailability,
                       alpha: alpha, beta: beta, group: group, copiedImage: copiedImage,
                       legacy: legacy, missingModern: missingModern,
                       alphaURL: alphaURL, betaURL: betaURL, missingOriginalURL: missingOriginalURL)
    }

    private func warmAvailability(_ availability: ClipAvailabilityStore, items: [ClipboardItem]) async {
        for item in items {
            availability.scheduleCheckIfNeeded(for: item)
        }
        for item in items {
            await availability.checkIfNeeded(for: item)
        }
    }

    private func shelfSurface(service: ClipboardService, availability: ClipAvailabilityStore,
                              layout: String, colorScheme: ColorScheme) -> some View {
        IslandClipboardView(clipboard: service, island: IslandState(),
                            availability: availability, layoutOverride: layout,
                            showSourceOverride: false)
            .padding(18)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, colorScheme)
    }

    @discardableResult
    private func renderSurface<V: View>(_ view: V, size: CGSize, appearance: NSAppearance?, to url: URL?) async throws -> NSBitmapImageRep {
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
        for _ in 0..<7 {
            try await Task.sleep(for: .milliseconds(40))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
            try png.write(to: url, options: .atomic)
        }
        window.close()
        if let index = windows.firstIndex(of: window) { windows.remove(at: index) }
        return representation
    }

    private func meanLuminance(_ representation: NSBitmapImageRep) -> CGFloat {
        let width = max(1, representation.pixelsWide)
        let height = max(1, representation.pixelsHigh)
        var total: CGFloat = 0
        var count: CGFloat = 0
        for y in stride(from: 0, to: height, by: max(1, height / 36)) {
            for x in stride(from: 0, to: width, by: max(1, width / 36)) {
                guard let color = representation.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                total += 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
                count += 1
            }
        }
        return count == 0 ? 0 : total / count
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyShelfIntakeVisual-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }
}
