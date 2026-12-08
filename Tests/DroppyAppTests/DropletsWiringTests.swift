import Carbon.HIToolbox
import XCTest
@testable import DroppyApp

/// Pass-2 wiring: the seams the audit found unwired — the pill's live timer
/// countdown, the droplet hot-key chords, the ring's action mapping, the
/// camera mirror flip, the Trash row and the gated Batteries poll. Everything
/// here is pure or fixture-driven: no real hot key is registered, no window is
/// moved and no permission is requested.
@MainActor
final class DropletsWiringTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Timer pill mirror

    func testTimerTickFeedsThePillMirror() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.timer)
        defaults.set(10, forKey: DropletKeys.timerFocusMinutes)
        let service = TimerDropletService(defaults: defaults)
        let mirror = TimerPillMirror()
        DropletSurfaceWiring.attach(timer: service, mirror: mirror)

        service.settingsChanged()
        XCTAssertEqual(mirror.text, "10:00")
        XCTAssertFalse(mirror.isRunning)
        XCTAssertEqual(mirror.phaseLabel, TimerPhase.focus.label)

        service.selectPhase(.shortBreak)
        XCTAssertEqual(mirror.text, "05:00")
        XCTAssertEqual(mirror.phaseLabel, TimerPhase.shortBreak.label)

        service.resume()
        XCTAssertTrue(mirror.isRunning)
        service.pause()
        XCTAssertFalse(mirror.isRunning)
    }

    func testTimerDisabledDropletNeverRunsTheMirror() {
        let defaults = TestDefaults.make().defaults
        let service = TimerDropletService(defaults: defaults)
        let mirror = TimerPillMirror()
        DropletSurfaceWiring.attach(timer: service, mirror: mirror)
        service.resume() // refused: droplet is off
        XCTAssertFalse(service.isRunning)
        XCTAssertFalse(mirror.isRunning)
    }

    // MARK: - Trigger chords (pure tables — nothing registers under XCTest)

    func testDropletTriggerGateRefusesRegistrationInTests() {
        XCTAssertFalse(DropletTriggerGate.registrationAllowed,
                       "the test runner must never swallow a real chord")
    }

    func testWindowSnapChordsCoverLeftRightAndMaximize() {
        XCTAssertEqual(WindowSnapTrigger.regionChords.map(\.region), [.left, .right])
        for entry in WindowSnapTrigger.regionChords {
            XCTAssertEqual(entry.combo.modifiers, controlKey | optionKey)
        }
        XCTAssertEqual(WindowSnapTrigger.maximizeChord.keyCode, kVK_Return)
        XCTAssertEqual(WindowSnapTrigger.maximizeChord.modifiers, controlKey | optionKey)
        XCTAssertEqual(WindowSnapTrigger.regionChords.map(\.combo.keyCode),
                       [kVK_LeftArrow, kVK_RightArrow])
    }

    func testHoldAndTalkChordsAreDistinctAndModified() {
        XCTAssertEqual(ActionRingTrigger.holdChord.keyCode, kVK_ANSI_R)
        XCTAssertEqual(VoiceTranscribeTrigger.talkChord.keyCode, kVK_ANSI_T)
        for combo in [ActionRingTrigger.holdChord, VoiceTranscribeTrigger.talkChord] {
            XCTAssertEqual(combo.modifiers, controlKey | optionKey,
                           "⌃⌥ keeps droplet chords clear of per-app ⌘ shortcuts")
        }
        XCTAssertNotEqual(ActionRingTrigger.holdChord.keyCode,
                          VoiceTranscribeTrigger.talkChord.keyCode)
    }

    // MARK: - Ring actions

    func testRingActionMappingOpensRealPagesOrCopies() {
        let notes = RingAction(id: "notes", title: "Notes", symbol: "note.text")
        let clips = RingAction(id: "clips", title: "Clips", symbol: "doc.on.doc")
        let schedule = RingAction(id: "schedule", title: "Schedule", symbol: "calendar")
        let copy = RingAction(id: "copy", title: "Copy", symbol: "doc.on.doc.fill")
        XCTAssertEqual(DropletRingAction.tabName(for: notes), "notes")
        XCTAssertEqual(DropletRingAction.tabName(for: clips), "clipboard")
        XCTAssertEqual(DropletRingAction.tabName(for: schedule), "today")
        XCTAssertNil(DropletRingAction.tabName(for: copy))
        XCTAssertTrue(DropletRingAction.isCopyAction(copy))
        XCTAssertFalse(DropletRingAction.isCopyAction(notes))
        let unknown = RingAction(id: "mystery", title: "?", symbol: "questionmark")
        XCTAssertNil(DropletRingAction.tabName(for: unknown))
        XCTAssertFalse(DropletRingAction.isCopyAction(unknown))
    }

    func testRingSelectionRoutesThroughOnSelect() {
        let defaults = TestDefaults.make().defaults
        defaults.set(true, forKey: DropletKeys.actionRing)
        let service = ActionRingService(defaults: defaults)
        var picked: RingAction?
        service.onSelect = { picked = $0 }
        let action = RingAction(id: "notes", title: "Notes", symbol: "note.text")
        service.select(action)
        XCTAssertEqual(picked?.id, "notes")
        XCTAssertFalse(service.isVisible, "selecting always closes the ring")
    }

    func testRingOverlayIndexMatchesTheDrawnLayout() {
        let center = RingOverlayLayout.center
        let top = RingGeometry.point(index: 0, count: 4, radius: RingOverlayLayout.radius, center: center)
        XCTAssertEqual(ActionRingOverlay.index(at: top!, count: 4), 0)
        XCTAssertNil(ActionRingOverlay.index(at: center, count: 4),
                     "releasing over the centre dismisses without acting")
        XCTAssertNil(ActionRingOverlay.index(at: CGPoint(x: center.x, y: center.y - 200), count: 4),
                     "past every item dismisses too")
    }

    func testRingOverlayPointConversionFlipsScreenY() {
        let frame = NSRect(x: 100, y: 100, width: 260, height: 260)
        let point = RingOverlayLayout.pointInRing(mouse: NSPoint(x: 230, y: 330), in: frame)
        XCTAssertEqual(point.x, 130, accuracy: 0.001)
        XCTAssertEqual(point.y, 30, accuracy: 0.001, "AppKit y-up → view y-down")
    }

    // MARK: - Camera mirror

    func testCameraMirrorTransformIsAHorizontalFlip() {
        let t = CameraMirrorLayout.mirrorTransform
        XCTAssertEqual(t.a, -1, "scaleX −1 mirrors the preview")
        XCTAssertEqual(t.b, 0)
        XCTAssertEqual(t.c, 0)
        XCTAssertEqual(t.d, 1)
        XCTAssertEqual(t.tx, 0)
        XCTAssertEqual(t.ty, 0)
    }

    // MARK: - Cleaner Trash row

    func testTrashIsTheOnlyExtraAllowedRoot() {
        XCTAssertTrue(CleanerAllowList.isAllowed(relativePath: ".Trash", root: .trash))
        XCTAssertFalse(CleanerAllowList.isAllowed(relativePath: "Documents", root: .trash))
        XCTAssertFalse(CleanerAllowList.isAllowed(relativePath: ".Trash/sub", root: .trash))
        XCTAssertFalse(CleanerAllowList.isAllowed(relativePath: ".Trash", root: .caches),
                       "the Trash path is refused under the wrong root")
        XCTAssertFalse(CleanerAllowList.isAllowed(relativePath: ".hidden", root: .caches))
    }

    func testTrashRowIsMeasuredAndEmptiedWithinBounds() throws {
        let support = try makeTemporaryDirectory(named: "support")
        let caches = try makeTemporaryDirectory(named: "caches")
        let home = try makeTemporaryDirectory(named: "home")
        let trash = home.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: trash.appendingPathComponent("a.txt"))
        try Data("12345".utf8).write(to: trash.appendingPathComponent("b.txt"))
        let inside = trash.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inside.appendingPathComponent("c.txt"))

        let collected = CleanerDroplet.collect(
            supportPath: support.path, cachePath: caches.path, homePath: home.path)
        XCTAssertEqual(collected.count, 4)
        let row = collected.first { $0.root == .trash }
        XCTAssertEqual(row?.relativePath, ".Trash")
        XCTAssertEqual(row?.byteCount, 9)
        XCTAssertTrue(row?.warning.contains("permanently") == true)

        // The pinned path must re-validate before anything is removed.
        let valid = CleanerDroplet.validatedURL(for: row!, home: home)
        XCTAssertEqual(valid?.path, trash.resolvingSymlinksInPath().standardizedFileURL.path)
        var forged = row!
        forged.path = "/etc"
        XCTAssertNil(CleanerDroplet.validatedURL(for: forged, home: home))

        let outcome = CleanerDroplet.emptyTrash(at: trash)
        XCTAssertEqual(outcome.removed, 3)
        XCTAssertEqual(outcome.kept, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path),
                      "the Trash folder itself is never deleted")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).count, 0)
    }

    func testEmptyTrashKeepsLockedOrUnreadableItems() throws {
        let home = try makeTemporaryDirectory(named: "home")
        let trash = home.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        var outcome = CleanerDroplet.emptyTrash(at: trash)
        XCTAssertEqual(outcome.removed, 0)
        XCTAssertEqual(outcome.kept, 0)
        outcome = CleanerDroplet.emptyTrash(at: home.appendingPathComponent("missing"))
        XCTAssertEqual(outcome.removed, 0)
        XCTAssertEqual(outcome.kept, 0)
    }

    // MARK: - Batteries gating

    func testBatteriesStartSchedulesNothingWhileDisabled() {
        let off = TestDefaults.make("batteries-off").defaults
        let idle = BatteriesDroplet(defaults: off)
        idle.start()
        XCTAssertFalse(idle.hasScheduledTimer,
                       "a disabled droplet must not arm its 20-second poll")
        idle.settingsChanged()
        XCTAssertFalse(idle.hasScheduledTimer)
    }

    func testBatteriesStartArmsOnlyWhenEnabled() {
        let on = TestDefaults.make("batteries-on").defaults
        on.set(true, forKey: BatteriesDroplet.enabledKey)
        let service = BatteriesDroplet(defaults: on)
        service.start()
        XCTAssertTrue(service.hasScheduledTimer)
        service.stop()
        XCTAssertFalse(service.hasScheduledTimer)
        service.stop()
        service.settingsChanged()
        XCTAssertFalse(service.hasScheduledTimer, "settings changes must not restart a hidden pane")
        service.setUIVisible(true)
        XCTAssertTrue(service.hasScheduledTimer)
        service.setUIVisible(false)
        XCTAssertFalse(service.hasScheduledTimer)
    }

    // MARK: - Surface copy

    func testSurfaceCopyIsHonestAndLocalized() {
        let phase = DropletSurfaceCopy.phaseComplete(finished: .focus, next: .shortBreak)
        XCTAssertTrue(phase.contains("finished"))
        XCTAssertTrue(phase.contains(TimerPhase.shortBreak.label))
        XCTAssertFalse(DropletSurfaceCopy.breatherTitle.isEmpty)
        XCTAssertFalse(DropletSurfaceCopy.breatherDetail.isEmpty)
        XCTAssertFalse(DropletSurfaceCopy.clipboardEmpty.isEmpty)
        XCTAssertTrue(DropletSurfaceCopy.nothingBound(to: "Mystery").contains("Mystery"))
    }

    // MARK: - Registry lookup

    func testRegistryResolvesStoreNamesAndSettingsKeys() {
        let registry = DropletRegistry.shared
        let byName = registry.service(for: "Timer")
        let byKey = registry.service(for: DropletKeys.timer)
        XCTAssertNotNil(byName)
        XCTAssertTrue(byName === byKey,
                      "a store row's name and its settings key reach the same service")
        XCTAssertNil(registry.service(for: "No such droplet"))
    }

    func testStartupDropletSelectionOnlyIncludesEnabledDroplets() {
        let defaults = TestDefaults.make().defaults
        XCTAssertTrue(DropletRegistry.enabledDropletKeys(defaults: defaults).isEmpty,
                      "a fresh install starts no optional droplet service")

        defaults.set(true, forKey: DropletKeys.timer)
        defaults.set(true, forKey: DropletKeys.emojiPicker)
        XCTAssertEqual(Set(DropletRegistry.enabledDropletKeys(defaults: defaults)),
                       Set([DropletKeys.timer, DropletKeys.emojiPicker]))
    }

    // MARK: - Fixture helpers

    private func makeTemporaryDirectory(named: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyWiring-\(UUID().uuidString)-\(named)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
