import XCTest
@testable import DroppyApp

final class SettingsAccessibilityEnforcementTests: XCTestCase {
    func testOwnedAnimationTransitionAndSymbolEffectsAreReduceMotionAware() throws {
        let root = try repositoryRoot()
        let trigger = try NSRegularExpression(pattern: #"withAnimation\(|\.animation\(|\.transition\(|\.symbolEffect\("#)
        let gate = try NSRegularExpression(pattern: #"reduceMotion|systemReduceMotion|Motion\.adaptive|ListMotion|IslandMotion"#)
        var violations: [String] = []
        for file in try ownedSwiftFiles(root: root) {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                guard trigger.firstMatch(in: line, range: range) != nil else { continue }
                let context = lines[max(0, index - 5)...min(lines.count - 1, index + 5)].joined(separator: "\n")
                if gate.firstMatch(in: context, range: NSRange(context.startIndex..., in: context)) == nil {
                    violations.append("\(file.lastPathComponent):\(index + 1) unguarded motion: \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    func testOwnedTranslucentMaterialsHaveReduceTransparencyFallbacks() throws {
        let root = try repositoryRoot()
        var violations: [String] = []
        for file in try ownedSwiftFiles(root: root) {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() where line.contains("Material") {
                let context = lines[max(0, index - 8)...min(lines.count - 1, index + 8)].joined(separator: "\n")
                if !context.contains("reduceTransparency") && !context.contains("snapshotReduceTransparency") {
                    violations.append("\(file.lastPathComponent):\(index + 1) material without opaque fallback")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    func testSettingsTextAndIconContrastPairsMeetWCAGInEveryMode() {
        func contrastedWhite(_ base: Double, increased: Bool) -> Double {
            increased ? 1 - (1 - base) * 0.35 : base
        }
        func contrastedBlack(_ base: Double, increased: Bool) -> Double {
            increased ? 1 - (1 - base) * 0.35 : base
        }
        var rows: [(name: String, ratio: Double, minimum: Double)] = []
        for increased in [false, true] {
            let mode = increased ? "dark-increase-contrast" : "dark"
            for (name, opacity, minimum) in [
                ("settings-primary", 0.96, 4.5),
                ("settings-secondary", SettingsMetrics.secondaryOpacity, 4.5),
                ("settings-tertiary/icons", SettingsMetrics.tertiaryOpacity, 3.0),
            ] as [(String, Double, Double)] {
                let alpha = contrastedWhite(opacity, increased: increased)
                let fg = WCAGContrast.compositedWhite(alpha: alpha, over: SettingsMetrics.backgroundRGB)
                rows.append(("\(mode)/\(name)", WCAGContrast.ratio(foreground: fg, background: SettingsMetrics.backgroundRGB), minimum))
            }
            for (name, hex, minimum) in [
                ("error-on-card", 0xFF8A8A as UInt32, 4.5),
                ("info-on-card", 0x5B8DF6 as UInt32, 4.5),
                ("success-icon-on-card", 0x30D158 as UInt32, 3.0),
                ("caution-icon-on-card", 0xFBBF24 as UInt32, 3.0),
            ] as [(String, UInt32, Double)] {
                rows.append(("\(mode)/\(name)", WCAGContrast.ratio(foreground: WCAGContrast.rgb(hex), background: 0x1C1C1C), minimum))
            }

            let lightMode = increased ? "light-increase-contrast" : "light"
            for (name, opacity) in [
                ("shortcut-secondary", ShortcutSettingsPalette.lightSecondaryOpacity),
                ("shortcut-tertiary", ShortcutSettingsPalette.lightTertiaryOpacity),
            ] as [(String, Double)] {
                let alpha = contrastedBlack(opacity, increased: increased)
                let fg = WCAGContrast.compositedBlack(alpha: alpha, over: 0xFFFFFF)
                rows.append(("\(lightMode)/\(name)", WCAGContrast.ratio(foreground: fg, background: 0xFFFFFF), 4.5))
            }
            for (name, hex) in [
                ("light-success", Self.hex(DroppyUI.Palette.lightSuccessGreenHex)),
                ("light-warning", Self.hex(DroppyUI.Palette.lightWarningOrangeHex)),
            ] as [(String, UInt32)] {
                rows.append(("\(lightMode)/\(name)", WCAGContrast.ratio(foreground: WCAGContrast.rgb(hex), background: 0xFFFFFF), 4.5))
            }
        }
        for row in rows { print("SETTINGS_CONTRAST \(row.name) ratio=\(String(format: "%.2f", row.ratio)) minimum=\(row.minimum)") }
        let failures = rows.filter { $0.ratio < $0.minimum }.map { "\($0.name): \($0.ratio) < \($0.minimum)" }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    func testEveryMatrixSettingsPaneHasAScrollingShellForAccessibilityType() throws {
        let root = try repositoryRoot()
        let expectations: [String: (file: String, tokens: [String])] = [
            "general": ("SettingsPanes.swift", ["SPage"]),
            "account": ("SettingsLocalAccountPane.swift", ["SPage"]),
            "usage": ("SettingsUsagePane.swift", ["SPage"]),
            "store": ("DropletStorePane.swift", ["ScrollView"]),
            "shelf": ("SettingsShelfPanes.swift", ["SPage"]),
            "basket": ("SettingsShelfPanes.swift", ["SPage"]),
            "clipboard": ("SettingsClipboardPane.swift", ["SPage"]),
            "lockScreen": ("SettingsLockScreenPane.swift", ["SPinnedPage", "ScrollView"]),
            "shortcuts": ("SettingsShortcutsPane+Content.swift", ["ScrollView"]),
            "liveActivities": ("SettingsLiveActivitiesPane.swift", ["SPinnedPage", "ScrollView"]),
            "about": ("SettingsAboutPane.swift", ["SPage"]),
            "audioControl": ("SettingsDropletPanes.swift", ["SPage"]),
            "converter": ("SettingsDropletPanes.swift", ["SPage"]),
            "dropletsParity": ("ParityDropletsPane.swift", ["SPage"]),
            "integrations": ("SettingsIntegrationsPane.swift", ["SPage"]),
            "appearance": ("SettingsPanes.swift", ["SPage"]),
            "permissions": ("SettingsPanes.swift", ["SPage"]),
        ]
        XCTAssertEqual(Set(expectations.keys), Set(SnapshotRenderer.settingsMatrixScenes.map { "\($0.route)" }.map { rawRouteName($0) }))
        var failures: [String] = []
        for (route, expectation) in expectations {
            let url = root.appendingPathComponent("Sources/DroppyApp/Views/Settings/\(expectation.file)")
            let source = try String(contentsOf: url, encoding: .utf8)
            if !expectation.tokens.contains(where: { source.contains($0) }) {
                failures.append("\(route): \(expectation.file) has no scrolling shell token")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }


    func testSpeedSelectionAddsShapeChannelWhenDifferentiatingWithoutColour() throws {
        let root = try repositoryRoot()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Views/Settings/SettingsSelectionRows.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("accessibilityDifferentiateWithoutColor"))
        XCTAssertTrue(source.contains("speed == index && differentiateWithoutColor"))
        XCTAssertTrue(source.contains(".strokeBorder(SettingsMetrics.secondary"))
    }

    private static func hex(_ string: String) -> UInt32 {
        UInt32(string.dropFirst(), radix: 16) ?? 0
    }

    private func rawRouteName(_ description: String) -> String {
        // SettingsRoute's CustomStringConvertible is the enum case name in these tests.
        description
    }

    private func ownedSwiftFiles(root: URL) throws -> [URL] {
        var files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Sources/DroppyApp/Views/Settings"), includingPropertiesForKeys: nil)
        files += try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Sources/DroppyApp/Design"), includingPropertiesForKeys: nil)
        files.append(root.appendingPathComponent("Sources/DroppyApp/Windows/SettingsWindow.swift"))
        let excluded = ["SnapshotRenderer", "SnapshotA11yOverrides", "IslandMotion", "ListMotion", "ImageDownsampler"]
        return files.filter { file in
            file.pathExtension == "swift" && !excluded.contains(where: { file.lastPathComponent.contains($0) })
        }
    }

    private func repositoryRoot() throws -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        return directory
    }
}
