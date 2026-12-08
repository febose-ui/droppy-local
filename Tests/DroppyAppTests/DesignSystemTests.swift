import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class DesignSystemTests: XCTestCase {
    private static let allowedCornerRadii: Set<Double> = [0, 8, 10, 14, 18, 20, 22, 99]

    /// Files that legitimately hold icon/art palette gradients or dynamic model color strings.
    private static let inlineHexAllowlist: Set<String> = [
        "Views/ClipKind.swift",
        "Views/NotchKit.swift",
        "Views/Live/LiveActivityRail.swift",
        "Views/IslandCompactPill.swift",
        "Views/IslandTodayView.swift",
        "Views/IslandCalendarView.swift",
        "Views/IslandHomeworkView.swift",
        "Views/Settings/SettingsModel.swift",
        "Views/Settings/SettingsArt.swift",
        "Views/Settings/DropletStorePane.swift",
        "Views/Settings/DropletDetailSheet.swift",
        "Windows/FloatingPlayerPanel.swift",
    ]

    func testTextContrastMeetsWCAGAAOnAllSurfaceTokens() {
        let backgrounds: [(name: String, rgb: (Double, Double, Double))] = [
            ("pureBlack", (0, 0, 0)),
            ("charcoal", (0x0B / 255.0, 0x0B / 255.0, 0x0D / 255.0)),
            ("surface", (0x18 / 255.0, 0x18 / 255.0, 0x18 / 255.0)),
            ("surfaceCard", (0x1C / 255.0, 0x1C / 255.0, 0x1C / 255.0)),
            ("raised", (0x2A / 255.0, 0x2A / 255.0, 0x2A / 255.0)),
        ]

        let textAlphas: [(name: String, alpha: Double)] = [
            ("text", 0.96),
            ("textSecondary", 0.72),
            ("textTertiary", 0.56),
        ]

        for bg in backgrounds {
            for fg in textAlphas {
                let ratio = WCAGContrast.ratio(foreground: (1, 1, 1, fg.alpha), background: bg.rgb)
                XCTAssertGreaterThanOrEqual(
                    ratio, 4.5,
                    "\(fg.name) on \(bg.name) contrast \(String(format: "%.2f", ratio)):1 must be >= 4.5:1"
                )
            }
        }
    }

    func testLightAndHighContrastSemanticTokensMeetMinimumContrast() {
        let lightSurface = (0xF2 / 255.0, 0xF2 / 255.0, 0xF5 / 255.0)
        XCTAssertGreaterThanOrEqual(
            WCAGContrast.ratio(foreground: (0, 0, 0, 0.88), background: lightSurface), 4.5
        )
        XCTAssertGreaterThanOrEqual(
            WCAGContrast.ratio(foreground: (0, 0, 0, 0.64), background: lightSurface), 4.5
        )
        XCTAssertGreaterThanOrEqual(
            WCAGContrast.ratio(foreground: (0x1F / 255.0, 0x8A / 255.0, 0x3A / 255.0, 1.0), background: lightSurface), 3.0
        )
        XCTAssertGreaterThanOrEqual(
            WCAGContrast.ratio(foreground: (0x9A / 255.0, 0x4E / 255.0, 0.0, 1.0), background: lightSurface), 4.5
        )
    }

    func testTypeScaleAndSnapTypeSizeFloorAtMicro() {
        XCTAssertEqual(DroppyUI.TypeScale.micro, 9.5)
        XCTAssertEqual(DroppyUI.TypeScale.caption, 10.5)
        XCTAssertEqual(DroppyUI.TypeScale.body, 11.5)
        XCTAssertEqual(DroppyUI.TypeScale.callout, 13.0)
        XCTAssertEqual(DroppyUI.TypeScale.title, 15.5)
        XCTAssertEqual(DroppyUI.TypeScale.hero, 22.0)

        for candidate in [6.0, 7.5, 8.0, 9.0, 9.5] {
            XCTAssertEqual(DroppyUI.snapTypeSize(candidate), DroppyUI.TypeScale.micro)
        }
        XCTAssertEqual(DroppyUI.snapTypeSize(10.0), DroppyUI.TypeScale.caption)
        XCTAssertEqual(DroppyUI.snapTypeSize(11.0), DroppyUI.TypeScale.body)
        XCTAssertEqual(DroppyUI.snapTypeSize(13.0), DroppyUI.TypeScale.callout)
        XCTAssertEqual(DroppyUI.snapTypeSize(16.0), DroppyUI.TypeScale.title)
        XCTAssertEqual(DroppyUI.snapTypeSize(24.0), DroppyUI.TypeScale.hero)
    }

    func testConcentricInnerRadiusAndSpaceTokens() {
        XCTAssertEqual(DroppyUI.innerRadius(outer: DroppyUI.rPanel, padding: DroppyUI.Space.md), 12)
        XCTAssertEqual(DroppyUI.innerRadius(outer: DroppyUI.rTile, padding: DroppyUI.Space.lg), DroppyUI.rXS)
        XCTAssertEqual(DroppyUI.innerRadius(outer: DroppyUI.rWindow, padding: DroppyUI.Space.sm), DroppyUI.rTile)

        XCTAssertEqual(DroppyUI.Space.xs, 4)
        XCTAssertEqual(DroppyUI.Space.sm, 6)
        XCTAssertEqual(DroppyUI.Space.md, 10)
        XCTAssertEqual(DroppyUI.Space.lg, 14)
        XCTAssertEqual(DroppyUI.Space.xl, 18)
        XCTAssertEqual(DroppyUI.Space.xxl, 24)
    }

    func testMotionTokensAreConsistent() {
        XCTAssertEqual(DroppyMotion.fast, 0.12)
        XCTAssertEqual(DroppyMotion.base, 0.20)
        XCTAssertEqual(DroppyMotion.slow, 0.30)
        XCTAssertEqual(DroppyUI.TextSize.micro, DroppyUI.TypeScale.micro)
        XCTAssertEqual(SettingsMetrics.background, DroppyUI.surface)
        XCTAssertEqual(SettingsMetrics.card, DroppyUI.surfaceCard)
        XCTAssertEqual(SettingsMetrics.secondary, DroppyUI.textSecondary)
        XCTAssertEqual(SettingsMetrics.tertiary, DroppyUI.textTertiary)
    }

    func testViewsAndWindowsUseOnlyApprovedTokensAndMinimumTypeSizes() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DroppyApp", isDirectory: true)

        let cornerRegex = try NSRegularExpression(pattern: #"cornerRadius:\s*([0-9]+(?:\.[0-9]+)?)"#)
        let fontRegex = try NSRegularExpression(pattern: #"(?:\.system\(size:|DroppyUI\.(?:font|display|number|mono)\()\s*([0-9]+(?:\.[0-9]+)?)"#)
        let hexRegex = try NSRegularExpression(pattern: #"Color\(hex:"#)

        var violations: [String] = []

        for subfolder in ["Views", "Windows"] {
            let folderURL = root.appendingPathComponent(subfolder, isDirectory: true)
            guard let enumerator = FileManager.default.enumerator(
                at: folderURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                let relative = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
                let text = try String(contentsOf: fileURL, encoding: .utf8)
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

                for (index, rawLine) in lines.enumerated() {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("//") { continue }
                    let line = String(rawLine)
                    let range = NSRange(line.startIndex..<line.endIndex, in: line)

                    for match in cornerRegex.matches(in: line, range: range) {
                        if let valueRange = Range(match.range(at: 1), in: line),
                           let value = Double(line[valueRange]),
                           !Self.allowedCornerRadii.contains(value) {
                            violations.append("\(relative):\(index + 1): off-scale cornerRadius \(value)")
                        }
                    }

                    for match in fontRegex.matches(in: line, range: range) {
                        if let valueRange = Range(match.range(at: 1), in: line),
                           let size = Double(line[valueRange]),
                           size < 9.5 {
                            violations.append("\(relative):\(index + 1): font size \(size) < 9.5")
                        }
                    }

                    if !Self.inlineHexAllowlist.contains(relative),
                       hexRegex.firstMatch(in: line, range: range) != nil {
                        violations.append("\(relative):\(index + 1): inline Color(hex:) outside semantic tokens")
                    }
                }
            }
        }

        XCTAssertTrue(violations.isEmpty, "Design-system lint violations:\n" + violations.joined(separator: "\n"))
    }
}
