import XCTest
@testable import DroppyApp

/// The island's icon-only controls convey their state with a glyph or a tint.
/// These labels are what VoiceOver says instead, so the action and the state
/// must both survive.
final class IslandAccessibilityTests: XCTestCase {
    func testDesignTokenTextContrastMeetsWCAGAA() {
        let islandTertiary = WCAGContrast.compositedWhite(alpha: DroppyUI.textTertiaryOpacity, over: DroppyUI.windowRGB)
        XCTAssertGreaterThanOrEqual(WCAGContrast.ratio(foreground: islandTertiary, background: DroppyUI.windowRGB), 4.5)
        let islandSecondary = WCAGContrast.compositedWhite(alpha: DroppyUI.textSecondaryOpacity, over: DroppyUI.windowRGB)
        XCTAssertGreaterThanOrEqual(WCAGContrast.ratio(foreground: islandSecondary, background: DroppyUI.windowRGB), 4.5)

        let settingsTertiary = WCAGContrast.compositedWhite(alpha: SettingsMetrics.tertiaryOpacity, over: SettingsMetrics.backgroundRGB)
        XCTAssertGreaterThanOrEqual(WCAGContrast.ratio(foreground: settingsTertiary, background: SettingsMetrics.backgroundRGB), 4.5)
        let settingsSecondary = WCAGContrast.compositedWhite(alpha: SettingsMetrics.secondaryOpacity, over: SettingsMetrics.backgroundRGB)
        XCTAssertGreaterThanOrEqual(WCAGContrast.ratio(foreground: settingsSecondary, background: SettingsMetrics.backgroundRGB), 4.5)

        let lightTertiary = WCAGContrast.compositedBlack(alpha: ShortcutSettingsPalette.lightTertiaryOpacity, over: 0xFFFFFF)
        XCTAssertGreaterThanOrEqual(WCAGContrast.ratio(foreground: lightTertiary, background: 0xFFFFFF), 4.5)
        let lightSecondary = WCAGContrast.compositedBlack(alpha: ShortcutSettingsPalette.lightSecondaryOpacity, over: 0xFFFFFF)
        XCTAssertGreaterThanOrEqual(WCAGContrast.ratio(foreground: lightSecondary, background: 0xFFFFFF), 4.5)
    }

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

    func testSpeedLabelsFollowTheStoredIndexAndFallBackToNormal() {
        XCTAssertEqual(IslandAccessibility.speedLabel(index: 0), "Slowest")
        XCTAssertEqual(IslandAccessibility.speedLabel(index: 1), "Normal")
        XCTAssertEqual(IslandAccessibility.speedLabel(index: 2), "Fast")
        XCTAssertEqual(IslandAccessibility.speedLabel(index: 3), "Fastest")
        // An unset or out-of-range value is the default speed, not an error.
        XCTAssertEqual(IslandAccessibility.speedLabel(index: 9), "Normal")
    }

    func testRemoveLabelNamesTheItemOnlyWhenThereIsOne() {
        XCTAssertEqual(IslandAccessibility.removeItem(kind: "app", name: "Xcode"), "Remove app: Xcode")
        XCTAssertEqual(IslandAccessibility.removeItem(kind: "folder", name: "Downloads"), "Remove folder: Downloads")
        XCTAssertEqual(IslandAccessibility.removeItem(kind: "folder", name: ""), "Remove folder")
    }

    func testSuggestedDueAndHandoffLabelsFoldTheirState() {
        XCTAssertEqual(IslandAccessibility.suggestedDue(label: "Tomorrow 5pm"), "Suggested due Tomorrow 5pm")
        XCTAssertEqual(IslandAccessibility.openHandoff(tool: "Codex", status: "Running"), "Open Codex, Running")
        XCTAssertEqual(IslandAccessibility.openHandoff(tool: "Codex", status: ""), "Open Codex")
    }

    func testAccentSwatchSaysPositionAndSelection() {
        XCTAssertEqual(
            IslandAccessibility.accentSwatch(index: 0, count: 12, selected: false),
            "Accent colour 1 of 12"
        )
        XCTAssertEqual(
            IslandAccessibility.accentSwatch(index: 8, count: 12, selected: true),
            "Accent colour 9 of 12, selected"
        )
    }

    func testSeekStepsByFiveHundredthsAndStopsAtTheTrackEnds() {
        // Each arrow press moves one step, matching the VoiceOver adjust action.
        XCTAssertEqual(IslandAccessibility.seekFraction(current: 0.5, forward: true), 0.55, accuracy: 1e-9)
        XCTAssertEqual(IslandAccessibility.seekFraction(current: 0.5, forward: false), 0.45, accuracy: 1e-9)
        // Past either end the target clamps rather than leaving the track.
        XCTAssertEqual(IslandAccessibility.seekFraction(current: 0.98, forward: true), 1, accuracy: 1e-9)
        XCTAssertEqual(IslandAccessibility.seekFraction(current: 0.02, forward: false), 0, accuracy: 1e-9)
        XCTAssertEqual(IslandAccessibility.seekFraction(current: 1, forward: true), 1, accuracy: 1e-9)
    }

    func testBasketChromeLabelsConveyActionAndToggleState() {
        XCTAssertEqual(IslandAccessibility.basketUndoClear(), "Undo clear")
        XCTAssertEqual(IslandAccessibility.basketClose(), "Clear and close Basket")
        XCTAssertEqual(IslandAccessibility.basketClearAfterDrop(isOn: true), "Clear after drop, on")
        XCTAssertEqual(IslandAccessibility.basketClearAfterDrop(isOn: false), "Clear after drop, off")
        XCTAssertEqual(IslandAccessibility.basketDragAll(count: 3), "Drag all 3 files out")
    }
}
