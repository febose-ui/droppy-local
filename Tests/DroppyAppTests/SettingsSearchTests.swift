import XCTest
@testable import DroppyApp

@MainActor
final class SettingsSearchTests: XCTestCase {
    func testVisibleControlLabelsAreCoveredByRowLevelSearchIndex() throws {
        let labels = try visibleLabels()
        XCTAssertGreaterThanOrEqual(labels.count, 90, "the extraction must remain broad enough to prove coverage")
        let indexed = Set(SettingsSearchIndex.entries.map(\.label))
        let missing = labels.filter { !indexed.contains($0.label) }
        XCTAssertTrue(missing.isEmpty, missing.map { "\($0.label) (\($0.file))" }.joined(separator: "\n"))
    }

    func testEveryVisibleIndexEntryFindsItsExpectedPane() {
        let model = SettingsModel()
        var failures: [String] = []
        for entry in SettingsSearchIndex.entries where entry.terms.isEmpty {
            model.search = entry.label
            if !model.matches(entry.route) && !model.matches(entry.route.sidebarRow) {
                failures.append("\(entry.label) does not find \(entry.route)")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    func testUserSynonymsFindTheExpectedPane() {
        let cases: [(query: String, route: SettingsRoute)] = [
            ("dark mode", .appearance),
            ("login", .general),
            ("startup", .general),
            ("shortcut", .shortcuts),
            ("clipboard history", .clipboard),
            ("notch", .general),
        ]
        let model = SettingsModel()
        for test in cases {
            model.search = test.query
            XCTAssertTrue(model.matches(test.route) || model.matches(test.route.sidebarRow), "\(test.query) does not find \(test.route)")
        }
    }

    private struct VisibleLabel {
        let label: String
        let file: String
    }

    private func visibleLabels() throws -> [VisibleLabel] {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        let root = directory.appendingPathComponent("Sources/DroppyApp/Views/Settings")
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && !["BrowserPlaybackSettings.swift", "DropletDetailSheet.swift"].contains($0.lastPathComponent) }
        let patterns = [
            #"SToggleRow\(\s*(?:L10n\.s\()?"([^"]+)""#,
            #"SMenuRow\(\s*title:\s*(?:L10n\.s\()?"([^"]+)""#,
            #"SButtonRow\(\s*title:\s*(?:L10n\.s\()?"([^"]+)""#,
            #"SSliderRow\(\s*(?:L10n\.s\()?"([^"]+)""#,
            #"SSegmented\(\s*(?:L10n\.s\()?"([^"]+)""#,
            #"SStepper\(\s*(?:L10n\.s\()?"([^"]+)""#,
            #"SRow\(title:\s*(?:L10n\.s\()?"([^"]+)""#,
            #"SCheck\(\s*(?:L10n\.s\()?"([^"]+)""#,
        ]
        var result: [VisibleLabel] = []
        var seen = Set<String>()
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for pattern in patterns {
                let regex = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
                for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    guard let range = Range(match.range(at: 1), in: source) else { continue }
                    let label = String(source[range])
                    if seen.insert(label).inserted { result.append(VisibleLabel(label: label, file: file.lastPathComponent)) }
                }
            }
        }
        return result
    }
}
