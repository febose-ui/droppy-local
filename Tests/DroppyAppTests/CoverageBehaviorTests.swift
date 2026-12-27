import AppKit
import Carbon.HIToolbox
import CoreAudio
import os
import XCTest
@testable import DroppyApp

/// Behaviour coverage for the lowest-covered logic files reported in
/// docs/relay10/coverage.md. These tests use real input values and state
/// transitions, but never touch the owner's hardware, windows or input devices.
@MainActor
final class CoverageBehaviorTests: XCTestCase {
    private func liveCenter() -> LiveActivityCenter {
        let defaults = TestDefaults.make().defaults
        // Keep unit tests deterministic even when the owner has a fullscreen app open.
        defaults.set("Show all", forKey: SettingsKey.liveFullscreen)
        for key in [LiveActivityKeys.downloads, LiveActivityKeys.bluetoothBattery,
                    LiveActivityKeys.screenRecording, LiveActivityKeys.wifiName] {
            defaults.set(true, forKey: LiveActivityKeys.full(key))
        }
        let center = LiveActivityCenter()
        center.defaults = defaults
        return center
    }

    func testLiveActivityWatchersPostOnlyRealStateTransitions() {
        let center = liveCenter()

        center.bluetoothLevelsChanged([BluetoothBattery.Device(name: "AirPods Pro", level: 19)])
        XCTAssertEqual(center.current?.title, "AirPods Pro")
        XCTAssertEqual(center.current?.detail, "19%")
        XCTAssertEqual(center.current?.level, 0.19)
        XCTAssertEqual(center.current?.symbol, "battery.25")
        let lowID = center.current?.id
        center.bluetoothLevelsChanged([BluetoothBattery.Device(name: "AirPods Pro", level: 19)])
        XCTAssertEqual(center.current?.id, lowID, "an unchanged level must not repost or spam the rail")
        center.bluetoothLevelsChanged([])
        XCTAssertTrue(center.lastBluetoothLevels.isEmpty, "removed devices leave the remembered charge set")

        center.recordingChanged([ScreenRecordingDetector.Recorder(owner: "OBS", bundleID: "com.obsproject.obs-studio")])
        XCTAssertEqual(center.current?.title, L10n.f("Screen recording · %@", "OBS"))
        XCTAssertEqual(center.current?.detail, "Droppy can't stop another app's recording · use its own Stop")
        XCTAssertNil(center.current?.action, "another app's recorder never gets a Stop control Droppy cannot honour")

        center.wifiRead(.name("Casa Fibra"))
        XCTAssertEqual(center.current?.title, L10n.s("Wi-Fi network"))
        XCTAssertEqual(center.current?.detail, "Connected · Casa Fibra")

        center.networkChanged(LiveActivityCenter.PathSummary(online: true, wifi: true, vpn: false))
        XCTAssertEqual(center.current?.title, L10n.s("Wi-Fi network"), "the first network sample is a baseline, not a card")
        center.networkChanged(LiveActivityCenter.PathSummary(online: true, wifi: true, vpn: true))
        XCTAssertEqual(center.current?.title, L10n.s("VPN connected"))
        center.networkChanged(LiveActivityCenter.PathSummary(online: false, wifi: false, vpn: true))
        XCTAssertEqual(center.current?.title, L10n.s("No internet"))

        XCTAssertFalse(center.capsLock)
        center.capsLockChanged(true)
        XCTAssertEqual(center.current?.title, L10n.s("Caps Lock"))
        XCTAssertEqual(center.current?.detail, L10n.s("On"))
    }

