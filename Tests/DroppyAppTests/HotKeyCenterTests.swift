import Carbon.HIToolbox
import CoreServices
import Foundation
import XCTest
@testable import DroppyApp

/// Real `RegisterEventHotKey`/`UnregisterEventHotKey` calls in the test
/// process — the only way to prove the status API reports what Carbon
/// actually answered. Every registration is unregistered before the test
/// exits; probe combos are all-modifier function keys nothing sane binds.
@MainActor
final class HotKeyCenterTests: XCTestCase {
    private let probeCombos: [KeyCombo] = [kVK_F18, kVK_F17, kVK_F19, kVK_F20].map {
        KeyCombo(keyCode: $0, modifiers: cmdKey | optionKey | shiftKey | controlKey)
    }

    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    /// The first combo in the probe list that this host will actually give us.
    private func claimableCombo(on center: HotKeyCenter) throws -> KeyCombo {
        for combo in probeCombos {
            if center.registerDetailed(keyCode: combo.keyCode, modifiers: combo.modifiers, action: {}) == .registered {
                return combo
            }
        }
        throw XCTSkip("every probe combo is already owned on this host — cannot exercise registration")
    }

    func testRealCarbonRegistrationReportsTakenThenCleansUp() throws {
        let first = HotKeyCenter()
        defer { first.unregisterAll() }
        let combo = try claimableCombo(on: first)

        // A second registration of the same combo must report, not steal —
        // both from a second center (same event target, different signature)
        // and from the owning center itself.
        let second = HotKeyCenter()
        defer { second.unregisterAll() }
        XCTAssertEqual(
            second.registerDetailed(keyCode: combo.keyCode, modifiers: combo.modifiers) {},
            .alreadyTaken,
            "a duplicate combo must surface as taken, never as registered"
        )
        XCTAssertNotEqual(
            first.registerDetailed(keyCode: combo.keyCode, modifiers: combo.modifiers) {},
            .registered
        )

        // Deregistration really gives the key back: the same combo registers
        // cleanly immediately afterwards.
        first.unregisterAll()
        XCTAssertEqual(
            first.registerDetailed(keyCode: combo.keyCode, modifiers: combo.modifiers) {},
            .registered
        )
    }

    func testLauncherCenterSharesTheSameEventTargetHonesty() throws {
        let launcher = LauncherHotKeyCenter()
        defer { launcher.unregisterAll() }
        var combo: KeyCombo?
        for candidate in probeCombos {
            if launcher.registerDetailed(keyCode: candidate.keyCode, modifiers: candidate.modifiers, action: {}) == .registered {
                combo = candidate
                break
            }
        }
        guard let combo else {
            throw XCTSkip("every probe combo is already owned on this host — cannot exercise registration")
        }

        // Both centers target GetApplicationEventTarget(), so a combo held
        // by one is honestly unavailable to the other.
        let probe = HotKeyCenter()
        defer { probe.unregisterAll() }
        XCTAssertNotEqual(
            probe.registerDetailed(keyCode: combo.keyCode, modifiers: combo.modifiers) {},
            .registered
        )
        launcher.unregisterAll()
        XCTAssertEqual(
            probe.registerDetailed(keyCode: combo.keyCode, modifiers: combo.modifiers) {},
            .registered
        )
    }

    func testStatusMappingKeepsRealOSStatus() {
        XCTAssertEqual(HotKeyRegistration.of(noErr), .registered)
        XCTAssertEqual(HotKeyRegistration.of(OSStatus(eventHotKeyExistsErr)), .alreadyTaken)
        XCTAssertEqual(HotKeyRegistration.of(OSStatus(eventHotKeyInvalidErr)), .alreadyTaken)
        XCTAssertEqual(HotKeyRegistration.of(-1), .failed(-1))
        XCTAssertEqual(HotKeyRegistration.of(OSStatus(paramErr)), .failed(OSStatus(paramErr)))
    }

    // MARK: - Proactive advisories

    func testAdvisorFlagsTheKnownSpaceCombos() {
        // The headline case: ⌥ Space is NBSP text entry, not a free key.
        let nbsp = HotKeyAdvisor.advisories(for: KeyCombo(keyCode: kVK_Space, modifiers: optionKey))
        XCTAssertEqual(nbsp.count, 1)
        XCTAssertTrue(nbsp[0].message.contains("non-breaking space"))
        XCTAssertEqual(nbsp[0].owner, "macOS")

        XCTAssertEqual(
            HotKeyAdvisor.advisories(for: KeyCombo(keyCode: kVK_Space, modifiers: cmdKey)).first?.owner,
            "Spotlight"
        )
        XCTAssertEqual(
            HotKeyAdvisor.advisories(for: KeyCombo(keyCode: kVK_Space, modifiers: cmdKey | optionKey)).first?.owner,
            "Spotlight"
        )
        XCTAssertEqual(
            HotKeyAdvisor.advisories(for: KeyCombo(keyCode: kVK_Space, modifiers: controlKey)).first?.owner,
            "Input Sources"
        )
        XCTAssertEqual(
            HotKeyAdvisor.advisories(for: KeyCombo(keyCode: kVK_Space, modifiers: controlKey | optionKey)).first?.owner,
            "Input Sources"
        )

        // The shipped defaults and the new Pulse default collide with nothing.
        XCTAssertTrue(HotKeyAdvisor.advisories(for: LauncherCenter.defaultHotkey).isEmpty)
        for action in ShortcutAction.allCases {
            guard let combo = action.defaultCombo else { continue }
            XCTAssertTrue(HotKeyAdvisor.advisories(for: combo).isEmpty,
                          "default \(action.rawValue) should not collide with macOS")
        }
    }

    /// The all-shortcuts list must surface a collision even when Carbon
    /// accepted the key, and must name the rival once it was refused.
    func testAllShortcutsRowSubtitleReportsAdvisoryAndRefusal() {
        let colliding = KeyCombo(keyCode: kVK_Space, modifiers: optionKey)
        let combos = [ShortcutAction.newNote: colliding]
        let advisory = ShortcutCenter.rowSubtitle(for: .newNote, combos: combos, refused: [])
        XCTAssertTrue(advisory.contains("non-breaking space"))
        let refused = ShortcutCenter.rowSubtitle(for: .newNote, combos: combos, refused: [.newNote])
        XCTAssertTrue(refused.contains("Pick a different shortcut"))
        XCTAssertTrue(refused.contains("macOS"))
        XCTAssertEqual(ShortcutCenter.rowSubtitle(for: .newNote, combos: [:], refused: []),
                       ShortcutGroup.shelf.title)
    }

    func testRefusalNoteNamesTheKnownRival() {
        let nbsp = HotKeyAdvisor.refusalNote(for: KeyCombo(keyCode: kVK_Space, modifiers: optionKey))
        XCTAssertTrue(nbsp.contains("non-breaking space"), "refusal must say why ⌥ Space is bad")
        XCTAssertTrue(nbsp.contains("macOS"))

        let generic = HotKeyAdvisor.refusalNote(
            for: KeyCombo(keyCode: kVK_ANSI_P, modifiers: cmdKey | optionKey | controlKey | shiftKey))
        XCTAssertTrue(generic.contains("another app or macOS"))
    }
}
