import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

final class IntroTests: XCTestCase {
    func testFirstRunIntroUsesExistingShownKeyAndOnlyShowsOnce() {
        let name = "DroppyAppTests.Intro.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(IntroCenter.shownKey, "didShowIntro")
        XCTAssertTrue(IntroCenter.shouldShow(defaults: defaults))
        IntroCenter.markShown(defaults: defaults)
        XCTAssertFalse(IntroCenter.shouldShow(defaults: defaults))
    }

    func testIntroRowsCoverTheCoreDailyWorkflows() {
        let rows = IntroContent.rows
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows.map(\.title), [
            "Open the island",
            "Files and clipboard",
            "Shake for a Basket",
            "Pulse quick actions",
            "Settings and permissions",
        ])
        let details = rows.map(\.detail).joined(separator: "\n")
        XCTAssertTrue(details.contains("Hover the notch"))
        XCTAssertTrue(details.contains("Drop files"))
        XCTAssertTrue(details.contains("Shake while dragging"))
        XCTAssertTrue(details.contains("Pulse shortcut"))
        XCTAssertTrue(details.contains("Permissions"))
        XCTAssertTrue(IntroContent.privacyNote.contains("on this Mac"))
    }

    @MainActor
    func testIntroViewExpandsBeyondDefaultHeightAtXLargeDynamicType() {
        defer { DroppyUI.updateTypeScale(.large) }

        DroppyUI.updateTypeScale(.large)
        let defaultHost = NSHostingView(
            rootView: IntroView(openIsland: {}, openSettings: {})
                .environment(\.dynamicTypeSize, .large)
        )
        defaultHost.frame = NSRect(x: 0, y: 0, width: 500, height: 800)
        defaultHost.layoutSubtreeIfNeeded()

        DroppyUI.updateTypeScale(.accessibility3)
        let xlargeHost = NSHostingView(
            rootView: IntroView(openIsland: {}, openSettings: {})
                .environment(\.dynamicTypeSize, .accessibility3)
        )
        xlargeHost.frame = NSRect(x: 0, y: 0, width: 500, height: 900)
        xlargeHost.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(xlargeHost.fittingSize.height, defaultHost.fittingSize.height)
        XCTAssertGreaterThan(xlargeHost.fittingSize.height, 460)
    }
}