    func testLiveAudioSnapshotsApplyGenerationsAndPostDeviceVolumeAndMicState() {
        let center = liveCenter()
        center.audioAnnouncementPending = true
        let snapshot = LiveAudioSnapshot(outputID: 4_242, outputName: "AirPods Pro",
                                         outputIsBluetooth: true, outputVolume: 0.4,
                                         inputID: 9_999, inputIsRunning: false)
        center.audioSnapshotGeneration = 1
        center.applyAudioSnapshot(snapshot, generation: 1)
        XCTAssertEqual(center.outputDevice, 4_242)
        XCTAssertEqual(center.inputDevice, 9_999)
        XCTAssertEqual(center.current?.title, "AirPods Pro")
        XCTAssertEqual(center.current?.symbol, "airpods")

        center.volumeReadGeneration = 7
        center.applyVolume(0, on: 4_242, generation: 7)
        XCTAssertEqual(center.current?.title, L10n.s("Volume"))
        XCTAssertEqual(center.current?.level, 0)
        XCTAssertEqual(center.current?.symbol, "speaker.slash.fill")

        center.micReadGeneration = 3
        center.applyMicRunning(true, on: 9_999, generation: 3)
        XCTAssertTrue(center.micRunning)
        XCTAssertEqual(center.current?.title, L10n.s("Microphone"))
        XCTAssertEqual(center.current?.detail, L10n.s("In use"))

        center.applyMicRunning(false, on: 9_999, generation: 2)
        XCTAssertTrue(center.micRunning, "a stale generation must not overwrite the newer microphone state")
    }

    func testLiveAudioHardwareAddressAndSelectorPreserveCoreAudioFields() {
        let address = LiveAudioHardware.address(LiveAudioHardware.volumeSelector,
                                                scope: kAudioDevicePropertyScopeOutput)
        XCTAssertEqual(address.mSelector, LiveAudioHardware.volumeSelector)
        XCTAssertEqual(address.mScope, kAudioDevicePropertyScopeOutput)
        XCTAssertEqual(address.mElement, kAudioObjectPropertyElementMain)
        XCTAssertEqual(LiveAudioHardware.volumeSelector, 0x766D_7663)
    }

    func testDroppyLogRedactionBoundaryMasksTokenShapesBeforeLogging() {
        let input = "export API_TOKEN=sk_live_abcdefgh1234 and GITHUB_TOKEN: \"abc def\""
        let redacted = DroppyLog.redactedMessage(input)
        XCTAssertFalse(redacted.contains("sk_live_abcdefgh1234"))
        XCTAssertFalse(redacted.contains("abc def"))
        XCTAssertTrue(redacted.contains(SecretRedactor.mask))
    }

    func testEventKitProjectionTrimsBlankLocationsAndKeepsRealFields() {
        let start = Date(timeIntervalSince1970: 1_797_160_000)
        let end = start.addingTimeInterval(3_600)
        let entry = EventKitReader.entry(id: "event-1", title: "Physics practical", start: start, end: end,
                                         isAllDay: false, calendarName: "School", colorHex: "#0A84FF",
                                         location: "  Lab 3\n")
        XCTAssertEqual(entry.id, "event-1")
        XCTAssertEqual(entry.title, "Physics practical")
        XCTAssertEqual(entry.start, start)
        XCTAssertEqual(entry.end, end)
        XCTAssertEqual(entry.location, "Lab 3")
        XCTAssertEqual(entry.colorHex, "#0A84FF")

        let blank = EventKitReader.entry(id: "event-2", title: "Lunch", start: start, end: end,
                                         isAllDay: true, calendarName: "School", colorHex: nil,
                                         location: " \n\t ")
        XCTAssertNil(blank.location)
        XCTAssertTrue(blank.isAllDay)
    }

    func testCaptureMarqueeClickDragAndDimmingGeometryUseRealScreenRects() {
        let screen = CGRect(x: 0, y: 0, width: 100, height: 80)
        XCTAssertEqual(MarqueeSelection.confirmed(from: CGPoint(x: 10, y: 10),
                                                  to: CGPoint(x: 12, y: 12), fullScreen: screen), screen,
                       "a click inside the marquee is the whole-display capture fallback")
        XCTAssertEqual(MarqueeSelection.confirmed(from: CGPoint(x: 20, y: 20),
                                                  to: CGPoint(x: 50, y: 60), fullScreen: screen),
                       CGRect(x: 20, y: 20, width: 30, height: 40))
        XCTAssertEqual(MarqueeSelection.confirmed(from: CGPoint(x: 90, y: 70),
                                                  to: CGPoint(x: 120, y: 100), fullScreen: screen),
                       CGRect(x: 90, y: 70, width: 10, height: 10),
                       "drags are clipped to the display being captured")

        let selection = CGRect(x: 20, y: 10, width: 30, height: 40)
        let dimmed = MarqueeSelection.dimmingRects(around: selection, in: screen)
        XCTAssertEqual(dimmed.count, 4)
        let dimmedArea = dimmed.reduce(0.0) { $0 + $1.width * $1.height }
        XCTAssertEqual(dimmedArea + selection.width * selection.height, screen.width * screen.height)
        for index in dimmed.indices {
            for other in dimmed.indices where other > index {
                XCTAssertTrue(dimmed[index].intersection(dimmed[other]).isEmpty,
                              "dimming bands must not double-draw over each other")
            }
        }
    }

