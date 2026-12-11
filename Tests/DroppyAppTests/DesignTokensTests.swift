import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

final class DesignTokensTests: XCTestCase {
    @MainActor
    func testTransformAppliesLargeTypeAndContrastOnFirstLayout() {
        let originalScale = DroppyUI.typeScale
        let originalContrast = DroppyUI.increasedContrast
        defer {
            DroppyUI.typeScale = originalScale
            DroppyUI.increasedContrast = originalContrast
        }
        DroppyUI.typeScale = 1
        DroppyUI.increasedContrast = false
        let normal = NSColor(SettingsMetrics.secondary).alphaComponent
        let host = NSHostingView(rootView: TransformSheet(urls: [])
            .environment(\.dynamicTypeSize, .accessibility3)
            .environment(\.snapshotIncreaseContrast, true))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 560)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(DroppyUI.typeScale, DroppyUI.typeScale(for: .accessibility3))
        XCTAssertTrue(DroppyUI.increasedContrast)
        XCTAssertGreaterThan(NSColor(SettingsMetrics.secondary).alphaComponent, normal)
    }

    func testSpacingScaleIsOneOrderedEvenRhythm() {
        let scale = [
            DroppyUI.Space.xxs,
            DroppyUI.Space.xs,
            DroppyUI.Space.s,
            DroppyUI.Space.sm,
            DroppyUI.Space.m,
            DroppyUI.Space.ml,
            DroppyUI.Space.l,
            DroppyUI.Space.xl,
            DroppyUI.Space.xxl,
        ]
        XCTAssertEqual(scale, [2, 4, 6, 8, 10, 12, 14, 20, 24])
        XCTAssertEqual(scale, scale.sorted())
        XCTAssertEqual(Set(scale).count, scale.count)
    }

    func testTypeScaleIsOrderedAndKeepsReadableFloor() {
        XCTAssertEqual(DroppyUI.TextSize.caption, 9.5)
        XCTAssertEqual(DroppyUI.TextSize.body, 11)
        XCTAssertEqual(DroppyUI.TextSize.emphasis, 12.5)
        XCTAssertEqual(DroppyUI.TextSize.title, 15)
        XCTAssertLessThan(DroppyUI.TextSize.caption, DroppyUI.TextSize.body)
        XCTAssertLessThan(DroppyUI.TextSize.body, DroppyUI.TextSize.emphasis)
        XCTAssertLessThan(DroppyUI.TextSize.emphasis, DroppyUI.TextSize.title)
    }

    func testSharedRadiiStayOnTheContinuousCornerScale() {
        XCTAssertEqual(DroppyUI.rSmall, 10)
        XCTAssertEqual(DroppyUI.rTile, 14)
        XCTAssertEqual(DroppyUI.rCard, 18)
        XCTAssertEqual(DroppyUI.rWindow, 20)
        XCTAssertEqual(DroppyUI.rPanel, 22)
        XCTAssertLessThan(DroppyUI.rSmall, DroppyUI.rTile)
        XCTAssertLessThan(DroppyUI.rTile, DroppyUI.rCard)
        XCTAssertLessThan(DroppyUI.rCard, DroppyUI.rWindow)
        XCTAssertLessThan(DroppyUI.rWindow, DroppyUI.rPanel)
    }

    /// Large player/artwork type and the public ruler control are the only
    /// deliberate exceptions. SF Symbol sizing is ignored separately because
    /// symbol metrics are defined against the system font.
    private static let systemFontExemptionFiles = [
        "DroppyRulerSlider.swift",
        "NowPlayingLockWindow.swift",
        "Settings/SettingsArt.swift",
    ]

    /// Palette-like or public-interface files with a deliberate reason to keep
    /// raw values: the ruler's public default arguments cannot reference
    /// app-internal tokens, NotchKit owns third-party fallback brand colors,
    /// SettingsArt is generated illustration art, and SettingsModel is the
    /// route identity catalogue. Every ordinary view must use a token instead.
    private static let hardcodedColorExemptionFiles = [
        "DroppyRulerSlider.swift",
        "NotchKit.swift",
        "Settings/SettingsArt.swift",
        "Settings/SettingsModel.swift",
    ]

    func testViewsUseSemanticTypeTokensForText() throws {
        var violations: [String] = []
        for (path, source) in try viewSources() {
            let lines = source.components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                if let match = line.range(of: #"DroppyUI\.font\((\d+(?:\.\d+)?)"#, options: .regularExpression) {
                    // The documented exemption files keep deliberate numeric
                    // type — the ruler's public defaults and the generated
                    // illustration art scale numerically on purpose.
                    if Self.systemFontExemptionFiles.contains(where: { path.hasSuffix($0) }) { continue }
                    let number = String(line[match]).replacingOccurrences(of: "DroppyUI.font(", with: "")
                    if let size = Double(number), size <= 15 {
                        violations.append("\(path):\(index + 1) numeric type-scale font \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
                guard line.contains(".font(.system(size:") || line.contains("Font.system(size:") else { continue }
                let context = lines[max(0, index - 4)...index].joined(separator: " ")
                if context.contains("Image(systemName") { continue }
                if Self.systemFontExemptionFiles.contains(where: { path.hasSuffix($0) }) { continue }
                violations.append("\(path):\(index + 1) direct system text font \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    func testViewsDoNotHardCodeSemanticTokenColours() throws {
        let tokenHexes = [
            "#1219ED": "blue", "#6E7BF2": "accent", "#32D74B": "mint", "#FF9F0A": "amber",
            "#64D2FF": "activity", "#5B8DF6": "info", "#34D399": "success", "#5FD49A": "success",
            "#FBBF24": "caution", "#F0B249": "caution", "#FF6B6B": "danger", "#FF8A65": "agentStuck",
        ]
        var violations: [String] = []
        for (path, source) in try viewSources() {
            if Self.hardcodedColorExemptionFiles.contains(where: { path.hasSuffix($0) }) { continue }
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                for (hex, token) in tokenHexes {
                    let compactHex = hex.uppercased()
                    let upper = line.uppercased()
                    let literal = upper.contains(hex.uppercased()) || upper.contains(compactHex.replacingOccurrences(of: "#", with: "0X"))
                    guard literal, upper.contains("COLOR(HEX:") || upper.contains("TINT:") else { continue }
                    violations.append("\(path):\(index + 1) use DroppyUI.\(token) instead of \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    func testViewsDoNotIntroduceHardcodedColorLiterals() throws {
        let literalColor = try NSRegularExpression(
            pattern: ##"Color\(hex:\s*(?:"#?[0-9A-Fa-f]{6}"|0x[0-9A-Fa-f]{6})\s*\)"##
        )
        var violations: [String] = []
        for (path, source) in try viewSources() {
            if Self.hardcodedColorExemptionFiles.contains(where: { path.hasSuffix($0) }) { continue }
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                guard literalColor.firstMatch(in: line, range: range) != nil else { continue }
                violations.append("\(path):\(index + 1) move this colour into DroppyUI.Palette: \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    /// Fixed `.system(size:)` fonts cannot follow Dynamic Type, so user-facing
    /// text must use the DroppyUI scaling tokens everywhere — not just in
    /// Views/. The relay found 87 fixed-font hits across Services, Windows and
    /// Design that the Views-only scan never reached. SF Symbol sizing is
    /// exempt because symbol metrics are defined against the system font;
    /// fixture/review scaffolding is exempt because it never ships.
    func testFixedSystemFontsDoNotAppearOutsideExemptions() throws {
        var violations: [String] = []
        for (path, source) in try allAppSources() {
            if Self.systemFontExemptionFiles.contains(where: { path.hasSuffix($0) }) { continue }
            let lines = source.components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                guard line.contains(".font(.system(size:") || line.contains("Font.system(size:") else { continue }
                let context = lines[max(0, index - 4)...index].joined(separator: " ")
                if context.contains("Image(systemName") { continue }
                violations.append("\(path):\(index + 1) fixed system font bypasses Dynamic Type — use DroppyUI.font/mono")
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    private func allAppSources(file: StaticString = #filePath) throws -> [(path: String, source: String)] {
        var directory = URL(fileURLWithPath: String(describing: file)).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        let root = directory.appendingPathComponent("Sources/DroppyApp")
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var result: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let name = url.lastPathComponent
            // The token machinery itself and review/fixture scaffolding are exempt.
            if name.hasPrefix("DroppyDesign") || name.hasPrefix("SnapshotRenderer") || name.hasPrefix("SnapshotA11y") || name.contains("Review") { continue }
            let path = url.path.replacingOccurrences(of: root.path + "/", with: "")
            result.append((path, try String(contentsOf: url, encoding: .utf8)))
        }
        return result.sorted { $0.0 < $1.0 }
    }

    private func viewSources(file: StaticString = #filePath) throws -> [(path: String, source: String)] {
        var directory = URL(fileURLWithPath: String(describing: file)).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        let root = directory.appendingPathComponent("Sources/DroppyApp/Views")
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var result: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            result.append((url.path.replacingOccurrences(of: root.path + "/", with: ""), try String(contentsOf: url, encoding: .utf8)))
        }
        return result.sorted { $0.0 < $1.0 }
    }

}

extension DesignTokensTests {
    /// The large-type threshold and the floating-window cap live in one place:
    /// xLarge is still the default layout, xxxLarge is "large type", and a
    /// window never scales past 1.5×.
    func testLargeTypeThresholdAndWindowScaleCap() {
        XCTAssertFalse(DroppyUI.isLargeType(scale: 1.0))
        XCTAssertFalse(DroppyUI.isLargeType(scale: DroppyUI.typeScale(for: .xLarge)))
        XCTAssertTrue(DroppyUI.isLargeType(scale: DroppyUI.typeScale(for: .xxxLarge)))
        XCTAssertTrue(DroppyUI.isLargeType(scale: DroppyUI.typeScale(for: .accessibility3)))

        XCTAssertEqual(DroppyUI.windowScale(0.8), 1)
        XCTAssertEqual(DroppyUI.windowScale(1.0), 1)
        XCTAssertEqual(DroppyUI.windowScale(1.47), 1.47, accuracy: 0.001)
        XCTAssertEqual(DroppyUI.windowScale(2.0), 1.5)
    }
}

extension DesignTokensTests {
    /// `FlowChips` is shared by the note editor and the Clips type filters: six
    /// 80pt chips in a 300pt row wrap onto two rows instead of clipping.
    func testFlowChipsWrapsPastTheAvailableWidth() {
        let view = FlowChips(spacing: 6) {
            ForEach(0..<6, id: \.self) { _ in
                Color.clear.frame(width: 80, height: 24)
            }
        }
        .frame(width: 300)
        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertEqual(hosting.fittingSize.height, 54, accuracy: 0.5,
                       "two 24pt rows plus one 6pt gap")
    }
}
