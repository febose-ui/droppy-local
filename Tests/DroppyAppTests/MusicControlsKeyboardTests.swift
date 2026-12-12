import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// The volume ruler is drawn from shapes, so it does not inherit AppKit slider
/// keyboard behaviour. Its keyboard path must be explicit, focused and exactly
/// as bounded as the VoiceOver adjustable path.
final class MusicControlsKeyboardTests: XCTestCase {
    func testKeyboardVolumeAdjustmentStepsByFiveAndClampsAtTheEnds() {
        XCTAssertEqual(MusicVolumeKeyboard.adjustedPercent(current: 50, forward: true), 55)
        XCTAssertEqual(MusicVolumeKeyboard.adjustedPercent(current: 50, forward: false), 45)
        XCTAssertEqual(MusicVolumeKeyboard.adjustedPercent(current: 98, forward: true), 100)
        XCTAssertEqual(MusicVolumeKeyboard.adjustedPercent(current: 2, forward: false), 0)
        XCTAssertEqual(MusicVolumeKeyboard.adjustedPercent(current: 100, forward: true), 100)
        XCTAssertEqual(MusicVolumeKeyboard.adjustedPercent(current: 0, forward: false), 0)
    }


    @MainActor
    func testEnabledVolumeRulerMaterializesAKeyViewParticipantBesideMute() async throws {
        let player = NowPlayingService(automaticallyPoll: false)
        let control = IslandVolumeSlider(player: player, tint: .white, enabled: true)
            .frame(width: 300, height: 26)
            .environment(\.colorScheme, .dark)
        let hosting = NSHostingView(rootView: AnyView(control))
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 26)
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 300, height: 26),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }

        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(20))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        window.recalculateKeyViewLoop()

        var views: [NSView] = []
        func walk(_ view: NSView) {
            views.append(view)
            view.subviews.forEach(walk)
        }
        walk(hosting)
        let keyViewProxies = views.filter { String(describing: type(of: $0)) == "KeyViewProxy" }
        XCTAssertEqual(keyViewProxies.count, 2,
                       "mute plus the custom volume ruler must both be reachable from the keyboard")
    }

    func testVolumeRulerIsFocusableAndHandlesHorizontalAndVerticalArrows() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DroppyApp/Views/MusicControls.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains(".focusable(enabled)"), "the custom ruler must enter the key-view loop while it is enabled")
        for key in [".leftArrow", ".rightArrow", ".upArrow", ".downArrow"] {
            XCTAssertTrue(source.contains(".onKeyPress(\(key))"), "missing keyboard handler for \(key)")
        }
        XCTAssertTrue(source.contains("MusicVolumeKeyboard.adjustedPercent"), "keyboard and VoiceOver must share one clamped adjustment seam")
    }
}