    func testCaptureOutcomeCarriesPixelImageAndPointSizeSeparately() throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let outcome = InteractiveCaptureOutcome.image(image, pointSize: CGSize(width: 2, height: 1))
        guard case .image(let captured, let pointSize) = outcome else {
            return XCTFail("image outcome did not retain its image")
        }
        XCTAssertEqual(captured.width, 4)
        XCTAssertEqual(captured.height, 2)
        XCTAssertEqual(pointSize, CGSize(width: 2, height: 1),
                       "pixel dimensions and presentation points must not be conflated")
    }

    func testMCPApprovalReplacementDeniesSupersededRequestAndFinishesLatestOnce() {
        let controller = MCPApprovalController()
        let answers = OSAllocatedUnfairLock(initialState: [Bool]())
        controller.prepare("write ~/Documents/a.txt") { value in answers.withLock { $0.append(value) } }
        XCTAssertEqual(controller.pendingDescription, "write ~/Documents/a.txt")
        controller.prepare("write ~/Documents/b.txt") { value in answers.withLock { $0.append(value) } }
        XCTAssertEqual(answers.withLock { $0 }, [false], "the superseded caller must be denied rather than left hanging")
        XCTAssertEqual(controller.pendingDescription, "write ~/Documents/b.txt")
        controller.finish(true)
        XCTAssertEqual(answers.withLock { $0 }, [false, true])
        XCTAssertNil(controller.pendingDescription)
        controller.finish(false)
        XCTAssertEqual(answers.withLock { $0 }, [false, true], "a completed request cannot answer twice")
    }

    func testDropletHotKeyValidationRejectsImpossibleChordsBeforeCarbonRegistration() {
        XCTAssertTrue(DropletHotKeyCenter.isValidCombination(keyCode: 15, modifiers: controlKey | optionKey))
        XCTAssertFalse(DropletHotKeyCenter.isValidCombination(keyCode: -1, modifiers: optionKey))
        XCTAssertFalse(DropletHotKeyCenter.isValidCombination(keyCode: 128, modifiers: optionKey))
        XCTAssertFalse(DropletHotKeyCenter.isValidCombination(keyCode: 15, modifiers: -1))
    }

    func testAgentMenuCopySummarisesRealSessionsAndTruncatesLongTasks() {
        let now = Date(timeIntervalSince1970: 1_797_160_000)
        let working = AgentSession(id: "claude-1", tool: .claude, project: "droppy",
                                   task: "Revolutionise the island without losing keyboard access or any user data",
                                   activity: "Editing tests", isWorking: true,
                                   startedAt: now.addingTimeInterval(-300), statusSince: now.addingTimeInterval(-120),
                                   waitingFor: "needs your approval")
        let idle = AgentSession(id: "codex-1", tool: .codex, project: "site", task: "Review",
                                activity: nil, isWorking: false,
                                startedAt: now.addingTimeInterval(-600), statusSince: now.addingTimeInterval(-60))
        XCTAssertEqual(AgentMenuBarItem.headline([working, idle]), L10n.f("%lld needs you · %@", 1, L10n.f("%lld working · %lld idle", 1, 1)))
        let title = AgentMenuBarItem.title(for: working)
        XCTAssertTrue(title.hasPrefix("Claude Code · droppy — "))
        XCTAssertTrue(title.contains("…"), "long tasks are truncated for a menu rather than widening it")
        XCTAssertEqual(AgentMenuBarItem.subtitle(for: working, now: now), "Editing tests · working 2m")
        XCTAssertEqual(AgentMenuBarItem.subtitle(for: idle, now: now), "Idle 1m")
    }
}
