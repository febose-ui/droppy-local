import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class ScreenshotHUDLayoutTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testRendersFixtureStatesWithoutInvokingActions() throws {
        for fixture in fixtures {
            let monitor = makeMonitor(for: fixture)
            let initialID = monitor.latestScreenshot?.id
            let initialVisibility = monitor.isHUDVisible
            let initialExtracting = monitor.isExtractingText
            let (window, hosting) = hostOffscreen(
                ScreenshotHUDView(monitor: monitor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8),
                size: CGSize(width: fixture.width, height: 86)
            )
            settle(hosting, in: window)

            if let shotDirectory = ProcessInfo.processInfo.environment["DROPPY_SCREENSHOT_HUD_SHOT_DIR"] {
                try capture(hosting, named: fixture.name, in: URL(fileURLWithPath: shotDirectory, isDirectory: true))
            }

            XCTAssertEqual(monitor.latestScreenshot?.id, initialID, fixture.name)
            XCTAssertEqual(monitor.isHUDVisible, initialVisibility, fixture.name)
            XCTAssertEqual(monitor.isExtractingText, initialExtracting, fixture.name)
        }
    }

    func testPreviewFitsWideSquareAndTallImagesWithoutCropping() throws {
        let cases: [(name: String, imageSize: CGSize, family: PreviewColour, expectedRatio: Double)] = [
            ("wide", CGSize(width: 1600, height: 900), .blue, 16.0 / 9.0),
            ("square", CGSize(width: 900, height: 900), .green, 1.0),
            ("tall", CGSize(width: 900, height: 1400), .purple, 9.0 / 14.0),
        ]

        for testCase in cases {
            let monitor = makeMonitor(imageSize: testCase.imageSize, name: testCase.name)
            let (window, hosting) = hostOffscreen(
                ScreenshotHUDView(monitor: monitor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8),
                size: CGSize(width: 480, height: 86)
            )
            settle(hosting, in: window)
            let representation = try bitmap(hosting)
            let bounds = try XCTUnwrap(colourBounds(in: representation, family: testCase.family), testCase.name)
            let ratio = Double(bounds.width / bounds.height)
            XCTAssertEqual(ratio, testCase.expectedRatio, accuracy: 0.09, testCase.name)
            let widthPoints = Double(bounds.width) / window.backingScaleFactor
            XCTAssertGreaterThan(widthPoints, testCase.name == "wide" ? 60 : 25, testCase.name)
        }
    }

    func testLongLocalizedLabelsRenderWithoutInvokingActions() throws {
        try withVolatileArguments(["AppleLanguages": ["pt-PT"]]) {
            XCTAssertEqual(L10n.activeLocale, "pt-PT")
            for width in [CGFloat(480), CGFloat(400)] {
                let monitor = makeMonitor(imageSize: CGSize(width: 1600, height: 900), name: "pt-\(Int(width))")
                let initialID = monitor.latestScreenshot?.id
                let initialVisibility = monitor.isHUDVisible
                let initialExtracting = monitor.isExtractingText
                let (window, hosting) = hostOffscreen(
                    ScreenshotHUDView(monitor: monitor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8),
                    size: CGSize(width: width, height: 86)
                )
                settle(hosting, in: window)

                if let shotDirectory = ProcessInfo.processInfo.environment["DROPPY_SCREENSHOT_HUD_SHOT_DIR"] {
                    try capture(hosting, named: "pt-wide-\(Int(width))", in: URL(fileURLWithPath: shotDirectory, isDirectory: true))
                }

                XCTAssertEqual(monitor.latestScreenshot?.id, initialID)
                XCTAssertEqual(monitor.isHUDVisible, initialVisibility)
                XCTAssertEqual(monitor.isExtractingText, initialExtracting)
            }
        }
    }

    func testLayoutUsesAdaptiveActionRowsAndSpecificAccessibleNames() throws {
        let source = try source("Sources/DroppyApp/Views/ScreenshotHUDView.swift")
        XCTAssertTrue(source.contains(".scaledToFit()"))
        XCTAssertTrue(source.contains(".frame(width: 72, height: 48)"))
        XCTAssertTrue(source.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(source.contains("actionRow(.labelled)"))
        XCTAssertTrue(source.contains("actionRow(.compact)"))
        XCTAssertTrue(source.contains("actionRow(.iconOnly)"))
        XCTAssertTrue(source.contains("L10n.s(\"Copy Text (OCR)\")"))
        XCTAssertTrue(source.contains("L10n.s(\"Annotate screenshot\")"))
        XCTAssertTrue(source.contains("L10n.s(\"Pin screenshot\")"))
        XCTAssertTrue(source.contains("L10n.s(\"Copy screenshot\")"))
        XCTAssertTrue(source.contains("L10n.s(\"New capture\")"))
        XCTAssertTrue(source.contains("L10n.s(\"Close screenshot preview\")"))
        XCTAssertTrue(source.contains(".frame(width: 28, height: 28)"))
    }

    func testExistingScreenshotActionCallbacksRemainWired() throws {
        let source = try source("Sources/DroppyApp/Views/ScreenshotHUDView.swift")
        XCTAssertEqual(occurrences(of: "monitor.extractText()", in: source), 2)
        XCTAssertEqual(occurrences(of: "monitor.pinScreenshot()", in: source), 2)
        XCTAssertEqual(occurrences(of: "monitor.copyToPasteboard()", in: source), 1)
        XCTAssertEqual(occurrences(of: "monitor.dismiss()", in: source), 1)
        XCTAssertEqual(occurrences(of: "CaptureCoordinator.shared.captureAreaInteractive()", in: source), 1)
        XCTAssertEqual(occurrences(of: "CaptureCoordinator.shared.captureWindowInteractive()", in: source), 1)
        XCTAssertEqual(occurrences(of: "CaptureStudioWindowController.shared.show()", in: source), 1)
        XCTAssertEqual(occurrences(of: "monitor.saveAnnotatedCopy(annotated)", in: source), 1)
        XCTAssertEqual(occurrences(of: "monitor.acceptAnnotation(annotated, url: url)", in: source), 1)
    }

    private struct Fixture {
        let name: String
        let width: CGFloat
        let imageSize: CGSize?
        let triggersHUD: Bool
    }

    private var fixtures: [Fixture] {
        [
            Fixture(name: "wide-480", width: 480, imageSize: CGSize(width: 1600, height: 900), triggersHUD: true),
            Fixture(name: "wide-400", width: 400, imageSize: CGSize(width: 1600, height: 900), triggersHUD: true),
            Fixture(name: "wide-360", width: 360, imageSize: CGSize(width: 1600, height: 900), triggersHUD: true),
            Fixture(name: "wide-320", width: 320, imageSize: CGSize(width: 1600, height: 900), triggersHUD: true),
            Fixture(name: "square-480", width: 480, imageSize: CGSize(width: 900, height: 900), triggersHUD: true),
            Fixture(name: "square-400", width: 400, imageSize: CGSize(width: 900, height: 900), triggersHUD: true),
            Fixture(name: "tall-480", width: 480, imageSize: CGSize(width: 900, height: 1400), triggersHUD: true),
            Fixture(name: "tall-400", width: 400, imageSize: CGSize(width: 900, height: 1400), triggersHUD: true),
            Fixture(name: "error-480", width: 480, imageSize: nil, triggersHUD: true),
            Fixture(name: "error-400", width: 400, imageSize: nil, triggersHUD: true),
            Fixture(name: "error-360", width: 360, imageSize: nil, triggersHUD: true),
            Fixture(name: "empty-480", width: 480, imageSize: nil, triggersHUD: false),
            Fixture(name: "empty-400", width: 400, imageSize: nil, triggersHUD: false),
            Fixture(name: "empty-360", width: 360, imageSize: nil, triggersHUD: false),
        ]
    }

    private func makeMonitor(for fixture: Fixture) -> ScreenshotMonitorService {
        let (_, defaults) = TestDefaults.make("ScreenshotHUDLayoutTests.\(fixture.name)")
        let monitor = ScreenshotMonitorService(
            startMonitoring: false,
            defaults: defaults,
            folderProvider: { nil },
            openFolder: { _ in -1 },
            imageDecoder: { _ in nil },
            retryScheduler: { _, _ in }
        )
        guard fixture.triggersHUD else { return monitor }
        monitor.triggerHUD(
            filename: "Screenshot 2026-12-07 at 01.52.00 with a very long localized fixture name.png",
            url: URL(fileURLWithPath: "/tmp/\(fixture.name).png"),
            image: fixture.imageSize.map { syntheticImage(size: $0, seed: fixture.name) }
        )
        return monitor
    }

    private func makeMonitor(imageSize: CGSize, name: String) -> ScreenshotMonitorService {
        let (_, defaults) = TestDefaults.make("ScreenshotHUDLayoutTests.preview-\(name)")
        let monitor = ScreenshotMonitorService(
            startMonitoring: false,
            defaults: defaults,
            folderProvider: { nil },
            openFolder: { _ in -1 },
            imageDecoder: { _ in nil },
            retryScheduler: { _, _ in }
        )
        monitor.triggerHUD(
            filename: "\(name)-synthetic.png",
            url: URL(fileURLWithPath: "/tmp/\(name)-synthetic.png"),
            image: syntheticImage(size: imageSize, seed: name)
        )
        return monitor
    }

    private func syntheticImage(size: CGSize, seed: String) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let wide = seed.contains("wide")
            let tall = seed.contains("tall")
            let color = wide ? NSColor.systemBlue : tall ? NSColor.systemPurple : NSColor.systemGreen
            color.setFill()
            rect.fill()
            NSColor.black.withAlphaComponent(0.22).setFill()
            let stripeCount = 9
            for index in 0..<stripeCount where index.isMultiple(of: 2) {
                let stripeWidth = rect.width / CGFloat(stripeCount)
                NSRect(x: rect.minX + CGFloat(index) * stripeWidth, y: rect.minY, width: stripeWidth, height: rect.height).fill()
            }
            NSColor.white.setStroke()
            let inset = min(rect.width, rect.height) * 0.08
            let border = rect.insetBy(dx: inset, dy: inset)
            let path = NSBezierPath(rect: border)
            path.lineWidth = max(4, inset * 0.35)
            path.stroke()
            let diagonal = NSBezierPath()
            diagonal.move(to: border.origin)
            diagonal.line(to: CGPoint(x: border.maxX, y: border.maxY))
            diagonal.lineWidth = max(4, inset * 0.25)
            diagonal.stroke()
            return true
        }
    }

    private enum PreviewColour {
        case blue
        case green
        case purple
    }

    private func bitmap(_ hosting: NSView) throws -> NSBitmapImageRep {
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        return representation
    }

    private func colourBounds(in representation: NSBitmapImageRep, family: PreviewColour) -> CGRect? {
        var minX = Int.max
        var minY = Int.max
        var maxX = Int.min
        var maxY = Int.min
        for y in 0..<representation.pixelsHigh {
            for x in 0..<representation.pixelsWide {
                guard let colour = representation.colorAt(x: x, y: y) else { continue }
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                guard alpha > 0.5 else { continue }
                let matches: Bool
                switch family {
                case .blue:
                    matches = blue > 0.45 && blue > red * 1.35 && blue > green * 1.15
                case .green:
                    matches = green > 0.35 && green > red * 1.2 && green > blue * 1.05
                case .purple:
                    matches = red > 0.3 && blue > 0.45 && blue > green * 1.5 && red > green * 1.5
                }
                guard matches else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard minX <= maxX, minY <= maxY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    private func withVolatileArguments<T>(_ updates: [String: Any], _ body: () throws -> T) rethrows -> T {
        let oldArguments = UserDefaults.droppy.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = oldArguments
        for (key, value) in updates { arguments[key] = value }
        UserDefaults.droppy.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.droppy.setVolatileDomain(oldArguments, forName: UserDefaults.argumentDomain) }
        return try body()
    }

    private func occurrences(of needle: String, in source: String) -> Int {
        source.components(separatedBy: needle).count - 1
    }

    private func source(_ relative: String) throws -> String {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try String(contentsOf: candidate, encoding: .utf8)
            }
            directory = directory.deletingLastPathComponent()
        }
        XCTFail("missing \(relative)")
        return ""
    }

    private func hostOffscreen<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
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

    private func settle(_ hosting: NSView, in window: NSWindow) {
        for _ in 0..<4 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private func capture(_ hosting: NSView, named name: String, in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let representation = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: representation)
        let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
    }
}
