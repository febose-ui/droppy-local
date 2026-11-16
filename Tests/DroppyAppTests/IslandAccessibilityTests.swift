import XCTest
@testable import DroppyApp

/// The island's icon-only controls convey their state with a glyph or a tint.
/// These labels are what VoiceOver says instead, so the action and the state
/// must both survive.
final class IslandAccessibilityTests: XCTestCase {
    func testDoneAndStarLabelsNameTheSubjectAndState() {
        XCTAssertEqual(
            IslandAccessibility.doneToggle(isDone: false, subject: "Essay plan"),
            "Mark as done: Essay plan"
        )
        XCTAssertEqual(
            IslandAccessibility.doneToggle(isDone: true, subject: "Essay plan"),
            "Mark as not done: Essay plan"
        )
        XCTAssertEqual(IslandAccessibility.doneToggle(isDone: false, subject: ""), "Mark as done")

        XCTAssertEqual(
            IslandAccessibility.starToggle(isStarred: false, subject: "Call mum"),
            "Star note: Call mum"
        )
        XCTAssertEqual(
            IslandAccessibility.starToggle(isStarred: true, subject: "Call mum"),
            "Unstar note: Call mum"
        )
    }

    func testPinPauseAndPagerLabelsReflectState() {
        XCTAssertEqual(IslandAccessibility.pinToggle(isPinned: false), "Pin")
        XCTAssertEqual(IslandAccessibility.pinToggle(isPinned: true), "Unpin")
        XCTAssertEqual(IslandAccessibility.clipboardPause(isPaused: false), "Pause clipboard tracking")
        XCTAssertEqual(IslandAccessibility.clipboardPause(isPaused: true), "Resume clipboard history")
        XCTAssertEqual(IslandAccessibility.pager(caption: "Agents", badge: false), "Agents")
        XCTAssertEqual(IslandAccessibility.pager(caption: "Agents", badge: true), "Agents, needs attention")
    }

    func testClipLabelFoldsIconOnlyStateIntoWords() {
        let plain = IslandAccessibility.clip(kind: "Text", ago: "2 min ago", pinned: false, starred: false)
        XCTAssertEqual(plain, "Text clip, 2 min ago")
        let marked = IslandAccessibility.clip(kind: "Link", ago: "now", pinned: true, starred: true)
        XCTAssertEqual(marked, "Link clip, starred, pinned, now")
        XCTAssertTrue(marked.contains("pinned"))
        XCTAssertFalse(plain.contains("pinned"))
    }
}
