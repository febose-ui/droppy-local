import SwiftUI
import XCTest
@testable import DroppyApp

/// Every island page must draw its empty, loading and error presentation
/// with the shared pieces in DroppyStates.swift. A hand-rolled `emptyState`
/// property drifts in typography and spacing within a release or two —
/// that is how the pages diverged before this test existed. Inline filter
/// notices inside a populated list are not page-level empty states and are
/// outside this rule.
final class IslandPageStateConsistencyTests: XCTestCase {

    private func projectRoot() -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        return directory
    }

    private let pageFiles = [
        "IslandClipboardView+List.swift", "IslandClipboardView.swift", "IslandFilesView.swift",
        "IslandTodayView.swift", "IslandDayList.swift", "IslandDayList+Rows.swift", "IslandDayList+Strips.swift", "IslandHomeworkView.swift",
        "IslandNotesView.swift", "IslandNotesView+Composer.swift", "IslandAgentsView.swift",
    ]

    func testIslandPagesDoNotHandRollEmptyStates() throws {
        let views = projectRoot().appendingPathComponent("Sources/DroppyApp/Views")
        var violations: [String] = []
        for file in pageFiles {
            let url = views.appendingPathComponent(file)
            guard let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
            // A thin `var emptyState` adapter that delegates to the shared
            // component is fine; what fails is an empty presentation whose
            // layout is hand-rolled from primitives instead.
            let lines = source.components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("var emptyState") || trimmed.hasPrefix("private var emptyState") else { continue }
                let body = lines[index...].prefix(30).joined(separator: "\n")
                if !body.contains("EmptyState(") {
                    violations.append("\(file):\(index + 1) hand-rolled emptyState layout — use the shared EmptyState")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }

    /// The pages named in the brief must each reach the shared component
    /// somewhere, so the rule above cannot be satisfied by deleting the
    /// empty state entirely.
    func testIslandPagesUseTheSharedEmptyState() throws {
        let views = projectRoot().appendingPathComponent("Sources/DroppyApp/Views")
        let required: [String: String] = [
            "IslandClipboardView+List.swift": "Clips",
            "IslandFilesView.swift": "Files",
            "IslandTodayView.swift": "Schedule",
            "IslandDayList.swift": "Schedule day list",
            "IslandHomeworkView.swift": "Homework",
            "IslandNotesView+Composer.swift": "Notes",
        ]
        for (file, page) in required {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(source.contains("EmptyState("),
                          "\(page) (\(file)) never uses the shared EmptyState")
        }

        let loadingFiles: [String: String] = [
            "IslandTodayView.swift": "Schedule",
            "IslandHomeworkView.swift": "Homework",
            "IslandAgentsView.swift": "Agents",
        ]
        for (file, page) in loadingFiles {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(source.contains("QuietLoadingState("),
                          "\(page) (\(file)) never uses the shared QuietLoadingState")
        }
    }

    /// The page header's fixed 30pt height cannot hold a title plus a stacked
    /// subtitle once text scales: measured at the shipped type steps, the pair
    /// is ~31pt at 1.0 and grows from there, so the divider at the header's
    /// bottom edge cut through the subtitle. Keep the stacked look at 1.0 and
    /// move the subtitle inline from the first larger step.
    func testHeaderMovesTheSubtitleInlineBeforeItWouldMeetTheDivider() {
        typealias Template = IslandPageTemplate<EmptyView, EmptyView, EmptyView>
        XCTAssertTrue(Template.headerStacksSubtitle(scale: 1.0))
        XCTAssertFalse(Template.headerStacksSubtitle(scale: DroppyUI.typeScale(for: .xLarge)))
        XCTAssertFalse(Template.headerStacksSubtitle(scale: DroppyUI.typeScale(for: .accessibility3)))
    }
}
