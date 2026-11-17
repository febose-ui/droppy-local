import AppKit
import XCTest
@testable import DroppyApp

/// Sleep / wake and display-notification checks.
///
/// Finding from the 2026-11-17 gap pass: the app has **no** dedicated sleep/wake
/// observer. Display changes reach it through
/// `NSApplication.didChangeScreenParametersNotification` (`NotchPanel.screenParametersDidChange`),
/// and islands are rebuilt only when `DisplayLayout` changes. The recurring pointer
/// timers are main-RunLoop timers that are re-armed only when their interval changes
/// (`NotchPanel.schedulePointerTimer`), so a wake cannot stack a second timer or
/// cancel the running one. App Nap is held through `NapGate`, whose holder set is
/// idempotent.
///
/// These tests post the *real* NSWorkspace wake/sleep notifications through
/// `NSWorkspace.shared.notificationCenter` in-process, prove a wake notification is
/// observable, and exercise the pure display/holder helpers for idempotency. A real
/// sleep/wake transition on hardware is not verifiable here — see docs/drop-automation.md.
@MainActor
final class DisplayWakeTests: XCTestCase {
    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    /// Thread-safe counter for notification callbacks. Notifications are posted on
    /// this test's main actor, but the box keeps the assertions race-free regardless
    /// of the observer queue.
    private final class CountBox: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Int] = [:]
        func increment(_ key: String) {
            lock.lock(); values[key, default: 0] += 1; lock.unlock()
        }
        func value(_ key: String) -> Int {
            lock.lock(); defer { lock.unlock() }; return values[key] ?? 0
        }
    }

    /// A real NSWorkspace wake notification posted to its notification centre is
    /// delivered to an in-process observer exactly once. This is the seam a future
    /// production observer would use; NotificationCenter never dedups, so such an
    /// observer must guard its own state instead of assuming it is called once.
    func testWakeNotificationsReachInProcessObserversExactlyOnce() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.screensDidWakeNotification,
        ]
        let counts = CountBox()
        let tokens = names.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in
                counts.increment(name.rawValue)
            }
        }
        defer { tokens.forEach { center.removeObserver($0) } }

        for name in names { center.post(name: name, object: NSWorkspace.shared) }

        for name in names {
            XCTAssertEqual(counts.value(name.rawValue), 1, "\(name.rawValue) reaches one observer once")
        }
    }

    /// Repeated wake posts must not duplicate or drop a display choice. `pick` is
    /// the pure selection the islands use; a wake should produce the same set.
    func testDisplaySelectionIsStableAcrossRepeatedWakePosts() {
        let candidates = [
            IslandDisplays.Candidate(name: "Built-in", isMain: true),
            IslandDisplays.Candidate(name: "Studio Display", isMain: false),
        ]
        let center = NSWorkspace.shared.notificationCenter
        for choice in [IslandDisplays.every, IslandDisplays.main, "Studio Display", "Missing Display"] {
            let first = IslandDisplays.pick(candidates, choice: choice)
            center.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
            let second = IslandDisplays.pick(candidates, choice: choice)
            XCTAssertEqual(first, second, "a wake post must not duplicate or drop a display")
        }
        XCTAssertEqual(IslandDisplays.pick(candidates, choice: IslandDisplays.every), [0, 1])
        XCTAssertEqual(IslandDisplays.pick(candidates, choice: IslandDisplays.main), [0])
        XCTAssertEqual(IslandDisplays.pick(candidates, choice: "Studio Display"), [1])
        XCTAssertEqual(IslandDisplays.pick(candidates, choice: "Missing Display"), [0], "a missing display falls back to main")
    }

    /// Islands rebuild only when this value changes; it must be a stable value
    /// across repeated reads (e.g. after a display wake) and sensitive to either
    /// field changing.
    func testScreenLayoutComparesByValueAndIsStableAcrossWake() {
        let a = DisplayLayout(id: 1, frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        let same = DisplayLayout(id: 1, frame: a.frame)
        let otherID = DisplayLayout(id: 2, frame: a.frame)
        let otherFrame = DisplayLayout(id: 1, frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(a, same)
        XCTAssertNotEqual(a, otherID)
        XCTAssertNotEqual(a, otherFrame)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: NSWorkspace.shared)
        XCTAssertEqual(DisplayLayout.current(), DisplayLayout.current(), "a repeated read must not duplicate displays")
    }

    /// The closest pure seam to a "timer" that survives wake is App Nap's holder
    /// set. Repeating a holder (as a repeated wake post would) must not stack an
    /// activity, and releasing one holder must not stop an activity another still
    /// needs.
    func testWakePostsDoNotDuplicateOrDropAppNapHolders() {
        let center = NSWorkspace.shared.notificationCenter
        let gate = NapGate()
        defer {
            gate.hold("wake-a", false)
            gate.hold("wake-b", false)
        }

        gate.hold("wake-a", true)
        center.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        gate.hold("wake-a", true) // same holder again: must not stack a second activity
        XCTAssertTrue(gate.isHeld)

        gate.hold("wake-b", true)
        center.post(name: NSWorkspace.screensDidWakeNotification, object: NSWorkspace.shared)
        gate.hold("wake-a", false)
        XCTAssertTrue(gate.isHeld, "another holder still needs the activity")

        gate.hold("wake-b", false)
        XCTAssertFalse(gate.isHeld, "releasing the last holder ends the activity")

        gate.hold("wake-a", true)
        gate.hold("wake-a", false)
        XCTAssertFalse(gate.isHeld, "a repeated holder is removed by a single release")
    }
}
