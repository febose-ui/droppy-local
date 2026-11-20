import XCTest
@testable import DroppyApp

/// Regressions from the 2026-11-20 Settings / Basket / screenshot source hunt.
/// Only temporary preference domains and temporary files are used.
final class Hunt1120SettingsTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    /// An out-of-range shake value (an old build, or an imported JSON file)
    /// used to index the label array directly and trap while drawing Settings.
    func testShakeSensitivityLabelClampsOutOfRangeValues() {
        XCTAssertEqual(ShakeDetector.sensitivityLabel(for: -9), "Gentle")
        XCTAssertEqual(ShakeDetector.sensitivityLabel(for: 0), "Gentle")
        XCTAssertEqual(ShakeDetector.sensitivityLabel(for: 2), "Balanced")
        XCTAssertEqual(ShakeDetector.sensitivityLabel(for: 4), "Strong")
        XCTAssertEqual(ShakeDetector.sensitivityLabel(for: 99), "Strong")
        XCTAssertEqual(ShakeDetector.sensitivityLabel(for: Int.max), "Strong")
    }

    /// A fresh install (or a Hard reset) has no non-default `settings.*` values.
    /// Its export must still be importable instead of reading as a foreign file.
    func testAnUntouchedInstallCanExportAndImportItsSettings() throws {
        let source = TestDefaults.make("Hunt1120.export.source").defaults
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Hunt1120-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        try SettingsTransfer.export(to: url, defaults: source)
        let payload = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertNotNil(payload?[SettingsTransfer.exportMarkerKey])

        let target = TestDefaults.make("Hunt1120.export.target").defaults
        target.set(true, forKey: "settings.keepThis")
        XCTAssertNoThrow(try SettingsTransfer.importSettings(from: url, defaults: target))
        XCTAssertEqual(target.object(forKey: "settings.keepThis") as? Bool, true,
                       "an empty export is a no-op, not a wipe")
        XCTAssertNil(target.object(forKey: SettingsTransfer.exportMarkerKey),
                     "the export marker is not a real preference")
    }

    /// Recognition of a large screenshot finishes after the card can have been
    /// replaced. Its text must not appear on, or be copied from, the new card.
    func testOCRResultFromAPreviousScreenshotIsNotAppliedToTheNewCard() {
        let old = ScreenshotItem(id: UUID(), filename: "Screenshot old.png")
        let new = ScreenshotItem(id: UUID(), filename: "Screenshot new.png")

        XCTAssertEqual(ScreenshotMonitorService.appliedText("from old", to: old, from: old.id)?.extractedText,
                       "from old")
        XCTAssertNil(ScreenshotMonitorService.appliedText("from old", to: new, from: old.id))
        XCTAssertNil(ScreenshotMonitorService.appliedText("from old", to: nil, from: old.id))
        XCTAssertEqual(ScreenshotMonitorService.appliedText("", to: new, from: new.id)?.extractedText,
                       "No readable text detected")
    }
}
